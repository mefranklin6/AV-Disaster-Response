import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

import '../errors.dart';
import 'oui_database.dart';

/// The outcome of one [OuiDownloader.download].
@immutable
final class OuiDownloadResult {
  /// Creates a result.
  const OuiDownloadResult({
    required this.path,
    required this.notModified,
    this.bytes = 0,
    this.assignments = 0,
    this.etag,
  });

  /// The target file.
  final String path;

  /// Whether the server said the file has not changed since [etag] (HTTP
  /// 304); the target file was left as it was.
  final bool notModified;

  /// Bytes written; 0 when [notModified].
  final int bytes;

  /// Assignments parsed from the new file; 0 when [notModified].
  final int assignments;

  /// The server's `ETag`, to pass to the next download.
  final String? etag;

  @override
  String toString() => notModified
      ? 'OuiDownloadResult($path, not modified)'
      : 'OuiDownloadResult($path, $assignments assignments)';
}

/// Downloads an IEEE MAC registry CSV for the user-initiated "Download
/// vendor list" action and the `fetch_oui` tool. The app never downloads
/// it on its own.
///
/// The download is a single HTTPS `GET` with an identifying User-Agent. It
/// is size-limited, its header row is checked, the file is parsed before it
/// is kept, and it replaces the target atomically: on any failure the old
/// file is left untouched. The IEEE server needs no credentials, so none
/// are ever sent.
final class OuiDownloader {
  /// Creates a downloader.
  ///
  /// [allowInsecureLoopback] permits plain `http` to a loopback address,
  /// for tests only.
  OuiDownloader({
    HttpClient Function()? httpClientFactory,
    this.userAgent = '$adrUserAgent (MAC vendor list download)',
    this.maxBytes = 32 * 1024 * 1024,
    this.timeout = const Duration(seconds: 120),
    this.allowInsecureLoopback = false,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  /// The MA-L registry (24-bit prefixes).
  static final Uri maL = Uri.parse(
    'https://standards-oui.ieee.org/oui/oui.csv',
  );

  /// The MA-M registry (28-bit prefixes).
  static final Uri maM = Uri.parse(
    'https://standards-oui.ieee.org/oui28/mam.csv',
  );

  /// The MA-S registry (36-bit prefixes).
  static final Uri maS = Uri.parse(
    'https://standards-oui.ieee.org/oui36/oui36.csv',
  );

  /// The legacy IAB registry (36-bit prefixes).
  static final Uri iab = Uri.parse(
    'https://standards-oui.ieee.org/iab/iab.csv',
  );

  /// Every registry worth loading, keyed by the file name to save it as.
  static final Map<String, Uri> registries = {
    'oui.csv': maL,
    'mam.csv': maM,
    'oui36.csv': maS,
    'iab.csv': iab,
  };

  /// The file name each IEEE registry (the CSV's `Registry` column) is
  /// saved as, matching [registries].
  static const Map<String, String> fileForRegistry = {
    'MA-L': 'oui.csv',
    'MA-M': 'mam.csv',
    'MA-S': 'oui36.csv',
    'IAB': 'iab.csv',
  };

  final HttpClient Function() _httpClientFactory;

  /// The User-Agent sent with the request.
  final String userAgent;

  /// The largest response accepted, in bytes.
  final int maxBytes;

  /// The longest the whole download may take.
  final Duration timeout;

  /// Whether plain `http` to a loopback address is allowed (tests only).
  final bool allowInsecureLoopback;

  /// Downloads [url] and saves it to [targetPath].
  ///
  /// Pass the [etag] from the previous result to make a conditional
  /// request; if the file has not changed the result has `notModified` set
  /// and nothing is written.
  ///
  /// Throws [NetscanException] with a plain-language message on any
  /// failure.
  Future<OuiDownloadResult> download(
    Uri url,
    String targetPath, {
    String? etag,
  }) async {
    _checkUrl(url);
    final client = _httpClientFactory()..userAgent = userAgent;
    final host = url.host;
    try {
      return await _download(client, url, targetPath, etag).timeout(timeout);
    } on NetscanException {
      rethrow;
    } on TimeoutException {
      throw NetscanException('The download from $host took too long.');
    } on SocketException {
      throw NetscanException('Could not connect to $host.');
    } on HandshakeException {
      throw NetscanException('The secure connection to $host failed.');
    } on HttpException {
      throw NetscanException('The download from $host failed.');
    } on FormatException {
      // Such as a saved ETag that is not a valid header value.
      throw NetscanException('The download from $host failed.');
    } on FileSystemException catch (error) {
      throw NetscanException('Could not save the file: ${error.message}.');
    } finally {
      client.close(force: true);
    }
  }

  void _checkUrl(Uri url) {
    if (url.scheme == 'https') return;
    if (url.scheme == 'http' && allowInsecureLoopback) {
      final address = InternetAddress.tryParse(url.host);
      if (url.host == 'localhost' || (address?.isLoopback ?? false)) return;
    }
    throw NetscanException('The vendor list must be downloaded over HTTPS.');
  }

  Future<OuiDownloadResult> _download(
    HttpClient client,
    Uri url,
    String targetPath,
    String? etag,
  ) async {
    final request = await client.getUrl(url);
    // Redirects are not followed, so a redirect can never move the
    // download off HTTPS or to another host.
    request.followRedirects = false;
    if (etag != null && etag.isNotEmpty) {
      request.headers.set(HttpHeaders.ifNoneMatchHeader, etag);
    }
    final response = await request.close();
    final newEtag = response.headers.value(HttpHeaders.etagHeader);
    if (response.statusCode == HttpStatus.notModified) {
      await response.drain<void>();
      return OuiDownloadResult(
        path: targetPath,
        notModified: true,
        etag: newEtag ?? etag,
      );
    }
    if (response.statusCode != HttpStatus.ok) {
      await response.drain<void>();
      throw NetscanException(
        '${url.host} answered with HTTP ${response.statusCode}.',
      );
    }
    if (response.contentLength > maxBytes) {
      await response.drain<void>();
      throw NetscanException(_tooLarge(url));
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
      if (builder.length > maxBytes) throw NetscanException(_tooLarge(url));
    }
    final bytes = builder.takeBytes();
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw NetscanException('The file from ${url.host} is not UTF-8 text.');
    }
    final List<OuiAssignment> parsed;
    try {
      parsed = OuiDatabase.parseCsv(text);
    } on FormatException {
      throw NetscanException(
        'The file from ${url.host} is not an IEEE vendor list.',
      );
    }
    if (parsed.isEmpty) {
      throw NetscanException('The file from ${url.host} has no entries.');
    }
    await writeAtomically(targetPath, bytes);
    return OuiDownloadResult(
      path: targetPath,
      notModified: false,
      bytes: bytes.length,
      assignments: parsed.length,
      etag: newEtag,
    );
  }

  String _tooLarge(Uri url) =>
      'The file from ${url.host} is larger than ${maxBytes ~/ (1024 * 1024)} '
      'MB, which is not expected.';
}

/// Writes [bytes] to a temporary file next to [path], flushes it, and then
/// renames it over [path], so readers see either the old file or the new
/// one, never a partial file. The temporary file is removed on failure.
Future<void> writeAtomically(String path, List<int> bytes) async {
  final target = File(path);
  await target.parent.create(recursive: true);
  final temp = File('$path.$pid.download');
  try {
    await temp.writeAsBytes(bytes, flush: true);
    await temp.rename(target.path);
  } on Object {
    if (await temp.exists()) await temp.delete();
    rethrow;
  }
}

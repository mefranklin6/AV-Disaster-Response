import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:http/http.dart' as http;

/// Sends a GET to [url] and decodes the JSON body.
///
/// The whole exchange, body included, must finish within [timeout], so a
/// server that trickles its body cannot stall a poll.
///
/// Failures become typed [SourceException]s with safe messages that name
/// the host and path only:
/// 1. Network errors, timeouts and 5xx responses become
///    [SourceUnreachableException].
/// 2. 401 and 403 become [SourceAuthException].
/// 3. Other non-2xx responses and bodies that are not JSON become
///    [SourceProtocolException].
///
/// Pass a `ReadOnlyHttpClient` as [client].
Future<Object?> getJson(
  http.Client client,
  Uri url, {
  Map<String, String> headers = const {},
  String? sourceId,
  Duration timeout = defaultJsonTimeout,
}) async {
  final response = await sendGuarded(
    () => client
        .get(url, headers: {'Accept': 'application/json', ...headers})
        .timeout(timeout),
    url,
    sourceId: sourceId,
  );
  checkStatus(response, sourceId: sourceId);
  try {
    return jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    throw SourceProtocolException(
      'Expected JSON from ${describeUrl(url)}.',
      sourceId: sourceId,
    );
  }
}

/// The default overall limit for [getJson], [getJsonObject] and
/// [getJsonList].
const Duration defaultJsonTimeout = Duration(seconds: 60);

/// Like [getJson], but requires a JSON object.
Future<Map<String, Object?>> getJsonObject(
  http.Client client,
  Uri url, {
  Map<String, String> headers = const {},
  String? sourceId,
  Duration timeout = defaultJsonTimeout,
}) async {
  final body = await getJson(
    client,
    url,
    headers: headers,
    sourceId: sourceId,
    timeout: timeout,
  );
  if (body is Map<String, Object?>) return body;
  throw SourceProtocolException(
    'Expected a JSON object from ${describeUrl(url)}.',
    sourceId: sourceId,
  );
}

/// Like [getJson], but requires a JSON list.
Future<List<Object?>> getJsonList(
  http.Client client,
  Uri url, {
  Map<String, String> headers = const {},
  String? sourceId,
  Duration timeout = defaultJsonTimeout,
}) async {
  final body = await getJson(
    client,
    url,
    headers: headers,
    sourceId: sourceId,
    timeout: timeout,
  );
  if (body is List<Object?>) return body;
  throw SourceProtocolException(
    'Expected a JSON list from ${describeUrl(url)}.',
    sourceId: sourceId,
  );
}

/// Runs [send] and maps transport failures to
/// [SourceUnreachableException]. [SourceException]s pass through unchanged.
///
/// Use it around login requests and other calls that do not go through
/// [getJson].
Future<T> sendGuarded<T>(
  Future<T> Function() send,
  Uri url, {
  String? sourceId,
}) async {
  try {
    return await send();
  } on SourceException {
    rethrow;
  } on SocketException {
    throw SourceUnreachableException(
      'Could not connect to ${url.host}.',
      sourceId: sourceId,
    );
  } on HandshakeException {
    throw SourceUnreachableException(
      'TLS handshake with ${url.host} failed; check the certificate '
      'settings.',
      sourceId: sourceId,
    );
  } on TimeoutException {
    throw SourceUnreachableException(
      'No response from ${url.host}.',
      sourceId: sourceId,
    );
  } on TlsException {
    throw SourceUnreachableException(
      'TLS with ${url.host} failed; check the certificate settings.',
      sourceId: sourceId,
    );
  } on HttpException {
    throw SourceUnreachableException(
      'The connection to ${url.host} failed.',
      sourceId: sourceId,
    );
  } on http.ClientException {
    throw SourceUnreachableException(
      'Could not reach ${url.host}.',
      sourceId: sourceId,
    );
  }
}

/// Throws the matching [SourceException] unless [response] is 2xx.
void checkStatus(http.BaseResponse response, {String? sourceId}) {
  final code = response.statusCode;
  if (code >= 200 && code < 300) return;
  final where = response.request == null
      ? 'the source'
      : describeUrl(response.request!.url);
  if (code == 401 || code == 403) {
    throw SourceAuthException(
      '$where refused the credentials (HTTP $code).',
      sourceId: sourceId,
    );
  }
  if (code >= 500) {
    throw SourceUnreachableException(
      '$where returned a server error (HTTP $code).',
      sourceId: sourceId,
    );
  }
  throw SourceProtocolException(
    '$where returned HTTP $code.',
    sourceId: sourceId,
  );
}

/// `host/path` for messages: no scheme, user info, query or fragment, since
/// those can carry secrets.
String describeUrl(Uri url) => '${url.host}${url.path}';

import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:meta/meta.dart';

/// How a source's TLS certificates are trusted, beyond the Windows trust
/// store.
///
/// TLS is always verified. A source can add two things:
/// 1. [caPem]: a private certificate authority, such as a campus CA or the
///    CA that AV-System-Metrics generates in self-signed mode. It is trusted
///    in addition to the system roots.
/// 2. [pinnedSha256]: SHA-256 fingerprints of server certificates to accept
///    when normal validation fails, such as a device's self-signed
///    certificate. A certificate is accepted only if its DER bytes hash to
///    a pinned value. There is no switch to accept any certificate.
///
/// Read from [SourceConfig.options] by [TlsTrust.fromConfig], using the keys
/// [caPemOption] and [pinnedSha256Option]. Neither holds a secret.
@immutable
final class TlsTrust {
  /// Trust from [caPem] and [pinnedSha256]. Fingerprints are normalized by
  /// [normalizeFingerprint]; invalid ones throw [SourceConfigException].
  TlsTrust({this.caPem, Iterable<String> pinnedSha256 = const []})
    : pinnedSha256 = Set.unmodifiable(pinnedSha256.map(_requireFingerprint));

  /// Only the system roots.
  static final TlsTrust system = TlsTrust();

  /// The [SourceConfig.options] key holding extra CA certificates as PEM.
  static const String caPemOption = 'caCertificatePem';

  /// The [SourceConfig.options] key holding pinned certificate fingerprints:
  /// one string or a list of strings.
  static const String pinnedSha256Option = 'tlsPinnedSha256';

  /// Extra trusted CA certificates in PEM, or null for system roots only.
  final String? caPem;

  /// Normalized SHA-256 fingerprints: 64 upper-case hex digits.
  final Set<String> pinnedSha256;

  /// Reads the trust settings of [config].
  ///
  /// [caPemOption] is a string; empty or missing means system roots only.
  /// [pinnedSha256Option] is one string or a list of strings; empty or
  /// missing means no pins.
  ///
  /// Throws [SourceConfigException], naming the source, for a malformed
  /// fingerprint or an option of the wrong type. The message never repeats
  /// the option's value.
  factory TlsTrust.fromConfig(SourceConfig config) {
    final ca = config.options[caPemOption];
    final pins = config.options[pinnedSha256Option];
    Never wrongType(String option, String expected) =>
        throw SourceConfigException(
          'The "$option" setting must be $expected.',
          sourceId: config.id,
        );
    final String? caPem = switch (ca) {
      null => null,
      String() => ca.trim().isEmpty ? null : ca,
      _ => wrongType(caPemOption, 'PEM text'),
    };
    final List<String> pinList = switch (pins) {
      null => const [],
      String() => pins.trim().isEmpty ? const [] : [pins],
      List() => [
        for (final p in pins)
          switch (p) {
            String() => p,
            _ => wrongType(
              pinnedSha256Option,
              'a list of SHA-256 fingerprints',
            ),
          },
      ].where((p) => p.trim().isNotEmpty).toList(),
      _ => wrongType(pinnedSha256Option, 'one or more SHA-256 fingerprints'),
    };
    try {
      return TlsTrust(caPem: caPem, pinnedSha256: pinList);
    } on SourceConfigException catch (e) {
      throw SourceConfigException(e.message, sourceId: config.id);
    }
  }

  /// Returns [fingerprint] as 64 upper-case hex digits, accepting colons,
  /// spaces and lower case, or null when it is not a SHA-256 fingerprint.
  static String? normalizeFingerprint(String fingerprint) {
    final hex = fingerprint.replaceAll(RegExp(r'[\s:\-]'), '').toUpperCase();
    return RegExp(r'^[0-9A-F]{64}$').hasMatch(hex) ? hex : null;
  }

  /// The SHA-256 fingerprint of [der] in the form [normalizeFingerprint]
  /// returns.
  static String fingerprintOf(List<int> der) =>
      sha256.convert(der).toString().toUpperCase();

  static String _requireFingerprint(String value) =>
      normalizeFingerprint(value) ??
      (throw SourceConfigException(
        'A pinned certificate fingerprint must be 64 hexadecimal digits '
        '(SHA-256).',
      ));

  /// Whether [certificate] is accepted after normal validation failed.
  bool acceptsUnverified(X509Certificate certificate) =>
      pinnedSha256.contains(fingerprintOf(certificate.der));

  /// A `dart:io` client that trusts the system roots, [caPem] and
  /// [pinnedSha256]. Wrap it in a `ReadOnlyHttpClient` before use.
  ///
  /// Throws [SourceConfigException] when [caPem] cannot be read.
  HttpClient createIoHttpClient() {
    final context = SecurityContext(withTrustedRoots: true);
    final pem = caPem;
    if (pem != null) {
      try {
        context.setTrustedCertificatesBytes(utf8.encode(pem));
      } on TlsException {
        throw SourceConfigException(
          'The trusted CA certificate could not be read. Paste the PEM text '
          'that begins with -----BEGIN CERTIFICATE-----.',
        );
      }
    }
    final client = HttpClient(context: context);
    if (pinnedSha256.isNotEmpty) {
      client.badCertificateCallback = (certificate, host, port) =>
          acceptsUnverified(certificate);
    }
    return client;
  }

  /// [createIoHttpClient] as a `package:http` client.
  http.Client createInnerClient() => IOClient(createIoHttpClient());

  @override
  bool operator ==(Object other) =>
      other is TlsTrust &&
      other.caPem == caPem &&
      other.pinnedSha256.length == pinnedSha256.length &&
      other.pinnedSha256.containsAll(pinnedSha256);

  @override
  int get hashCode => Object.hash(caPem, Object.hashAllUnordered(pinnedSha256));

  @override
  String toString() =>
      'TlsTrust(ca: ${caPem == null ? 'none' : 'set'}, '
      'pins: ${pinnedSha256.length})';
}

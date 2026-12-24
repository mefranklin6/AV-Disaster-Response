import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

/// How the NetDisco adapter authenticates.
enum NetdiscoAuthMode {
  /// A long-lived API key that the NetDisco admin issued and the user pasted
  /// (`netdisco-do getapikey`). The adapter never signs out in this mode,
  /// because NetDisco's `/logout` would destroy the user's key.
  apiKey,

  /// Username and password. The adapter signs in with `POST /login` to get
  /// an API key for this session, and signs out (`GET /logout`) on close to
  /// revoke that key.
  login,
}

/// The secret a NetDisco source reads from the secure storage entry named by
/// `SourceConfig.secretRef`.
///
/// The stored format is one string:
///
/// | Mode | Keychain value |
/// | --- | --- |
/// | [NetdiscoAuthMode.apiKey] | The bare key as `netdisco-do getapikey` prints it, such as `9d8ff4b68dbedb804c90e9b375eea48a`, or JSON `{"apiKey": "<key>"}`. A leading `Apikey ` or `Bearer ` is ignored. |
/// | [NetdiscoAuthMode.login] | JSON `{"username": "<user>", "password": "<password>"}`. |
///
/// [toString] never shows the values.
@immutable
sealed class NetdiscoCredentials {
  const NetdiscoCredentials();

  /// Reads the stored value [secret] in the format above.
  ///
  /// Throws [SourceConfigException] for anything else. The message never
  /// contains the secret.
  factory NetdiscoCredentials.parse(String secret, {String? sourceId}) {
    final text = secret.trim();
    if (text.isEmpty) {
      throw SourceConfigException(
        'The stored NetDisco secret is empty.',
        sourceId: sourceId,
      );
    }
    if (!text.startsWith('{')) {
      return NetdiscoApiKey._checked(text, sourceId);
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw SourceConfigException(
        'The stored NetDisco secret starts with "{" but is not valid JSON.',
        sourceId: sourceId,
      );
    }
    if (decoded is! Map<String, Object?>) {
      throw SourceConfigException(
        'The stored NetDisco secret must be a JSON object.',
        sourceId: sourceId,
      );
    }
    final apiKey = decoded['apiKey'];
    final username = decoded['username'];
    final password = decoded['password'];
    final hasLogin = username != null || password != null;
    if (apiKey != null && hasLogin) {
      throw SourceConfigException(
        'The stored NetDisco secret holds both an API key and a password; '
        'keep only one.',
        sourceId: sourceId,
      );
    }
    if (apiKey != null) {
      if (apiKey is! String) {
        throw SourceConfigException(
          'The NetDisco "apiKey" must be text.',
          sourceId: sourceId,
        );
      }
      return NetdiscoApiKey._checked(apiKey, sourceId);
    }
    if (username is String &&
        username.trim().isNotEmpty &&
        password is String &&
        password.isNotEmpty) {
      if (username.contains(':')) {
        throw SourceConfigException(
          'A NetDisco username cannot contain ":".',
          sourceId: sourceId,
        );
      }
      return NetdiscoLogin._(username.trim(), password);
    }
    throw SourceConfigException(
      'The stored NetDisco secret needs "apiKey", or both "username" and '
      '"password".',
      sourceId: sourceId,
    );
  }

  /// The mode these credentials sign in with.
  NetdiscoAuthMode get mode;
}

/// An API key the user supplied. Never revoked by the app.
final class NetdiscoApiKey extends NetdiscoCredentials {
  const NetdiscoApiKey._(this.apiKey);

  factory NetdiscoApiKey._checked(String raw, String? sourceId) {
    final key = raw.trim().replaceFirst(
      RegExp(r'^(apikey|bearer)\s+', caseSensitive: false),
      '',
    );
    if (key.isEmpty || !RegExp(r'^[\x21-\x7E]+$').hasMatch(key)) {
      throw SourceConfigException(
        'The NetDisco API key must be one word of printable characters, '
        'with no spaces.',
        sourceId: sourceId,
      );
    }
    return NetdiscoApiKey._(key);
  }

  /// The key, sent as the bare `Authorization` header value.
  final String apiKey;

  @override
  NetdiscoAuthMode get mode => NetdiscoAuthMode.apiKey;

  @override
  String toString() => 'NetdiscoApiKey(${Redaction.mask})';
}

/// A username and password for `POST /login`.
final class NetdiscoLogin extends NetdiscoCredentials {
  const NetdiscoLogin._(this.username, this.password);

  /// The NetDisco username.
  final String username;

  /// The password.
  final String password;

  /// The HTTP Basic `Authorization` header value for `POST /login`.
  String get basicAuthorization =>
      'Basic ${base64Encode(utf8.encode('$username:$password'))}';

  @override
  NetdiscoAuthMode get mode => NetdiscoAuthMode.login;

  @override
  String toString() => 'NetdiscoLogin(${Redaction.mask})';
}

/// Non-secret settings of a NetDisco source, read from
/// `SourceConfig.options`.
///
/// Every query the adapter makes is bounded by these settings: it never
/// lists the whole network. With no [subnets], [vlans], [ips] or [macs] a
/// poll reads nothing and the source serves only [NetdiscoSource.lookup]
/// calls from the app.
@immutable
final class NetdiscoOptions {
  /// Creates options. Prefer [NetdiscoOptions.fromConfig].
  NetdiscoOptions({
    this.authMode = NetdiscoAuthMode.apiKey,
    Iterable<Ipv4Cidr> subnets = const [],
    Iterable<int> vlans = const [],
    Iterable<String> ips = const [],
    Iterable<String> macs = const [],
    this.tenant,
    this.reportOnline = false,
    this.freshness = const Duration(minutes: 120),
    this.includeSwitches = false,
    this.pageSize = 100,
    this.maxConcurrentRequests = 2,
    this.maxRequestsPerPoll = 200,
    this.timestampsUtc = false,
  }) : subnets = List.unmodifiable(subnets),
       vlans = List.unmodifiable(vlans),
       ips = List.unmodifiable(ips),
       macs = List.unmodifiable(macs);

  /// Option key: `"apiKey"` (default) or `"login"`. See [NetdiscoAuthMode].
  static const String authModeOption = 'authMode';

  /// Option key: list of CIDRs, such as `["10.40.11.0/24"]`. See [subnets].
  static const String subnetsOption = 'subnets';

  /// Option key: list of VLAN numbers. See [vlans].
  static const String vlansOption = 'vlans';

  /// Option key: list of IPv4 addresses looked up on every poll.
  static const String ipsOption = 'ips';

  /// Option key: list of MAC addresses looked up on every poll.
  static const String macsOption = 'macs';

  /// Option key: multi-tenant name; API calls go to `/t/<tenant>/api/v1`.
  static const String tenantOption = 'tenant';

  /// Option key: bool. See [reportOnline].
  static const String reportOnlineOption = 'reportOnline';

  /// Option key: minutes. See [freshness].
  static const String freshnessMinutesOption = 'freshnessMinutes';

  /// Option key: bool. See [includeSwitches].
  static const String includeSwitchesOption = 'includeSwitches';

  /// Option key: rows per device-search page. See [pageSize].
  static const String pageSizeOption = 'pageSize';

  /// Option key: requests in flight. See [maxConcurrentRequests].
  static const String maxConcurrentRequestsOption = 'maxConcurrentRequests';

  /// Option key: request budget. See [maxRequestsPerPoll].
  static const String maxRequestsPerPollOption = 'maxRequestsPerPoll';

  /// Option key: bool. See [timestampsUtc].
  static const String timestampsUtcOption = 'timestampsUtc';

  /// The largest network a subnet may cover: a /16.
  static const int minPrefixLength = 16;

  /// The most addresses [ips] and [macs] may hold together, and the most a
  /// single [NetdiscoSource.lookup] call accepts.
  static const int maxLookupItems = 64;

  /// How the adapter signs in. Decides which session requests the HTTP
  /// client allows, so it is configuration rather than inferred from the
  /// secret.
  final NetdiscoAuthMode authMode;

  /// The AV subnets. A poll:
  /// 1. Lists the network devices with an interface in each subnet
  ///    (`GET /api/v1/search/device?ip=<cidr>`, paginated).
  /// 2. When [vlans] is empty, reads the nodes learned on those devices
  ///    (`GET /api/v1/object/device/{ip}/nodes`).
  /// 3. Keeps only nodes with an IP address in one of these subnets.
  ///
  /// None may be larger than a /16.
  final List<Ipv4Cidr> subnets;

  /// AV VLANs. When set, a poll reads nodes with one call per VLAN
  /// (`GET /api/v1/object/vlan/{vlan}/nodes`), NetDisco's best bulk call,
  /// instead of one call per network device. A switch that the subnet
  /// device search did not name is named once from its device object
  /// (`GET /api/v1/object/device/{ip}`), and the name is kept across polls.
  final List<int> vlans;

  /// Canonical IPv4 addresses resolved with [NetdiscoSource.lookup] on every
  /// poll.
  final List<String> ips;

  /// Normalized MAC addresses resolved with [NetdiscoSource.lookup] on every
  /// poll.
  final List<String> macs;

  /// The NetDisco tenant, or null for the default tenant. Sign-in always
  /// uses the default tenant.
  final String? tenant;

  /// Whether polls report devices Online.
  ///
  /// NetDisco is an inventory source, not a live monitor: a node's `active`
  /// flag changes only when NetDisco next polls the switch (typically
  /// hourly), so a device that lost power a minute ago still reads active.
  /// The default, `false`, therefore reports no state at all, so NetDisco
  /// cannot contradict a live source during an outage. When `true`, a node
  /// that is active and was last seen within [freshness] is Online, dated
  /// at NetDisco's last-seen time; anything else is Unknown. NetDisco never
  /// reports a device Offline.
  final bool reportOnline;

  /// How recent NetDisco's last-seen time must be for [reportOnline]. The
  /// default, 120 minutes, is two polls at NetDisco's typical hourly
  /// schedule.
  final Duration freshness;

  /// Whether polls also return the network devices (switches and routers)
  /// found in [subnets] as identities.
  final bool includeSwitches;

  /// Rows per device-search page (`limit`), 10 to 1000.
  final int pageSize;

  /// Requests in flight at once, 1 to 4. The default, 2, follows the
  /// vendor notes: NetDisco runs SQL per request.
  final int maxConcurrentRequests;

  /// The most requests one poll sends, 10 to 5000. A poll that reaches it
  /// stops and reports partial data.
  final int maxRequestsPerPoll;

  /// Whether NetDisco's zone-less timestamps are UTC. By default they are
  /// read as the PC's local time, as a campus server and the commander's
  /// PC normally share a time zone.
  final bool timestampsUtc;

  /// Reads the options of [config].
  ///
  /// Throws [SourceConfigException] for a value that is the wrong type or
  /// out of range.
  factory NetdiscoOptions.fromConfig(SourceConfig config) {
    final o = config.options;
    final id = config.id;
    Never bad(String message) =>
        throw SourceConfigException(message, sourceId: id);

    List<Object?> list(String key) => switch (o[key]) {
      null => const [],
      final List<Object?> l => l,
      final String s when s.trim().isEmpty => const [],
      final String s =>
        s.split(RegExp(r'[\s,]+')).where((p) => p.isNotEmpty).toList(),
      _ => bad('NetDisco option "$key" must be a list.'),
    };

    bool flag(String key, bool fallback) => switch (o[key]) {
      null => fallback,
      final bool b => b,
      _ => bad('NetDisco option "$key" must be true or false.'),
    };

    int number(String key, int fallback, int min, int max) {
      final raw = o[key];
      final value = switch (raw) {
        null => fallback,
        final int i => i,
        final double d when d == d.roundToDouble() => d.toInt(),
        final String s when int.tryParse(s.trim()) != null => int.parse(
          s.trim(),
        ),
        _ => bad('NetDisco option "$key" must be a whole number.'),
      };
      if (value < min || value > max) {
        bad('NetDisco option "$key" must be from $min to $max.');
      }
      return value;
    }

    final mode = switch (o[authModeOption]) {
      null || 'apiKey' => NetdiscoAuthMode.apiKey,
      'login' => NetdiscoAuthMode.login,
      _ => bad(
        'NetDisco option "$authModeOption" must be "apiKey" or "login".',
      ),
    };

    final subnets = <Ipv4Cidr>[];
    for (final raw in list(subnetsOption)) {
      final cidr = raw is String ? Ipv4Cidr.tryParse(raw) : null;
      if (cidr == null) {
        bad('"$raw" is not an IPv4 subnet such as 10.40.11.0/24.');
      }
      if (cidr.prefixLength < minPrefixLength) {
        bad(
          'Subnet $cidr is larger than a /$minPrefixLength; NetDisco queries '
          'are limited to /$minPrefixLength or smaller.',
        );
      }
      if (!subnets.contains(cidr)) subnets.add(cidr);
    }

    final vlans = <int>[];
    for (final raw in list(vlansOption)) {
      final vlan = switch (raw) {
        final int i => i,
        final String s => int.tryParse(s.trim()),
        _ => null,
      };
      if (vlan == null || vlan < 1 || vlan > 4094) {
        bad('"$raw" is not a VLAN number from 1 to 4094.');
      }
      if (!vlans.contains(vlan)) vlans.add(vlan);
    }

    final ips = <String>[];
    for (final raw in list(ipsOption)) {
      final ip = raw is String ? Ipv4.normalize(raw) : null;
      if (ip == null) bad('"$raw" is not an IPv4 address.');
      if (!ips.contains(ip)) ips.add(ip);
    }

    final macs = <String>[];
    for (final raw in list(macsOption)) {
      final mac = raw is String ? MacAddress.normalize(raw) : null;
      if (mac == null) bad('"$raw" is not a MAC address.');
      if (!macs.contains(mac)) macs.add(mac);
    }
    if (ips.length + macs.length > maxLookupItems) {
      bad(
        'NetDisco options "$ipsOption" and "$macsOption" may hold at most '
        '$maxLookupItems addresses together; use subnets or VLANs instead.',
      );
    }

    final tenantRaw = o[tenantOption];
    String? tenant;
    if (tenantRaw != null) {
      if (tenantRaw is! String ||
          !RegExp(r'^[A-Za-z0-9_.\-]*$').hasMatch(tenantRaw.trim())) {
        bad('NetDisco option "$tenantOption" must be a plain tenant name.');
      }
      tenant = tenantRaw.trim().isEmpty ? null : tenantRaw.trim();
    }

    return NetdiscoOptions(
      authMode: mode,
      subnets: subnets,
      vlans: vlans,
      ips: ips,
      macs: macs,
      tenant: tenant,
      reportOnline: flag(reportOnlineOption, false),
      freshness: Duration(
        minutes: number(freshnessMinutesOption, 120, 5, 7 * 24 * 60),
      ),
      includeSwitches: flag(includeSwitchesOption, false),
      pageSize: number(pageSizeOption, 100, 10, 1000),
      maxConcurrentRequests: number(maxConcurrentRequestsOption, 2, 1, 4),
      maxRequestsPerPoll: number(maxRequestsPerPollOption, 200, 10, 5000),
      timestampsUtc: flag(timestampsUtcOption, false),
    );
  }

  @override
  String toString() =>
      'NetdiscoOptions(${authMode.name}, ${subnets.length} subnets, '
      '${vlans.length} VLANs)';
}

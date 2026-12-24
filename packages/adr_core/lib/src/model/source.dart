import 'package:meta/meta.dart';

import 'codec.dart';
import 'redaction.dart';

/// The kind of system a data source reads from.
///
/// This is a class rather than an enum so a configuration file written by a
/// newer version, naming a kind this version does not know, still loads: the
/// unknown kind round-trips by name and the source is shown as unsupported.
/// Instances are canonical, so `==` is identity and kinds can be used as
/// `const` map keys and in `switch` patterns.
final class SourceKind {
  const SourceKind._(
    this.name,
    this.label, {
    this.providesDevices = false,
    this.providesSchedule = false,
  }) : isKnown = true;

  SourceKind._unknown(this.name)
    : label = name,
      isKnown = false,
      providesDevices = false,
      providesSchedule = false;

  /// Returns the kind called [name], creating a canonical unknown kind if
  /// this version does not support it.
  factory SourceKind.fromName(String name) =>
      _known[name] ??
      _unknownKinds.putIfAbsent(name, () => SourceKind._unknown(name));

  /// Extron Global Viewer Enterprise.
  static const SourceKind gve = SourceKind._(
    'gve',
    'Extron GVE',
    providesDevices: true,
  );

  /// AV-System-Metrics v2.
  static const SourceKind avsm = SourceKind._(
    'avsm',
    'AV-System-Metrics',
    providesDevices: true,
  );

  /// NetDisco network inventory (MAC, IP, ARP and switch ports).
  static const SourceKind netdisco = SourceKind._(
    'netdisco',
    'NetDisco',
    providesDevices: true,
  );

  /// Local ICMP sweep of configured subnets.
  static const SourceKind ping = SourceKind._(
    'ping',
    'Ping sweep',
    providesDevices: true,
  );

  /// Astra Schedule 8 room reservations.
  static const SourceKind astra = SourceKind._(
    'astra',
    'Astra Schedule',
    providesSchedule: true,
  );

  /// A CSV or ICS schedule export imported from a file.
  static const SourceKind scheduleFile = SourceKind._(
    'scheduleFile',
    'Schedule file',
    providesSchedule: true,
  );

  /// Every kind this version supports.
  static const List<SourceKind> values = [
    gve,
    avsm,
    netdisco,
    ping,
    astra,
    scheduleFile,
  ];

  static final Map<String, SourceKind> _known = {
    for (final kind in values) kind.name: kind,
  };
  static final Map<String, SourceKind> _unknownKinds = {};

  /// Stable identifier used in JSON.
  final String name;

  /// Human-readable product name.
  final String label;

  /// Whether this version has an adapter for the kind.
  final bool isKnown;

  /// Whether sources of this kind report devices and their status.
  final bool providesDevices;

  /// Whether sources of this kind report room schedules.
  final bool providesSchedule;

  @override
  String toString() => name;
}

/// How one data source is set up.
///
/// Secrets are never stored here. [secretRef] names the secure storage entry that
/// holds the password, token or API key; adapters read it through a
/// `SecretResolver`. Option keys that look like secrets (see
/// [Redaction.isSecretKey]) are dropped on construction, and [baseUrl] loses
/// any user info, fragment and secret-looking query parameters, so a secret
/// pasted into the wrong field cannot reach a config export.
@immutable
final class SourceConfig {
  /// Creates a source configuration, removing anything that looks secret
  /// from [options] and [baseUrl].
  SourceConfig({
    required this.id,
    required this.kind,
    required this.label,
    this.enabled = true,
    Uri? baseUrl,
    Map<String, Object?> options = const {},
    this.secretRef,
  }) : baseUrl = baseUrl == null ? null : _sanitizeUrl(baseUrl),
       options = freezeJsonMap(Redaction.stripSecrets(options));

  /// Decodes a configuration written by [toJson].
  factory SourceConfig.fromJson(Object? json) {
    final map = asJsonMap(json, 'source');
    return SourceConfig(
      id: readString(map, 'id'),
      kind: SourceKind.fromName(readString(map, 'kind')),
      label: readString(map, 'label'),
      enabled: readBoolOr(map, 'enabled', true),
      baseUrl: readOptUri(map, 'baseUrl'),
      options: readOptMap(map, 'options') ?? const {},
      secretRef: readOptString(map, 'secretRef'),
    );
  }

  static Uri _sanitizeUrl(Uri url) {
    final kept = {
      for (final MapEntry(:key, :value) in url.queryParametersAll.entries)
        if (!Redaction.isSecretKey(key)) key: value,
    };
    // The fragment is dropped: a server address never needs one, and it is
    // a common place for pasted tokens (`#access_token=...`).
    return Uri(
      scheme: url.scheme.isEmpty ? null : url.scheme,
      host: url.hasAuthority ? url.host : null,
      port: url.hasPort ? url.port : null,
      path: url.path,
      queryParameters: kept.isEmpty ? null : kept,
    );
  }

  /// Stable identifier, also used as `sourceId` in snapshots.
  final String id;

  /// Which adapter reads this source.
  final SourceKind kind;

  /// Name shown to the commander, such as "GVE (main)".
  final String label;

  /// Whether the source is polled.
  final bool enabled;

  /// Server address, for sources that have one. Use `https`.
  final Uri? baseUrl;

  /// Adapter-specific, non-secret settings, such as a username, device-type
  /// filters or a CA fingerprint. Values are JSON-safe.
  final Map<String, Object?> options;

  /// Key of the secure storage entry holding this source's secret, if it has one.
  /// An adapter that needs several values stores them as one JSON entry.
  final String? secretRef;

  /// Returns a copy with the given fields replaced. Set [clearBaseUrl] or
  /// [clearSecretRef] to remove those fields.
  SourceConfig copyWith({
    String? id,
    SourceKind? kind,
    String? label,
    bool? enabled,
    Uri? baseUrl,
    bool clearBaseUrl = false,
    Map<String, Object?>? options,
    String? secretRef,
    bool clearSecretRef = false,
  }) => SourceConfig(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    label: label ?? this.label,
    enabled: enabled ?? this.enabled,
    baseUrl: clearBaseUrl ? null : baseUrl ?? this.baseUrl,
    options: options ?? this.options,
    secretRef: clearSecretRef ? null : secretRef ?? this.secretRef,
  );

  /// Encodes this configuration as JSON. Secret-looking option keys are
  /// stripped again here as defence in depth.
  JsonMap toJson() => {
    'id': id,
    'kind': kind.name,
    'label': label,
    'enabled': enabled,
    'baseUrl': ?baseUrl?.toString(),
    'options': Redaction.stripSecrets(thawJsonMap(options)),
    'secretRef': ?secretRef,
  };

  @override
  bool operator ==(Object other) =>
      other is SourceConfig &&
      other.id == id &&
      other.kind == kind &&
      other.label == label &&
      other.enabled == enabled &&
      other.baseUrl == baseUrl &&
      deepEquality.equals(other.options, options) &&
      other.secretRef == secretRef;

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    label,
    enabled,
    baseUrl,
    deepEquality.hash(options),
    secretRef,
  );

  @override
  String toString() => 'SourceConfig($id, ${kind.name})';
}

/// The health of a data source, as shown on the status board.
enum SourceStatus {
  /// Not polled yet.
  neverRun,

  /// The last poll succeeded.
  ok,

  /// The last poll returned partial or suspect data.
  degraded,

  /// The source could not be reached. Its devices show as Unknown, never
  /// Offline.
  unreachable,

  /// The source rejected the credentials.
  authFailed,

  /// The configuration is invalid, such as a plain `http://` address.
  misconfigured,

  /// The source is turned off.
  disabled;

  /// Whether data from the last poll can be trusted. When it is false, the
  /// source's devices fuse to Unknown, never Offline.
  bool get isUsable => this == ok || this == degraded;
}

/// The result of the most recent attempt to reach a source.
@immutable
final class SourceHealth {
  /// Creates a health record. [message] is passed through
  /// [Redaction.redactText] so it is safe to show and log.
  SourceHealth({
    required this.sourceId,
    required this.status,
    this.lastAttempt,
    this.lastSuccess,
    String? message,
  }) : message = message == null ? null : Redaction.redactText(message);

  /// A source that has not been polled yet.
  factory SourceHealth.neverRun(String sourceId) =>
      SourceHealth(sourceId: sourceId, status: SourceStatus.neverRun);

  /// Decodes a health record written by [toJson].
  ///
  /// A status this version does not know reads as [SourceStatus.neverRun],
  /// which is not usable, so a newer file can never make stale data look
  /// trustworthy.
  factory SourceHealth.fromJson(Object? json) {
    final map = asJsonMap(json, 'health');
    return SourceHealth(
      sourceId: readString(map, 'sourceId'),
      status: readEnumOr(
        map,
        'status',
        SourceStatus.values,
        SourceStatus.neverRun,
      ),
      lastAttempt: readOptDate(map, 'lastAttempt'),
      lastSuccess: readOptDate(map, 'lastSuccess'),
      message: readOptString(map, 'message'),
    );
  }

  /// The source this record is for.
  final String sourceId;

  /// Outcome of the last attempt.
  final SourceStatus status;

  /// When the source was last tried.
  final DateTime? lastAttempt;

  /// When the source last returned usable data.
  final DateTime? lastSuccess;

  /// Plain-language detail, safe to show; never contains secrets.
  final String? message;

  /// How old the last good data is at [now], or `null` if there is none.
  Duration? dataAge(DateTime now) =>
      lastSuccess == null ? null : now.difference(lastSuccess!);

  /// Returns a copy with the given fields replaced.
  SourceHealth copyWith({
    SourceStatus? status,
    DateTime? lastAttempt,
    DateTime? lastSuccess,
    String? message,
    bool clearMessage = false,
  }) => SourceHealth(
    sourceId: sourceId,
    status: status ?? this.status,
    lastAttempt: lastAttempt ?? this.lastAttempt,
    lastSuccess: lastSuccess ?? this.lastSuccess,
    message: clearMessage ? null : message ?? this.message,
  );

  /// Encodes this record as JSON.
  JsonMap toJson() => {
    'sourceId': sourceId,
    'status': status.name,
    if (lastAttempt != null) 'lastAttempt': encodeDate(lastAttempt!),
    if (lastSuccess != null) 'lastSuccess': encodeDate(lastSuccess!),
    'message': ?message,
  };

  @override
  bool operator ==(Object other) =>
      other is SourceHealth &&
      other.sourceId == sourceId &&
      other.status == status &&
      sameMoment(other.lastAttempt, lastAttempt) &&
      sameMoment(other.lastSuccess, lastSuccess) &&
      other.message == message;

  @override
  int get hashCode => Object.hash(
    sourceId,
    status,
    momentHash(lastAttempt),
    momentHash(lastSuccess),
    message,
  );

  @override
  String toString() => 'SourceHealth($sourceId, ${status.name})';
}

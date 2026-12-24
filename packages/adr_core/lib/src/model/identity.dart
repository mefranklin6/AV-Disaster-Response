import 'package:meta/meta.dart';

import 'codec.dart';
import 'net_address.dart';
import 'redaction.dart';
import 'source.dart';

/// What one source says a device is. A canonical `Device` holds one identity
/// from each source that reports it.
///
/// Adapters should pass [mac], [ip] and [hostname] through [MacAddress],
/// [Ipv4] and [Hostname] before building an identity; the `*Key` getters
/// normalize again so de-duplication never depends on that.
@immutable
final class DeviceIdentity {
  /// Creates an identity. Keys of [extra] that look like secrets (see
  /// [Redaction.isSecretKey]) are dropped.
  DeviceIdentity({
    required this.sourceId,
    required this.kind,
    required this.nativeId,
    this.name,
    this.mac,
    this.ip,
    this.hostname,
    this.manufacturer,
    this.model,
    this.firmware,
    this.deviceType,
    this.roomHint,
    this.nativeRoomId,
    Map<String, String> extra = const {},
  }) : extra = Map.unmodifiable({
         for (final MapEntry(:key, :value) in extra.entries)
           if (!Redaction.isSecretKey(key)) key: value,
       });

  /// Decodes an identity written by [toJson].
  factory DeviceIdentity.fromJson(Object? json) {
    final map = asJsonMap(json, 'identity');
    return DeviceIdentity(
      sourceId: readString(map, 'sourceId'),
      kind: SourceKind.fromName(readString(map, 'kind')),
      nativeId: readString(map, 'nativeId'),
      name: readOptString(map, 'name'),
      mac: readOptString(map, 'mac'),
      ip: readOptString(map, 'ip'),
      hostname: readOptString(map, 'hostname'),
      manufacturer: readOptString(map, 'manufacturer'),
      model: readOptString(map, 'model'),
      firmware: readOptString(map, 'firmware'),
      deviceType: readOptString(map, 'deviceType'),
      roomHint: readOptString(map, 'roomHint'),
      nativeRoomId: readOptString(map, 'nativeRoomId'),
      extra: readStringMap(map, 'extra'),
    );
  }

  /// The configured source that reported this identity.
  final String sourceId;

  /// The kind of that source.
  final SourceKind kind;

  /// The source's own ID for the device; unique within [sourceId].
  final String nativeId;

  /// The source's name for the device.
  final String? name;

  /// MAC address, ideally already normalized.
  final String? mac;

  /// IPv4 address.
  final String? ip;

  /// Hostname or FQDN.
  final String? hostname;

  /// Manufacturer, such as "Extron".
  final String? manufacturer;

  /// Model name or part number.
  final String? model;

  /// Firmware version.
  final String? firmware;

  /// The source's device type, such as "Projector".
  final String? deviceType;

  /// The room or location text exactly as the source gives it, for the
  /// matching pipeline.
  final String? roomHint;

  /// The source's own room ID, when it has one.
  final String? nativeRoomId;

  /// Other non-personal, non-secret source fields worth showing in the
  /// detail view, such as lamp hours or a switch port.
  final Map<String, String> extra;

  /// `"sourceId/nativeId"`, unique across all sources.
  String get key => '$sourceId/$nativeId';

  /// Normalized MAC address, or `null`.
  String? get macKey => MacAddress.normalize(mac);

  /// Canonical IPv4 address, or `null`.
  String? get ipKey => Ipv4.normalize(ip);

  /// Lower-case short hostname, or `null`.
  String? get hostnameKey => Hostname.shortName(hostname);

  /// Returns a copy with the given fields replaced.
  DeviceIdentity copyWith({
    String? name,
    String? mac,
    String? ip,
    String? hostname,
    String? manufacturer,
    String? model,
    String? firmware,
    String? deviceType,
    String? roomHint,
    String? nativeRoomId,
    Map<String, String>? extra,
  }) => DeviceIdentity(
    sourceId: sourceId,
    kind: kind,
    nativeId: nativeId,
    name: name ?? this.name,
    mac: mac ?? this.mac,
    ip: ip ?? this.ip,
    hostname: hostname ?? this.hostname,
    manufacturer: manufacturer ?? this.manufacturer,
    model: model ?? this.model,
    firmware: firmware ?? this.firmware,
    deviceType: deviceType ?? this.deviceType,
    roomHint: roomHint ?? this.roomHint,
    nativeRoomId: nativeRoomId ?? this.nativeRoomId,
    extra: extra ?? this.extra,
  );

  /// Encodes this identity as JSON.
  JsonMap toJson() => {
    'sourceId': sourceId,
    'kind': kind.name,
    'nativeId': nativeId,
    'name': ?name,
    'mac': ?mac,
    'ip': ?ip,
    'hostname': ?hostname,
    'manufacturer': ?manufacturer,
    'model': ?model,
    'firmware': ?firmware,
    'deviceType': ?deviceType,
    'roomHint': ?roomHint,
    'nativeRoomId': ?nativeRoomId,
    if (extra.isNotEmpty) 'extra': {...extra},
  };

  @override
  bool operator ==(Object other) =>
      other is DeviceIdentity &&
      other.sourceId == sourceId &&
      other.kind == kind &&
      other.nativeId == nativeId &&
      other.name == name &&
      other.mac == mac &&
      other.ip == ip &&
      other.hostname == hostname &&
      other.manufacturer == manufacturer &&
      other.model == model &&
      other.firmware == firmware &&
      other.deviceType == deviceType &&
      other.roomHint == roomHint &&
      other.nativeRoomId == nativeRoomId &&
      deepEquality.equals(other.extra, extra);

  @override
  int get hashCode => Object.hash(
    sourceId,
    kind,
    nativeId,
    name,
    mac,
    ip,
    hostname,
    manufacturer,
    model,
    firmware,
    deviceType,
    roomHint,
    nativeRoomId,
    deepEquality.hash(extra),
  );

  @override
  String toString() => 'DeviceIdentity($key)';
}

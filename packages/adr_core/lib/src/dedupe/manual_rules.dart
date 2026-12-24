import 'package:meta/meta.dart';

import '../model/codec.dart';

/// The commander's decision that some identities are one device.
///
/// The identities are merged whatever their keys say, including different
/// MAC addresses (one box with two network ports) or two identities from the
/// same source. A [ManualSplit] still wins over a link. Keys that no current
/// identity has are ignored.
@immutable
final class ManualLink {
  /// Creates a link between `DeviceIdentity.key`s.
  ManualLink(Iterable<String> identityKeys)
    : identityKeys = Set.unmodifiable(identityKeys);

  /// Decodes a link written by [toJson].
  factory ManualLink.fromJson(Object? json) =>
      ManualLink(readStringList(asJsonMap(json, 'manualLink'), 'identityKeys'));

  /// The identities to merge.
  final Set<String> identityKeys;

  /// Encodes this link as JSON, with the keys sorted.
  JsonMap toJson() => {'identityKeys': identityKeys.toList()..sort()};

  @override
  bool operator ==(Object other) =>
      other is ManualLink &&
      deepEquality.equals(other.identityKeys, identityKeys);

  @override
  int get hashCode => deepEquality.hash(identityKeys);

  @override
  String toString() => 'ManualLink(${identityKeys.length} identities)';
}

/// The commander's decision that some identities are different devices.
///
/// No two of the listed identities ever end up in the same device, whatever
/// key or [ManualLink] would join them. To split one identity out of a
/// device, list it together with every other identity of that device.
@immutable
final class ManualSplit {
  /// Creates a split between `DeviceIdentity.key`s.
  ManualSplit(Iterable<String> identityKeys)
    : identityKeys = Set.unmodifiable(identityKeys);

  /// Decodes a split written by [toJson].
  factory ManualSplit.fromJson(Object? json) => ManualSplit(
    readStringList(asJsonMap(json, 'manualSplit'), 'identityKeys'),
  );

  /// The identities to keep apart.
  final Set<String> identityKeys;

  /// Encodes this split as JSON, with the keys sorted.
  JsonMap toJson() => {'identityKeys': identityKeys.toList()..sort()};

  @override
  bool operator ==(Object other) =>
      other is ManualSplit &&
      deepEquality.equals(other.identityKeys, identityKeys);

  @override
  int get hashCode => deepEquality.hash(identityKeys);

  @override
  String toString() => 'ManualSplit(${identityKeys.length} identities)';
}

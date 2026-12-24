import 'package:meta/meta.dart';

import '../model/codec.dart';

/// The key two identities were compared on.
enum DedupeKey {
  /// Normalized MAC address.
  mac,

  /// An explicit link: a manual link or a source's cross-reference.
  link,

  /// Short hostname.
  hostname,

  /// IPv4 address.
  ip,
}

/// Why de-duplication asks the commander to look at some identities.
enum DedupeReviewKind {
  /// The identities share a key, but the key alone is not enough to merge
  /// them: an IP address (DHCP reuses addresses), or a key that more than
  /// one identity from the same source also carries.
  possibleDuplicate,

  /// The identities share a hostname or link, but report different MAC
  /// addresses, so they were kept apart.
  macConflict,
}

/// One entry for the de-duplication review queue.
///
/// The merger never acts on a review item. The commander resolves it with a
/// `ManualLink` (merge) or a `ManualSplit` (keep apart). [id] is derived
/// from the kind, key and identities, so the same finding keeps the same ID
/// across merges and can be dismissed.
@immutable
final class DedupeReviewItem {
  /// Creates a review item. [identityKeys] and [deviceIds] are sorted.
  DedupeReviewItem({
    required this.id,
    required this.kind,
    required this.matchedOn,
    required this.value,
    required Iterable<String> identityKeys,
    Iterable<String> deviceIds = const [],
    required this.message,
    required this.raisedAt,
  }) : identityKeys = List.unmodifiable(identityKeys.toSet().toList()..sort()),
       deviceIds = List.unmodifiable(deviceIds.toSet().toList()..sort());

  /// Decodes an item written by [toJson].
  factory DedupeReviewItem.fromJson(Object? json) {
    final map = asJsonMap(json, 'dedupeReview');
    return DedupeReviewItem(
      id: readString(map, 'id'),
      kind: readEnumOr(
        map,
        'kind',
        DedupeReviewKind.values,
        DedupeReviewKind.possibleDuplicate,
      ),
      matchedOn: readEnum(map, 'matchedOn', DedupeKey.values),
      value: readString(map, 'value'),
      identityKeys: readStringList(map, 'identityKeys'),
      deviceIds: readStringList(map, 'deviceIds'),
      message: readString(map, 'message'),
      raisedAt: readDate(map, 'raisedAt'),
    );
  }

  /// Stable ID for this finding.
  final String id;

  /// What kind of finding it is.
  final DedupeReviewKind kind;

  /// The key the identities share.
  final DedupeKey matchedOn;

  /// The shared value, such as an IP address or short hostname.
  final String value;

  /// The `DeviceIdentity.key`s involved, sorted.
  final List<String> identityKeys;

  /// The canonical devices those identities ended up in, sorted.
  final List<String> deviceIds;

  /// A factual sentence for the review queue.
  final String message;

  /// When the merge that raised the item ran.
  final DateTime raisedAt;

  /// Encodes this item as JSON.
  JsonMap toJson() => {
    'id': id,
    'kind': kind.name,
    'matchedOn': matchedOn.name,
    'value': value,
    'identityKeys': [...identityKeys],
    'deviceIds': [...deviceIds],
    'message': message,
    'raisedAt': encodeDate(raisedAt),
  };

  @override
  bool operator ==(Object other) =>
      other is DedupeReviewItem &&
      other.id == id &&
      other.kind == kind &&
      other.matchedOn == matchedOn &&
      other.value == value &&
      deepEquality.equals(other.identityKeys, identityKeys) &&
      deepEquality.equals(other.deviceIds, deviceIds) &&
      other.message == message &&
      sameMoment(other.raisedAt, raisedAt);

  @override
  int get hashCode => Object.hash(
    id,
    kind,
    matchedOn,
    value,
    deepEquality.hash(identityKeys),
    deepEquality.hash(deviceIds),
    message,
    momentHash(raisedAt),
  );

  @override
  String toString() => 'DedupeReviewItem($id, ${kind.name}, ${matchedOn.name})';
}

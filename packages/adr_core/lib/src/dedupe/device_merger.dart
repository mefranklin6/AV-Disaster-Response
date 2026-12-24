import 'package:clock/clock.dart';
import 'package:meta/meta.dart';

import '../model/device.dart';
import '../model/identity.dart';
import '../model/source.dart';
import 'dedupe_review.dart';
import 'manual_rules.dart';
import 'stable_hash.dart';

/// The convention adapters use to say "this device is also that device in
/// another source".
///
/// An adapter that knows another system's ID for a device puts it in
/// `DeviceIdentity.extra` under `xref.<target>`, where `<target>` is either
/// a configured source ID (such as `gve-main`) or a source kind name (such
/// as `gve`), and the value is that source's `nativeId`. For example, an
/// identity with `extra: {'xref.gve': '1042'}` links to the GVE identity
/// whose native ID is `1042`.
///
/// A source ID is tried first, then a kind name. A cross-reference links
/// only when exactly one identity matches; it obeys the same safety checks
/// as a hostname match (no different MACs, no second identity from one
/// source).
abstract final class CrossReference {
  /// Prefix of every cross-reference key in `DeviceIdentity.extra`.
  static const String prefix = 'xref.';

  /// The `extra` key for a link to [target], a source ID or kind name.
  static String keyFor(String target) => '$prefix$target';
}

/// The canonical devices from one merge, and the findings for the review
/// queue.
@immutable
final class MergeResult {
  /// Creates a result.
  MergeResult({
    required List<Device> devices,
    List<DedupeReviewItem> reviewItems = const [],
  }) : devices = List.unmodifiable(devices),
       reviewItems = List.unmodifiable(reviewItems);

  /// Canonical devices, sorted by ID.
  final List<Device> devices;

  /// Possible duplicates and conflicts, sorted by ID. Nothing in here was
  /// merged.
  final List<DedupeReviewItem> reviewItems;

  @override
  String toString() =>
      'MergeResult(${devices.length} devices, '
      '${reviewItems.length} review items)';
}

/// Merges device identities from every source into canonical [Device]s.
///
/// Identities are joined with union-find, key by key, in this order:
///
/// 1. **Normalized MAC** (strong). Identities with the same MAC merge.
///    When one source reports the MAC more than once (usually a placeholder
///    or a router's MAC), that source's identities stay apart and go to
///    review; identities from the other sources still merge.
/// 2. **Explicit links**: [ManualLink]s (forced, see there), then source
///    cross-references (see [CrossReference]).
/// 3. **Short hostname**, strong only between different sources and only
///    when the name is not generic (see [isGenericHostname]).
/// 4. **IP address**: weak, because DHCP reuses addresses. It never merges;
///    identities that share an IP but sit in different devices produce a
///    [DedupeReviewKind.possibleDuplicate] item, unless every one of those
///    devices has its own, different MAC (known different hardware).
///
/// Automatic joins (cross-reference and hostname) never put two different
/// MACs, or two identities from one source, in one device; they raise a
/// review item instead. [ManualSplit]s are never crossed.
///
/// Device IDs are stable: a group reuses the ID of the previous device it
/// shares the most identity keys with (then the most MACs; on a tie, a
/// device that is not retired, then the lowest ID), and keeps that
/// device's room, building, manual-assignment, retired and critical flags,
/// and its display name when the commander changed it. Previous devices
/// folded into the group without lending their ID still pass on a critical
/// flag, and a manual room assignment when the kept device has none and
/// they agree on the room. Other groups get `dev-` plus a hash of their
/// strongest key.
///
/// The merge is pure and deterministic: the same input in any order,
/// including the order of [ManualLink]s and [ManualSplit]s, gives the same
/// output.
@immutable
final class DeviceMerger {
  /// Creates a merger. [genericHostnames] are short hostnames that never
  /// merge devices, compared lower-case.
  const DeviceMerger({this.genericHostnames = defaultGenericHostnames});

  /// Placeholder and vendor-default short hostnames that many unrelated
  /// devices can share.
  static const Set<String> defaultGenericHostnames = {
    'android',
    'client',
    'computer',
    'default',
    'desktop',
    'device',
    'dhcp',
    'esp32',
    'espressif',
    'gateway',
    'host',
    'ipad',
    'iphone',
    'laptop',
    'localhost',
    'none',
    'null',
    'pc',
    'printer',
    'raspberrypi',
    'router',
    'switch',
    'undefined',
    'unknown',
    'unnamed',
  };

  // Names derived from an address, such as `dhcp-10-20-1-15` or
  // `ip-10-20-1-15`, are no stronger than the IP they encode.
  static final RegExp _addressDerived = RegExp(
    r'^[a-z]*[-_]?\d{1,3}[-_]\d{1,3}[-_]\d{1,3}[-_]\d{1,3}$',
  );

  /// Short hostnames that never merge devices.
  final Set<String> genericHostnames;

  /// Whether [shortName] is too generic to merge on: a listed placeholder
  /// (compared case-insensitively), or a name built from an IP address.
  bool isGenericHostname(String shortName) {
    final name = shortName.toLowerCase();
    return genericHostnames.contains(name) ||
        genericHostnames.any((generic) => generic.toLowerCase() == name) ||
        _addressDerived.hasMatch(name);
  }

  /// Merges [identities] into canonical devices.
  ///
  /// Pass every identity still known, including the last known identities
  /// of a source that is down: a previous device whose identities are all
  /// missing is dropped, and its flags with it. When two identities have
  /// the same `DeviceIdentity.key`, the later one wins.
  ///
  /// [previous] is the last merge's devices, for stable IDs. [links] and
  /// [splits] are the commander's decisions. [now] (default: `clock.now()`)
  /// stamps the review items.
  MergeResult merge(
    Iterable<DeviceIdentity> identities, {
    Iterable<Device> previous = const [],
    Iterable<ManualLink> links = const [],
    Iterable<ManualSplit> splits = const [],
    DateTime? now,
  }) {
    final raisedAt = now ?? clock.now();
    final byKey = <String, DeviceIdentity>{
      for (final identity in identities) identity.key: identity,
    };
    final sorted = byKey.values.toList()
      ..sort((a, b) => a.key.compareTo(b.key));
    final run = _MergeRun(this, sorted, splits.toList());

    run.joinOnMac();
    run.joinManualLinks(links);
    run.joinCrossReferences();
    run.joinOnHostname();
    run.reviewSharedIps();

    return run.finish(previous.toList(), raisedAt);
  }
}

/// One merge in progress: the union-find state and the findings.
final class _MergeRun {
  _MergeRun(this.merger, this.identities, List<ManualSplit> splits)
    : _parent = List.generate(identities.length, (i) => i) {
    final indexByKey = {
      for (var i = 0; i < identities.length; i++) identities[i].key: i,
    };
    for (var i = 0; i < identities.length; i++) {
      _members[i] = [i];
      _splitGroups[i] = <int>{};
    }
    for (var g = 0; g < splits.length; g++) {
      for (final key in splits[g].identityKeys) {
        final index = indexByKey[key];
        if (index != null) _splitGroups[index]!.add(g);
      }
    }
    _indexByKey = indexByKey;
  }

  final DeviceMerger merger;
  final List<DeviceIdentity> identities;
  final List<int> _parent;
  late final Map<String, int> _indexByKey;

  /// Root index to its member indices.
  final Map<int, List<int>> _members = {};

  /// Root index to the split groups its members belong to.
  final Map<int, Set<int>> _splitGroups = {};

  final List<_Finding> _findings = [];

  int _find(int i) {
    var root = i;
    while (_parent[root] != root) {
      root = _parent[root];
    }
    while (_parent[i] != root) {
      final next = _parent[i];
      _parent[i] = root;
      i = next;
    }
    return root;
  }

  /// Whether a manual split keeps the groups of roots [a] and [b] apart.
  bool _splitApart(int a, int b) =>
      _splitGroups[a]!.any(_splitGroups[b]!.contains);

  /// Joins the groups of [a] and [b] unless a split forbids it. The lower
  /// index stays root, so the result does not depend on call order.
  void _union(int a, int b) {
    var ra = _find(a);
    var rb = _find(b);
    if (ra == rb || _splitApart(ra, rb)) return;
    if (rb < ra) (ra, rb) = (rb, ra);
    _parent[rb] = ra;
    _members[ra]!.addAll(_members.remove(rb)!);
    _splitGroups[ra]!.addAll(_splitGroups.remove(rb)!);
  }

  Iterable<DeviceIdentity> _identitiesOf(int root) =>
      _members[root]!.map((i) => identities[i]);

  Set<String> _macsOf(int root) => {
    for (final identity in _identitiesOf(root)) ?identity.macKey,
  };

  Set<String> _sourcesOf(int root) => {
    for (final identity in _identitiesOf(root)) identity.sourceId,
  };

  /// The distinct roots of [members], in index order.
  List<int> _rootsOf(Iterable<int> members) =>
      {for (final m in members) _find(m)}.toList()..sort();

  bool _allSplitApart(List<int> roots) {
    for (var i = 0; i < roots.length; i++) {
      for (var j = i + 1; j < roots.length; j++) {
        if (!_splitApart(roots[i], roots[j])) return false;
      }
    }
    return true;
  }

  /// Sources that have identities in more than one of [roots], sorted.
  List<String> _repeatedSources(List<int> roots) {
    final seen = <String>{};
    final repeated = <String>{};
    for (final root in roots) {
      for (final source in _sourcesOf(root)) {
        if (!seen.add(source)) repeated.add(source);
      }
    }
    return repeated.toList()..sort();
  }

  /// Joins the groups of [members] into one device where that is safe, and
  /// records a finding where it is not.
  ///
  /// A group holding an identity from a source that has more than one group
  /// in the bucket stays apart, because the key cannot say which one is
  /// meant. The remaining groups still join, unless they report different
  /// MACs.
  void _joinBucket(List<int> members, DedupeKey key, String value) {
    final roots = _rootsOf(members);
    if (roots.length < 2 || _allSplitApart(roots)) return;
    final keys = [for (final m in members) identities[m].key];
    final label = _keyLabel(key, value);

    final repeated = _repeatedSources(roots);
    if (repeated.isNotEmpty) {
      _findings.add(
        _Finding(
          DedupeReviewKind.possibleDuplicate,
          key,
          value,
          keys,
          '${keys.length} identities share $label, and more than one comes '
          'from source ${repeated.join(', ')}. The identities from that '
          'source were not merged.',
        ),
      );
    }
    final clean = [
      for (final root in roots)
        if (!_sourcesOf(root).any(repeated.contains)) root,
    ];
    if (clean.length < 2) return;

    final macSets = <String>{
      for (final root in clean)
        if (_macsOf(root).isNotEmpty) (_macsOf(root).toList()..sort()).join(),
    };
    if (macSets.length > 1) {
      final macs = {for (final root in clean) ..._macsOf(root)}.toList()
        ..sort();
      final conflicting = [
        for (final m in members)
          if (clean.contains(_find(m))) identities[m].key,
      ];
      _findings.add(
        _Finding(
          DedupeReviewKind.macConflict,
          key,
          value,
          conflicting,
          '${conflicting.length} identities share $label but report '
          'different MAC addresses (${macs.join(', ')}). They were not '
          'merged.',
        ),
      );
      return;
    }

    for (final root in clean.skip(1)) {
      _union(clean.first, root);
    }
  }

  static int _compareIndexLists(List<int> a, List<int> b) {
    for (var i = 0; i < a.length && i < b.length; i++) {
      final c = a[i].compareTo(b[i]);
      if (c != 0) return c;
    }
    return a.length.compareTo(b.length);
  }

  static String _keyLabel(DedupeKey key, String value) => switch (key) {
    DedupeKey.mac => 'MAC address $value',
    DedupeKey.link => 'cross-reference $value',
    DedupeKey.hostname => 'hostname $value',
    DedupeKey.ip => 'IP address $value',
  };

  Map<String, List<int>> _bucket(String? Function(DeviceIdentity) keyOf) {
    final buckets = <String, List<int>>{};
    for (var i = 0; i < identities.length; i++) {
      final value = keyOf(identities[i]);
      if (value != null) (buckets[value] ??= []).add(i);
    }
    return buckets;
  }

  void joinOnMac() {
    final buckets = _bucket((identity) => identity.macKey);
    for (final value in buckets.keys.toList()..sort()) {
      _joinBucket(buckets[value]!, DedupeKey.mac, value);
    }
  }

  void joinManualLinks(Iterable<ManualLink> links) {
    // With splits, the order links are applied in decides which side of a
    // split an identity lands on, so apply them in a canonical order.
    final ordered = [
      for (final link in links)
        [for (final key in link.identityKeys) ?_indexByKey[key]]..sort(),
    ]..sort(_compareIndexLists);
    for (final indices in ordered) {
      for (final index in indices.skip(1)) {
        _union(indices.first, index);
      }
    }
  }

  void joinCrossReferences() {
    final sourceIds = {for (final identity in identities) identity.sourceId};
    for (var i = 0; i < identities.length; i++) {
      final extra = identities[i].extra;
      for (final name in extra.keys.toList()..sort()) {
        if (!name.startsWith(CrossReference.prefix)) continue;
        final target = name.substring(CrossReference.prefix.length);
        final nativeId = extra[name]!.trim();
        if (target.isEmpty || nativeId.isEmpty) continue;
        final bySource = sourceIds.contains(target);
        final matches = [
          for (var j = 0; j < identities.length; j++)
            if (j != i &&
                identities[j].nativeId == nativeId &&
                (bySource
                    ? identities[j].sourceId == target
                    : identities[j].kind.name == target))
              j,
        ];
        final value = '$target:$nativeId';
        if (matches.length == 1) {
          _joinBucket([i, matches.single], DedupeKey.link, value);
        } else if (matches.length > 1) {
          final keys = [
            identities[i].key,
            for (final j in matches) identities[j].key,
          ];
          _findings.add(
            _Finding(
              DedupeReviewKind.possibleDuplicate,
              DedupeKey.link,
              value,
              keys,
              'Identity ${identities[i].key} refers to $target ID $nativeId, '
              'which ${matches.length} identities have. It was not merged.',
            ),
          );
        }
      }
    }
  }

  void joinOnHostname() {
    final buckets = _bucket((identity) {
      final name = identity.hostnameKey;
      return name == null || merger.isGenericHostname(name) ? null : name;
    });
    for (final value in buckets.keys.toList()..sort()) {
      _joinBucket(buckets[value]!, DedupeKey.hostname, value);
    }
  }

  void reviewSharedIps() {
    final buckets = _bucket((identity) => identity.ipKey);
    for (final value in buckets.keys.toList()..sort()) {
      final members = buckets[value]!;
      final roots = _rootsOf(members);
      if (roots.length < 2 || _allSplitApart(roots)) continue;
      final macSets = [
        for (final root in roots) (_macsOf(root).toList()..sort()).join(),
      ];
      final knownDifferent =
          !macSets.contains('') && macSets.toSet().length == roots.length;
      if (knownDifferent) continue;
      final keys = [for (final m in members) identities[m].key];
      _findings.add(
        _Finding(
          DedupeReviewKind.possibleDuplicate,
          DedupeKey.ip,
          value,
          keys,
          '${keys.length} identities share IP address $value. An IP address '
          'alone does not merge devices.',
        ),
      );
    }
  }

  /// Builds the devices, assigning stable IDs, and the review items.
  MergeResult finish(List<Device> previous, DateTime raisedAt) {
    final groups = [
      for (final root in _members.keys.toList()..sort())
        [...(_identitiesOf(root).toList()..sort(_compareIdentities))],
    ];

    // Previous devices by identity key and by MAC.
    final previousById = <String, Device>{};
    for (final device in previous) {
      previousById.putIfAbsent(device.id, () => device);
    }
    final prevByKey = <String, Set<String>>{};
    final prevByMac = <String, Set<String>>{};
    for (final device in previousById.values) {
      for (final identity in device.identities) {
        (prevByKey[identity.key] ??= {}).add(device.id);
        final mac = identity.macKey;
        if (mac != null) (prevByMac[mac] ??= {}).add(device.id);
      }
    }

    // Score every (group, previous device) overlap, best first.
    final candidates = <_Candidate>[];
    final overlapping = <int, Set<String>>{};
    for (var g = 0; g < groups.length; g++) {
      final sharedKeys = <String, int>{};
      final sharedMacs = <String, int>{};
      for (final identity in groups[g]) {
        for (final id in prevByKey[identity.key] ?? const <String>{}) {
          sharedKeys[id] = (sharedKeys[id] ?? 0) + 1;
        }
      }
      final groupMacs = {for (final identity in groups[g]) ?identity.macKey};
      for (final mac in groupMacs) {
        for (final id in prevByMac[mac] ?? const <String>{}) {
          sharedMacs[id] = (sharedMacs[id] ?? 0) + 1;
        }
      }
      final ids = {...sharedKeys.keys, ...sharedMacs.keys};
      overlapping[g] = ids;
      for (final id in ids) {
        candidates.add(
          _Candidate(g, id, sharedKeys[id] ?? 0, sharedMacs[id] ?? 0),
        );
      }
    }
    candidates.sort((a, b) {
      var c = b.keys.compareTo(a.keys);
      if (c != 0) return c;
      c = b.macs.compareTo(a.macs);
      if (c != 0) return c;
      // On a tie, a tracked device keeps the ID, so a retired ping-only
      // host can never hide a device it is merged with.
      final aRetired = previousById[a.previousId]!.retired ? 1 : 0;
      final bRetired = previousById[b.previousId]!.retired ? 1 : 0;
      c = aRetired.compareTo(bRetired);
      if (c != 0) return c;
      c = a.previousId.compareTo(b.previousId);
      if (c != 0) return c;
      return a.group.compareTo(b.group);
    });
    final reused = <int, Device>{};
    final taken = <String>{};
    for (final candidate in candidates) {
      if (reused.containsKey(candidate.group) ||
          taken.contains(candidate.previousId)) {
        continue;
      }
      reused[candidate.group] = previousById[candidate.previousId]!;
      taken.add(candidate.previousId);
    }

    // New IDs for the rest, avoiding every ID already handed out.
    final ids = <int, String>{
      for (final MapEntry(:key, :value) in reused.entries) key: value.id,
    };
    final used = {...ids.values};
    for (var g = 0; g < groups.length; g++) {
      if (ids.containsKey(g)) continue;
      final base = 'dev-${shortHash(_strongestKey(groups[g]))}';
      var id = base;
      for (var n = 2; used.contains(id); n++) {
        id = '$base-$n';
      }
      used.add(id);
      ids[g] = id;
    }

    final devices = <Device>[];
    final deviceIdByKey = <String, String>{};
    for (var g = 0; g < groups.length; g++) {
      final group = groups[g];
      final prev = reused[g];
      // Previous devices folded into this group without lending their ID.
      final absorbed = [
        for (final id in overlapping[g]!)
          if (!taken.contains(id)) previousById[id]!,
      ];
      final autoName = _autoName(group);
      final keepName =
          prev != null && prev.displayName != _autoName(prev.identities);
      // The commander's room for an absorbed device survives when the kept
      // device has none of its own and the absorbed devices agree.
      final Device? roomFrom;
      if (prev != null && prev.manualRoomAssignment) {
        roomFrom = prev;
      } else {
        final manual = [
          for (final d in absorbed)
            if (d.manualRoomAssignment) d,
        ];
        final agreed = {for (final d in manual) (d.roomId, d.buildingId)};
        roomFrom = agreed.length == 1 ? manual.first : prev;
      }
      devices.add(
        Device(
          id: ids[g]!,
          identities: group,
          roomId: roomFrom?.roomId,
          buildingId: roomFrom?.buildingId,
          displayName: keepName ? prev.displayName : autoName,
          deviceType: _autoType(group) ?? prev?.deviceType,
          retired: prev?.retired ?? false,
          critical:
              (prev?.critical ?? false) || absorbed.any((d) => d.critical),
          manualRoomAssignment: roomFrom?.manualRoomAssignment ?? false,
        ),
      );
      for (final identity in group) {
        deviceIdByKey[identity.key] = ids[g]!;
      }
    }
    devices.sort((a, b) => a.id.compareTo(b.id));

    final reviews = <String, DedupeReviewItem>{};
    for (final finding in _findings) {
      final keys = finding.identityKeys.toSet().toList()..sort();
      final id =
          'dedupe-${shortHash('${finding.kind.name}|${finding.key.name}|'
          '${finding.value}|${keys.join(',')}')}';
      reviews.putIfAbsent(
        id,
        () => DedupeReviewItem(
          id: id,
          kind: finding.kind,
          matchedOn: finding.key,
          value: finding.value,
          identityKeys: keys,
          deviceIds: [for (final key in keys) ?deviceIdByKey[key]],
          message: finding.message,
          raisedAt: raisedAt,
        ),
      );
    }
    final reviewItems = reviews.values.toList()
      ..sort((a, b) => a.id.compareTo(b.id));

    return MergeResult(devices: devices, reviewItems: reviewItems);
  }
}

final class _Finding {
  _Finding(this.kind, this.key, this.value, this.identityKeys, this.message);

  final DedupeReviewKind kind;
  final DedupeKey key;
  final String value;
  final List<String> identityKeys;
  final String message;
}

final class _Candidate {
  _Candidate(this.group, this.previousId, this.keys, this.macs);

  final int group;
  final String previousId;
  final int keys;
  final int macs;
}

/// Source kinds in display-name preference order.
int _kindRank(SourceKind kind) => switch (kind) {
  SourceKind.gve => 0,
  SourceKind.avsm => 1,
  SourceKind.netdisco => 2,
  SourceKind.ping => 3,
  _ => 4,
};

int _compareIdentities(DeviceIdentity a, DeviceIdentity b) {
  final c = _kindRank(a.kind).compareTo(_kindRank(b.kind));
  return c != 0 ? c : a.key.compareTo(b.key);
}

/// The key a new device ID is hashed from: its lowest MAC, else its lowest
/// identity key.
String _strongestKey(List<DeviceIdentity> group) {
  final macs = {for (final identity in group) ?identity.macKey}.toList()
    ..sort();
  if (macs.isNotEmpty) return 'mac:${macs.first}';
  final keys = [for (final identity in group) identity.key]..sort();
  return 'key:${keys.first}';
}

String? _nonBlank(String? value) {
  final trimmed = value?.trim();
  return trimmed == null || trimmed.isEmpty ? null : trimmed;
}

/// The name shown for a group: the GVE name, then the AVSM name, then a
/// hostname, then any other source's name, then the IP, MAC or key.
String _autoName(List<DeviceIdentity> identities) {
  final ordered = [...identities]..sort(_compareIdentities);
  String? first(String? Function(DeviceIdentity) pick) {
    for (final identity in ordered) {
      final value = _nonBlank(pick(identity));
      if (value != null) return value;
    }
    return null;
  }

  return first((i) => i.kind == SourceKind.gve ? i.name : null) ??
      first((i) => i.kind == SourceKind.avsm ? i.name : null) ??
      first((i) => i.hostname) ??
      first((i) => i.name) ??
      first((i) => i.ipKey ?? i.ip) ??
      first((i) => i.macKey) ??
      (ordered.isEmpty ? '' : ordered.first.key);
}

/// The first device type, in source preference order.
String? _autoType(List<DeviceIdentity> identities) {
  for (final identity in [...identities]..sort(_compareIdentities)) {
    final type = _nonBlank(identity.deviceType);
    if (type != null) return type;
  }
  return null;
}

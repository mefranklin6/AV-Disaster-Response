import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

final DateTime t0 = DateTime.utc(2026, 9, 1, 13, 5);

DeviceIdentity gve(
  String id, {
  String? name,
  String? mac,
  String? ip,
  String? host,
  String? type,
  String source = 'gve-main',
  Map<String, String> extra = const {},
}) => DeviceIdentity(
  sourceId: source,
  kind: SourceKind.gve,
  nativeId: id,
  name: name,
  mac: mac,
  ip: ip,
  hostname: host,
  deviceType: type,
  extra: extra,
);

DeviceIdentity avsm(
  String id, {
  String? name,
  Map<String, String> extra = const {},
}) => DeviceIdentity(
  sourceId: 'avsm',
  kind: SourceKind.avsm,
  nativeId: id,
  name: name,
  extra: extra,
);

DeviceIdentity nd(String id, {String? mac, String? ip, String? host}) =>
    DeviceIdentity(
      sourceId: 'netdisco',
      kind: SourceKind.netdisco,
      nativeId: id,
      mac: mac,
      ip: ip,
      hostname: host,
    );

DeviceIdentity ping(String ip, {String? mac, String? host}) => DeviceIdentity(
  sourceId: 'ping-lab',
  kind: SourceKind.ping,
  nativeId: ip,
  mac: mac,
  ip: ip,
  hostname: host,
);

const merger = DeviceMerger();

MergeResult mergeAll(
  List<DeviceIdentity> identities, {
  List<Device> previous = const [],
  List<ManualLink> links = const [],
  List<ManualSplit> splits = const [],
}) => merger.merge(
  identities,
  previous: previous,
  links: links,
  splits: splits,
  now: t0,
);

/// The identity keys of each device, as sorted lists, sorted.
List<List<String>> groupsOf(MergeResult result) => [
  for (final device in result.devices)
    [for (final identity in device.identities) identity.key]..sort(),
]..sort((a, b) => a.first.compareTo(b.first));

Device deviceWith(MergeResult result, String identityKey) => result.devices
    .singleWhere((d) => d.identities.any((i) => i.key == identityKey));

void main() {
  group('MAC', () {
    test('merges every common MAC notation across sources', () {
      final result = mergeAll([
        ping('10.20.1.15', mac: 'AABBCC001122'),
        nd('n1', mac: 'aabb.cc00.1122'),
        gve('1042', name: 'SCI 124 Projector', mac: 'aa-bb-cc-00-11-22'),
      ]);
      expect(result.devices, hasLength(1));
      final device = result.devices.single;
      expect(device.identities.map((i) => i.key), [
        'gve-main/1042',
        'netdisco/n1',
        'ping-lab/10.20.1.15',
      ]);
      expect(device.macs, {'AA:BB:CC:00:11:22'});
      expect(device.displayName, 'SCI 124 Projector');
      expect(result.reviewItems, isEmpty);
    });

    test('a MAC shared within one source goes to review, not merge', () {
      final result = mergeAll([
        ping('10.20.1.15', mac: '00:11:22:33:44:55'),
        ping('10.20.1.16', mac: '00:11:22:33:44:55'),
        gve('7', mac: '00:11:22:33:44:55'),
      ]);
      expect(result.devices, hasLength(3));
      final review = result.reviewItems.single;
      expect(review.kind, DedupeReviewKind.possibleDuplicate);
      expect(review.matchedOn, DedupeKey.mac);
      expect(review.value, '00:11:22:33:44:55');
      expect(review.identityKeys, hasLength(3));
      expect(review.deviceIds, hasLength(3));
      expect(review.message, contains('ping-lab'));
    });
  });

  group('hostname', () {
    test('merges a FQDN and a short name from different sources', () {
      final result = mergeAll([
        gve(
          '1042',
          name: 'SCI 124 Projector',
          host: 'SCI-124-PROJ1.av.example.edu',
        ),
        ping('10.20.1.15', host: 'sci-124-proj1'),
      ]);
      expect(result.devices, hasLength(1));
      expect(result.devices.single.displayName, 'SCI 124 Projector');
    });

    test('does not merge two identities from the same source', () {
      final result = mergeAll([
        gve('1', host: 'sci-124-proj1'),
        gve('2', host: 'sci-124-proj1'),
      ]);
      expect(result.devices, hasLength(2));
      expect(result.reviewItems.single.matchedOn, DedupeKey.hostname);
      expect(
        result.reviewItems.single.kind,
        DedupeReviewKind.possibleDuplicate,
      );
    });

    test('is ambiguous when one source has the name twice', () {
      final result = mergeAll([
        gve('1', host: 'sci-124-proj1'),
        gve('2', host: 'sci-124-proj1'),
        ping('10.20.1.15', host: 'sci-124-proj1'),
      ]);
      expect(result.devices, hasLength(3));
      expect(result.reviewItems.single.identityKeys, hasLength(3));
    });

    test('generic hostnames never merge', () {
      for (final name in [
        'unknown',
        'localhost',
        'dhcp-10-20-1-15',
        'Android',
      ]) {
        final result = mergeAll([
          gve('1', host: name),
          ping('10.20.1.15', host: name),
        ]);
        expect(result.devices, hasLength(2), reason: name);
        expect(result.reviewItems, isEmpty, reason: name);
      }
    });

    test('custom generic list', () {
      const custom = DeviceMerger(genericHostnames: {'av-device'});
      expect(custom.isGenericHostname('av-device'), isTrue);
      expect(custom.isGenericHostname('unknown'), isFalse);
      expect(custom.isGenericHostname('ip-10-1-2-3'), isTrue);
      const mixedCase = DeviceMerger(genericHostnames: {'AV-Device'});
      expect(mixedCase.isGenericHostname('av-device'), isTrue);
      expect(
        mixedCase.merge([
          gve('1', host: 'av-device'),
          ping('10.20.1.15', host: 'AV-DEVICE'),
        ], now: t0).devices,
        hasLength(2),
      );
      final result = custom.merge([
        gve('1', host: 'av-device'),
        ping('10.20.1.15', host: 'av-device'),
      ], now: t0);
      expect(result.devices, hasLength(2));
    });

    test('different MACs never merge, even with the same hostname', () {
      final result = mergeAll([
        gve('1', host: 'sci-124-proj1', mac: 'AA:AA:AA:00:00:01'),
        ping('10.20.1.15', host: 'sci-124-proj1', mac: 'AA:AA:AA:00:00:02'),
      ]);
      expect(result.devices, hasLength(2));
      final review = result.reviewItems.single;
      expect(review.kind, DedupeReviewKind.macConflict);
      expect(review.matchedOn, DedupeKey.hostname);
      expect(review.value, 'sci-124-proj1');
      expect(review.message, contains('AA:AA:AA:00:00:01'));
      expect(review.message, contains('AA:AA:AA:00:00:02'));
      expect(review.deviceIds, hasLength(2));
    });

    test('one side without a MAC merges', () {
      final result = mergeAll([
        gve('1', host: 'sci-124-proj1', mac: 'AA:AA:AA:00:00:01'),
        ping('10.20.1.15', host: 'sci-124-proj1'),
      ]);
      expect(result.devices, hasLength(1));
    });
  });

  group('IP', () {
    test('IP alone never merges and raises a possible duplicate', () {
      final result = mergeAll([
        gve('1', name: 'SCI 124 Projector', ip: '10.20.1.15'),
        ping('10.20.1.15'),
      ]);
      expect(result.devices, hasLength(2));
      final review = result.reviewItems.single;
      expect(review.kind, DedupeReviewKind.possibleDuplicate);
      expect(review.matchedOn, DedupeKey.ip);
      expect(review.value, '10.20.1.15');
      expect(review.identityKeys, ['gve-main/1', 'ping-lab/10.20.1.15']);
      expect(
        review.deviceIds,
        unorderedEquals(result.devices.map((d) => d.id)),
      );
      expect(review.message, contains('IP address 10.20.1.15'));
      expect(review.id, startsWith('dedupe-'));
    });

    test('no review when the devices report different MACs', () {
      final result = mergeAll([
        gve('1', ip: '10.20.1.15', mac: 'AA:AA:AA:00:00:01'),
        ping('10.20.1.15', mac: 'AA:AA:AA:00:00:02'),
      ]);
      expect(result.devices, hasLength(2));
      expect(result.reviewItems, isEmpty);
    });

    test('no review when the identities already share a device', () {
      final result = mergeAll([
        gve('1', ip: '10.20.1.15', mac: 'AA:AA:AA:00:00:01'),
        ping('10.20.1.15', mac: 'aa:aa:aa:00:00:01'),
      ]);
      expect(result.devices, hasLength(1));
      expect(result.reviewItems, isEmpty);
    });

    test('review IDs are stable across merges', () {
      final a = mergeAll([gve('1', ip: '10.20.1.15'), ping('10.20.1.15')]);
      final b = mergeAll([ping('10.20.1.15'), gve('1', ip: '10.20.1.15')]);
      expect(a.reviewItems.single.id, b.reviewItems.single.id);
    });
  });

  group('explicit links', () {
    test('a manual link forces a merge, even across different MACs', () {
      final result = mergeAll(
        [
          gve('1', ip: '10.20.1.15', mac: 'AA:AA:AA:00:00:01'),
          ping('10.20.1.15', mac: 'AA:AA:AA:00:00:02'),
          ping('10.20.1.99'),
        ],
        links: [
          ManualLink(['gve-main/1', 'ping-lab/10.20.1.15', 'missing/x']),
        ],
      );
      expect(groupsOf(result), [
        ['gve-main/1', 'ping-lab/10.20.1.15'],
        ['ping-lab/10.20.1.99'],
      ]);
      expect(result.reviewItems, isEmpty);
    });

    test('a manual link clears an IP review', () {
      final result = mergeAll(
        [gve('1', ip: '10.20.1.15'), ping('10.20.1.15')],
        links: [
          ManualLink(['gve-main/1', 'ping-lab/10.20.1.15']),
        ],
      );
      expect(result.devices, hasLength(1));
      expect(result.reviewItems, isEmpty);
    });

    test('a manual split keeps identities apart on any key', () {
      final result = mergeAll(
        [
          gve('1', mac: 'AA:AA:AA:00:00:01', host: 'sci-124-proj1'),
          nd('n1', mac: 'aa:aa:aa:00:00:01'),
          ping('10.20.1.15', host: 'sci-124-proj1'),
        ],
        splits: [
          ManualSplit(['gve-main/1', 'netdisco/n1']),
        ],
      );
      expect(groupsOf(result), [
        ['gve-main/1', 'ping-lab/10.20.1.15'],
        ['netdisco/n1'],
      ]);
      expect(result.reviewItems, isEmpty);
    });

    test('a split wins over a link', () {
      final result = mergeAll(
        [gve('1'), ping('10.20.1.15')],
        links: [
          ManualLink(['gve-main/1', 'ping-lab/10.20.1.15']),
        ],
        splits: [
          ManualSplit(['gve-main/1', 'ping-lab/10.20.1.15']),
        ],
      );
      expect(result.devices, hasLength(2));
    });

    test('a split also silences the IP review', () {
      final result = mergeAll(
        [gve('1', ip: '10.20.1.15'), ping('10.20.1.15')],
        splits: [
          ManualSplit(['gve-main/1', 'ping-lab/10.20.1.15']),
        ],
      );
      expect(result.reviewItems, isEmpty);
    });

    test('a cross-reference by kind name merges', () {
      final result = mergeAll([
        gve('1042', name: 'SCI 124 Projector'),
        avsm(
          'SCI-124/Projector 1',
          name: 'Projector 1',
          extra: {CrossReference.keyFor('gve'): '1042'},
        ),
      ]);
      expect(result.devices, hasLength(1));
      expect(result.devices.single.displayName, 'SCI 124 Projector');
    });

    test('a cross-reference by source ID picks that source', () {
      final result = mergeAll([
        gve('1042', source: 'gve-north'),
        gve('1042', source: 'gve-south'),
        avsm('a', extra: {'xref.gve-south': '1042'}),
      ]);
      expect(groupsOf(result), [
        ['avsm/a', 'gve-south/1042'],
        ['gve-north/1042'],
      ]);
    });

    test('an ambiguous cross-reference goes to review', () {
      final result = mergeAll([
        gve('1042', source: 'gve-north'),
        gve('1042', source: 'gve-south'),
        avsm('a', extra: {'xref.gve': '1042'}),
      ]);
      expect(result.devices, hasLength(3));
      final review = result.reviewItems.single;
      expect(review.matchedOn, DedupeKey.link);
      expect(review.kind, DedupeReviewKind.possibleDuplicate);
    });

    test('a cross-reference between different MACs is a conflict', () {
      final result = mergeAll([
        gve('1042', mac: 'AA:AA:AA:00:00:01'),
        nd(
          'n1',
          mac: 'AA:AA:AA:00:00:02',
        ).copyWith(extra: {'xref.gve': '1042'}),
      ]);
      expect(result.devices, hasLength(2));
      expect(result.reviewItems.single.kind, DedupeReviewKind.macConflict);
      expect(result.reviewItems.single.matchedOn, DedupeKey.link);
    });
  });

  group('determinism', () {
    final identities = [
      gve('1042', name: 'SCI 124 Projector', mac: 'AA:BB:CC:00:11:22'),
      gve('1043', name: 'SCI 124 Touch Panel', host: 'sci-124-tlp'),
      nd('n1', mac: 'aabb.cc00.1122', ip: '10.20.1.15'),
      ping('10.20.1.15', mac: 'AABBCC001122'),
      ping('10.20.1.16', host: 'sci-124-tlp.av.example.edu'),
      ping('10.20.1.17'),
      gve('1044', ip: '10.20.1.17'),
    ];

    test('input order does not matter', () {
      final a = mergeAll(identities);
      final b = mergeAll(identities.reversed.toList());
      expect(b.devices, a.devices);
      expect(b.reviewItems, a.reviewItems);
    });

    test('new IDs are dev- plus a hash of the strongest key', () {
      final result = mergeAll(identities);
      for (final device in result.devices) {
        expect(device.id, matches(RegExp(r'^dev-[0-9a-f]{12}$')));
      }
      // The ID is hashed from the MAC, so it is the same without any
      // previous devices even when the group changes.
      final before = deviceWith(result, 'gve-main/1042').id;
      final changed = mergeAll([
        ...identities,
        nd('n2', mac: 'AA:BB:CC:00:11:22'),
      ]);
      expect(deviceWith(changed, 'gve-main/1042').id, before);
      // NetDisco now reports the MAC twice: its identities stay apart, and
      // GVE and ping still merge.
      expect(
        deviceWith(changed, 'gve-main/1042').identities.map((i) => i.key),
        ['gve-main/1042', 'ping-lab/10.20.1.15'],
      );
      expect(
        changed.reviewItems.where((r) => r.matchedOn == DedupeKey.mac),
        hasLength(1),
      );
    });

    test('new IDs are pinned, so stored IDs survive upgrades', () {
      // FNV-1a of "mac:AA:BB:CC:00:11:22" and "key:ping-lab/10.20.1.15".
      // Changing the hash would give every device a new ID.
      expect(
        mergeAll([ping('10.20.1.15', mac: 'AA:BB:CC:00:11:22')])
            .devices
            .single
            .id,
        'dev-7c0126c61796',
      );
      expect(
        mergeAll([ping('10.20.1.15')]).devices.single.id,
        'dev-01ca06abe5a4',
      );
    });

    test('the order of links and splits does not matter', () {
      // A split between a/1 and c/1 means the two links cannot both apply;
      // which one wins must not depend on the order they are passed in.
      final identities = [gve('1'), nd('n1'), ping('10.20.1.15')];
      final links = [
        ManualLink(['gve-main/1', 'netdisco/n1']),
        ManualLink(['netdisco/n1', 'ping-lab/10.20.1.15']),
      ];
      final splits = [
        ManualSplit(['gve-main/1', 'ping-lab/10.20.1.15']),
        ManualSplit(['gve-main/1', 'missing/x']),
      ];
      final a = mergeAll(identities, links: links, splits: splits);
      final b = mergeAll(
        identities.reversed.toList(),
        links: links.reversed.toList(),
        splits: splits.reversed.toList(),
      );
      expect(groupsOf(b), groupsOf(a));
      expect(b.devices, a.devices);
      expect(groupsOf(a), [
        ['gve-main/1', 'netdisco/n1'],
        ['ping-lab/10.20.1.15'],
      ]);
    });

    test('a later identity with the same key wins', () {
      final result = mergeAll([
        gve('1', name: 'Old name'),
        gve('1', name: 'New name'),
      ]);
      expect(result.devices.single.displayName, 'New name');
      expect(result.devices.single.identities, hasLength(1));
    });
  });

  group('stable IDs', () {
    test('flags and overrides survive a re-merge with changed identities', () {
      final first = mergeAll([
        gve('1042', name: 'SCI 124 Projector', mac: 'AA:BB:CC:00:11:22'),
        ping('10.20.1.15', mac: 'AABBCC001122'),
      ]);
      final original = first.devices.single;
      final edited = original.copyWith(
        roomId: 'sci-124',
        buildingId: 'sci',
        manualRoomAssignment: true,
        critical: true,
        retired: true,
        displayName: 'Lecture Hall A projector',
      );

      // DHCP moved the ping identity, NetDisco joined, and GVE renamed it.
      final second = mergeAll(
        [
          gve('1042', name: 'SCI-124 Proj', mac: 'AA:BB:CC:00:11:22'),
          ping('10.20.1.40', mac: 'AABBCC001122'),
          nd('n1', mac: 'aa:bb:cc:00:11:22'),
        ],
        previous: [edited],
      );
      final device = second.devices.single;
      expect(device.id, original.id);
      expect(device.roomId, 'sci-124');
      expect(device.buildingId, 'sci');
      expect(device.manualRoomAssignment, isTrue);
      expect(device.critical, isTrue);
      expect(device.retired, isTrue);
      expect(device.displayName, 'Lecture Hall A projector');
      expect(device.identities, hasLength(3));
    });

    test('an automatic name follows the source', () {
      final first = mergeAll([gve('1042', name: 'SCI 124 Projector')]);
      final second = mergeAll([
        gve('1042', name: 'SCI-124 Proj'),
      ], previous: first.devices);
      expect(second.devices.single.id, first.devices.single.id);
      expect(second.devices.single.displayName, 'SCI-124 Proj');
    });

    test('a shared MAC alone keeps the ID', () {
      final first = mergeAll([ping('10.20.1.15', mac: 'AA:BB:CC:00:11:22')]);
      final second = mergeAll([
        ping('10.20.1.99', mac: 'AA:BB:CC:00:11:22'),
      ], previous: first.devices);
      expect(second.devices.single.id, first.devices.single.id);
    });

    test('on a split, the group sharing the most keys keeps the ID', () {
      final first = mergeAll([
        gve('1', host: 'sci-124-proj1'),
        nd('n1', host: 'sci-124-proj1'),
        ping('10.20.1.15', host: 'sci-124-proj1'),
      ]);
      final old = first.devices.single.copyWith(roomId: 'sci-124');
      final second = mergeAll(
        [
          gve('1', host: 'sci-124-proj1'),
          nd('n1', host: 'sci-124-proj1'),
          ping('10.20.1.15', host: 'sci-124-proj1'),
        ],
        previous: [old],
        splits: [
          ManualSplit(['gve-main/1', 'ping-lab/10.20.1.15']),
          ManualSplit(['netdisco/n1', 'ping-lab/10.20.1.15']),
        ],
      );
      expect(second.devices, hasLength(2));
      final kept = deviceWith(second, 'gve-main/1');
      expect(kept.id, old.id);
      expect(kept.roomId, 'sci-124');
      final splitOff = deviceWith(second, 'ping-lab/10.20.1.15');
      expect(splitOff.id, isNot(old.id));
      expect(splitOff.roomId, isNull);
    });

    test('on a merge, the best match gives the ID and critical carries', () {
      final first = mergeAll([
        gve('1', name: 'SCI 124 Projector'),
        nd('n1'),
        ping('10.20.1.15'),
      ]);
      final gveDevice = deviceWith(first, 'gve-main/1');
      final pingDevice = deviceWith(
        first,
        'ping-lab/10.20.1.15',
      ).copyWith(critical: true);
      final ndDevice = deviceWith(first, 'netdisco/n1');
      final second = mergeAll(
        [gve('1', name: 'SCI 124 Projector'), nd('n1'), ping('10.20.1.15')],
        previous: [gveDevice, pingDevice, ndDevice],
        links: [
          ManualLink(['gve-main/1', 'ping-lab/10.20.1.15']),
        ],
      );
      final merged = deviceWith(second, 'gve-main/1');
      // Both previous devices share one key; the lower ID wins the tie.
      final expectedId = ([gveDevice.id, pingDevice.id]..sort()).first;
      expect(merged.id, expectedId);
      expect(merged.critical, isTrue);
      expect(deviceWith(second, 'netdisco/n1').id, ndDevice.id);
    });

    test('on a tie, a retired device does not hide a tracked one', () {
      final first = mergeAll([
        gve('1', name: 'SCI 124 Projector'),
        ping('10.20.1.15'),
      ]);
      final gveDevice = deviceWith(first, 'gve-main/1');
      final retiredPing = deviceWith(
        first,
        'ping-lab/10.20.1.15',
      ).copyWith(retired: true);
      // Make sure the retired device would win a plain ID tie-break.
      expect(retiredPing.id.compareTo(gveDevice.id), lessThan(0));
      final second = mergeAll(
        [gve('1', name: 'SCI 124 Projector'), ping('10.20.1.15')],
        previous: [gveDevice, retiredPing],
        links: [
          ManualLink(['gve-main/1', 'ping-lab/10.20.1.15']),
        ],
      );
      final merged = second.devices.single;
      expect(merged.id, gveDevice.id);
      expect(merged.retired, isFalse);
    });

    test('a retired device that shares more keys stays retired', () {
      final first = mergeAll([
        gve('1', mac: 'AA:BB:CC:00:11:22'),
        nd('n1', mac: 'AA:BB:CC:00:11:22'),
      ]);
      final retired = first.devices.single.copyWith(retired: true);
      final second = mergeAll(
        [
          gve('1', mac: 'AA:BB:CC:00:11:22'),
          nd('n1', mac: 'AA:BB:CC:00:11:22'),
          ping('10.20.1.15', mac: 'AA:BB:CC:00:11:22'),
        ],
        previous: [retired],
      );
      expect(second.devices.single.id, retired.id);
      expect(second.devices.single.retired, isTrue);
    });

    test('a manual room of an absorbed device carries over', () {
      final first = mergeAll([gve('1'), ping('10.20.1.15')]);
      // The lower ID wins the tie and keeps its automatic room; the other
      // device, which the commander placed by hand, is absorbed.
      final byId = [...first.devices]..sort((a, b) => a.id.compareTo(b.id));
      final winner = byId[0].copyWith(roomId: 'auto-room', buildingId: 'lib');
      final absorbed = byId[1].copyWith(
        roomId: 'sci-124',
        buildingId: 'sci',
        manualRoomAssignment: true,
      );
      final second = mergeAll(
        [gve('1'), ping('10.20.1.15')],
        previous: [winner, absorbed],
        links: [
          ManualLink(['gve-main/1', 'ping-lab/10.20.1.15']),
        ],
      );
      final merged = second.devices.single;
      expect(merged.id, winner.id);
      expect(merged.roomId, 'sci-124');
      expect(merged.buildingId, 'sci');
      expect(merged.manualRoomAssignment, isTrue);
    });

    test('absorbed manual rooms that disagree are not carried', () {
      final first = mergeAll([gve('1'), nd('n1'), ping('10.20.1.15')]);
      final kept = deviceWith(first, 'gve-main/1').copyWith(roomId: 'auto');
      Device manual(String key, String room) => deviceWith(
        first,
        key,
      ).copyWith(roomId: room, manualRoomAssignment: true);
      final second = mergeAll(
        [gve('1'), nd('n1'), ping('10.20.1.15')],
        previous: [
          // Two shared keys, so the GVE device keeps its ID.
          kept.copyWith(identities: [...kept.identities, nd('n1')]),
          manual('ping-lab/10.20.1.15', 'sci-124'),
          manual('netdisco/n1', 'sci-130'),
        ],
        links: [
          ManualLink(['gve-main/1', 'netdisco/n1', 'ping-lab/10.20.1.15']),
        ],
      );
      final merged = second.devices.single;
      expect(merged.id, kept.id);
      expect(merged.roomId, 'auto');
      expect(merged.manualRoomAssignment, isFalse);
    });

    test('a previous device with no identities left is dropped', () {
      final first = mergeAll([gve('1'), ping('10.20.1.15')]);
      final second = mergeAll([gve('1')], previous: first.devices);
      expect(second.devices, hasLength(1));
      expect(second.devices.single.id, deviceWith(first, 'gve-main/1').id);
    });
  });

  group('display name and type', () {
    test('prefers GVE, then AVSM, then hostname, then IP', () {
      expect(
        mergeAll([
          avsm('a', name: 'Projector 1').copyWith(extra: {'xref.gve': '1'}),
          gve('1', name: 'SCI 124 Projector', host: 'sci-124-proj1'),
        ]).devices.single.displayName,
        'SCI 124 Projector',
      );
      expect(
        mergeAll([
          avsm('a', name: 'Projector 1', extra: {'xref.netdisco': 'n1'}),
          nd('n1', host: 'sci-124-proj1'),
        ]).devices.single.displayName,
        'Projector 1',
      );
      expect(
        mergeAll([ping('10.20.1.15', host: 'sci-124-proj1.av.example.edu')])
            .devices
            .single
            .displayName,
        'sci-124-proj1.av.example.edu',
      );
      expect(
        mergeAll([ping('10.20.1.15')]).devices.single.displayName,
        '10.20.1.15',
      );
    });

    test('device type comes from the preferred source', () {
      final result = mergeAll([
        gve('1', mac: 'AA:BB:CC:00:11:22', type: 'Projector'),
        DeviceIdentity(
          sourceId: 'netdisco',
          kind: SourceKind.netdisco,
          nativeId: 'n1',
          mac: 'AA:BB:CC:00:11:22',
          deviceType: 'Host',
        ),
      ]);
      expect(result.devices.single.deviceType, 'Projector');
    });
  });

  group('JSON', () {
    test('review items round-trip', () {
      final review = mergeAll([gve('1', ip: '10.20.1.15'), ping('10.20.1.15')])
          .reviewItems
          .single;
      final decoded = DedupeReviewItem.fromJson(
        jsonDecode(jsonEncode(review.toJson())),
      );
      expect(decoded, review);
      expect(decoded.hashCode, review.hashCode);
    });

    test('manual rules round-trip', () {
      final link = ManualLink(['b/2', 'a/1']);
      final split = ManualSplit(['c/3', 'a/1']);
      expect(link.toJson(), {
        'identityKeys': ['a/1', 'b/2'],
      });
      expect(ManualLink.fromJson(jsonDecode(jsonEncode(link.toJson()))), link);
      expect(
        ManualSplit.fromJson(jsonDecode(jsonEncode(split.toJson()))),
        split,
      );
    });
  });
}

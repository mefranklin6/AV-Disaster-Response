import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:test/test.dart';

final t0 = DateTime.utc(2026, 9, 1, 8);
final t1 = DateTime.utc(2026, 9, 8, 8);
final t2 = DateTime.utc(2026, 9, 15, 8);

final sciAv = SubnetSpec(
  cidr: '10.20.30.0/24',
  label: 'Science Hall AV',
  buildingId: 'sci',
);
final libAv = SubnetSpec(cidr: '10.20.40.0/24', label: 'Library AV');

ScanResult hit(
  String ip, {
  String? mac,
  String? hostname,
  String? vendor,
  DateTime? at,
}) => ScanResult(
  ip: ip,
  mac: mac,
  hostname: hostname,
  ouiVendor: vendor,
  seenAt: at ?? t0,
);

NetworkBaseline baseline() => createBaseline(
  id: 'fall',
  label: 'Fall term',
  results: [
    hit('10.20.30.12', mac: '00:00:5A:00:00:12', hostname: 'sci-112-proj1'),
    hit('10.20.30.11', mac: '00:00:5A:00:00:11', hostname: 'sci-111-proj1'),
    hit('10.20.30.13', hostname: 'sci-113-dsp'),
    hit('10.20.40.20', mac: '00:05:A6:00:00:20'),
  ],
  subnets: [sciAv, libAv],
  now: t0,
);

void main() {
  group('createBaseline', () {
    test('builds sorted entries, version 1, in UTC', () {
      final b = createBaseline(
        id: 'b1',
        results: [
          hit('10.20.30.20', at: t1),
          hit('10.20.30.3', mac: 'aa-bb-cc-00-00-03', at: t0),
        ],
        subnets: [sciAv],
        now: t1.toLocal(),
      );
      expect(b.entries.map((e) => e.ip), ['10.20.30.3', '10.20.30.20']);
      expect(b.entries.first.mac, 'AA:BB:CC:00:00:03');
      expect(b.entries.first.firstSeen, t0);
      expect(b.version, 1);
      expect(b.createdAt.isUtc, isTrue);
      expect(b.createdAt, t1);
      expect(b.subnets, [sciAv]);
    });

    test('merges duplicate sightings of one address', () {
      final b = createBaseline(
        id: 'b1',
        results: [
          hit('10.20.30.5', mac: '00:00:5A:00:00:05', at: t0),
          hit('10.20.30.5', hostname: 'sci-105-proj1', at: t1),
        ],
        subnets: [sciAv],
        now: t1,
      );
      final entry = b.entries.single;
      expect(entry.mac, '00:00:5A:00:00:05');
      expect(entry.hostname, 'sci-105-proj1');
      expect(entry.lastSeen, t1);
    });
  });

  group('diffBaseline', () {
    test('sorts hosts into new, missing, changed and unchanged', () {
      final b = retireHosts(baseline(), ['10.20.40.20'], now: t0);
      final diff = diffBaseline(b, [
        hit(
          '10.20.30.11',
          mac: '00:00:5A:00:00:11',
          hostname: 'SCI-111-PROJ1.',
        ),
        hit('10.20.30.12', mac: '00:00:5A:00:00:99', hostname: 'sci-112-proj2'),
        hit('10.20.30.13', mac: '00:00:5A:00:00:13'),
        hit('10.20.30.50'),
        hit('10.20.40.20'),
      ]);
      expect(diff.newHosts.map((h) => h.ip), ['10.20.30.50']);
      expect(diff.missingHosts, isEmpty);
      expect(diff.changedMac.single.entry.ip, '10.20.30.12');
      expect(diff.changedMac.single.before, '00:00:5A:00:00:12');
      expect(diff.changedMac.single.after, '00:00:5A:00:00:99');
      expect(diff.changedHostname.single.after, 'sci-112-proj2');
      // Case and trailing dot are not a hostname change; a MAC appearing
      // where there was none is not a MAC change.
      expect(diff.unchanged.map((e) => e.ip), ['10.20.30.11', '10.20.30.13']);
      expect(diff.retiredSeen.single.ip, '10.20.40.20');
      expect(diff.isClean, isFalse);
    });

    test('missing hosts exclude retired ones and unswept subnets', () {
      final b = retireHosts(baseline(), ['10.20.30.13'], now: t0);
      final diff = diffBaseline(b, [hit('10.20.30.11')], sweptSubnets: [sciAv]);
      expect(diff.missingHosts.map((e) => e.ip), ['10.20.30.12']);

      final all = diffBaseline(b, [hit('10.20.30.11')]);
      expect(all.missingHosts.map((e) => e.ip), ['10.20.30.12', '10.20.40.20']);
    });

    test('an empty swept list means nothing was swept', () {
      final diff = diffBaseline(baseline(), [
        hit('10.20.30.11'),
      ], sweptSubnets: const []);
      expect(diff.missingHosts, isEmpty);
      expect(diff.unchanged.map((e) => e.ip), ['10.20.30.11']);
    });

    test('a baseline without subnets is compared everywhere', () {
      final b = baseline().copyWith(subnets: const []);
      final diff = diffBaseline(b, [hit('10.20.30.11')]);
      expect(diff.missingHosts.map((e) => e.ip), [
        '10.20.30.12',
        '10.20.30.13',
        '10.20.40.20',
      ]);
    });

    test('invalid swept subnets cover no host, never every host', () {
      final diff = diffBaseline(
        baseline(),
        [hit('10.20.30.11')],
        sweptSubnets: [SubnetSpec(cidr: '10.20.300.0/24', label: 'typo')],
      );
      expect(diff.missingHosts, isEmpty);
    });

    test('an identical scan is clean', () {
      final b = baseline();
      final diff = diffBaseline(b, [
        for (final e in b.entries)
          hit(e.ip, mac: e.mac, hostname: e.hostname, at: t1),
      ]);
      expect(diff.isClean, isTrue);
      expect(diff.unchanged, hasLength(4));
    });
  });

  group('mergeScanIntoBaseline', () {
    final scan = [
      hit('10.20.30.11', mac: '00:00:5A:00:00:11', at: t1),
      hit(
        '10.20.30.12',
        mac: '00:00:5A:00:00:99',
        hostname: 'sci-112-new',
        at: t1,
      ),
      hit(
        '10.20.30.13',
        mac: '00:00:5A:00:00:13',
        vendor: 'Example Networks Inc.',
        at: t1,
      ),
      hit('10.20.30.50', at: t1),
    ];

    test('updates lastSeen and fills gaps, but adds nothing unasked', () {
      final merged = mergeScanIntoBaseline(baseline(), scan, now: t2);
      expect(merged.version, 2);
      expect(merged.createdAt, t2);
      expect(merged.entryFor('10.20.30.50'), isNull);
      expect(merged.entryFor('10.20.30.11')!.lastSeen, t1);
      expect(merged.entryFor('10.20.30.11')!.firstSeen, t0);
      expect(merged.entryFor('10.20.40.20')!.lastSeen, t0);
      final filled = merged.entryFor('10.20.30.13')!;
      expect(filled.mac, '00:00:5A:00:00:13');
      expect(filled.ouiVendor, 'Example Networks Inc.');
      // Changed values are kept until accepted.
      final changed = merged.entryFor('10.20.30.12')!;
      expect(changed.mac, '00:00:5A:00:00:12');
      expect(changed.hostname, 'sci-112-proj1');
      expect(changed.lastSeen, t1);
    });

    test('adopts changes and new hosts the user accepted', () {
      final merged = mergeScanIntoBaseline(
        baseline(),
        scan,
        now: t2,
        acceptNew: {'10.20.30.50'},
        acceptChangesFor: {'10.20.30.12'},
      );
      expect(merged.entryFor('10.20.30.50')!.firstSeen, t1);
      expect(merged.entryFor('10.20.30.12')!.mac, '00:00:5A:00:00:99');
      expect(merged.entryFor('10.20.30.12')!.hostname, 'sci-112-new');
      expect(merged.entries.map((e) => e.ip).toList(), [
        '10.20.30.11',
        '10.20.30.12',
        '10.20.30.13',
        '10.20.30.50',
        '10.20.40.20',
      ]);
    });

    test('an adopted MAC change drops the old vendor', () {
      final b = createBaseline(
        id: 'b',
        results: [
          hit(
            '10.20.30.12',
            mac: '00:00:5A:00:00:12',
            vendor: 'Example Networks Inc.',
          ),
        ],
        subnets: [sciAv],
        now: t0,
      );
      // New hardware with a randomized MAC: no vendor.
      final swapped = [hit('10.20.30.12', mac: '02:11:22:33:44:55', at: t1)];
      final kept = mergeScanIntoBaseline(b, swapped, now: t2);
      expect(kept.entryFor('10.20.30.12')!.ouiVendor, 'Example Networks Inc.');
      final adopted = mergeScanIntoBaseline(
        b,
        swapped,
        now: t2,
        acceptChangesFor: {'10.20.30.12'},
      );
      final entry = adopted.entryFor('10.20.30.12')!;
      expect(entry.mac, '02:11:22:33:44:55');
      expect(entry.ouiVendor, isNull);
    });

    test('acceptNewHosts adds only new addresses', () {
      final b = baseline();
      final merged = acceptNewHosts(b, [
        hit('10.20.30.60', at: t1),
        hit('10.20.30.11', mac: '00:00:5A:00:00:77', at: t1),
      ], now: t2);
      expect(merged.entries, hasLength(5));
      expect(merged.entryFor('10.20.30.11')!.mac, '00:00:5A:00:00:11');
    });

    test('keeps retirement and coverage', () {
      var b = retireHosts(baseline(), ['10.20.30.11'], now: t0);
      b = b.copyWith(
        entries: [
          for (final e in b.entries)
            e.ip == '10.20.30.12' ? e.copyWith(coveredBySourceIds: {'gve'}) : e,
        ],
      );
      final merged = mergeScanIntoBaseline(b, scan, now: t2);
      expect(merged.entryFor('10.20.30.11')!.retired, isTrue);
      expect(merged.entryFor('10.20.30.12')!.coveredBySourceIds, {'gve'});
    });
  });

  test('retireHosts and unretireHosts', () {
    final retired = retireHosts(baseline(), ['10.20.30.11'], now: t1);
    final entry = retired.entryFor('10.20.30.11')!;
    expect(entry.retired, isTrue);
    expect(entry.retiredAt, t1);
    expect(retired.version, 2);
    final back = unretireHosts(retired, ['10.20.30.11'], now: t2);
    expect(back.entryFor('10.20.30.11')!.retired, isFalse);
    expect(back.entryFor('10.20.30.11')!.retiredAt, isNull);
    expect(back.version, 3);
  });

  group('markCoverage', () {
    DeviceIdentity id(
      String source,
      SourceKind kind, {
      String? mac,
      String? ip,
    }) => DeviceIdentity(
      sourceId: source,
      kind: kind,
      nativeId: '${mac ?? ''}${ip ?? ''}',
      mac: mac,
      ip: ip,
    );

    test('matches by MAC first, then by address when MACs agree', () {
      final marked = markCoverage(baseline(), [
        // MAC match, even at a different address.
        id('gve', SourceKind.gve, mac: '00-00-5a-00-00-11', ip: '10.9.9.9'),
        // Address match where the entry has no MAC.
        id('avsm', SourceKind.avsm, ip: '10.20.30.13'),
        // Same address, different MAC: a different device.
        id('gve', SourceKind.gve, mac: '00:00:5A:00:00:EE', ip: '10.20.30.12'),
        // Address match where the identity has no MAC.
        id('avsm', SourceKind.avsm, ip: '10.20.40.20'),
        id('gve', SourceKind.gve, mac: '00:05:A6:00:00:20'),
      ]);
      expect(marked.entryFor('10.20.30.11')!.coveredBySourceIds, {'gve'});
      expect(marked.entryFor('10.20.30.12')!.isCovered, isFalse);
      expect(marked.entryFor('10.20.30.13')!.coveredBySourceIds, {'avsm'});
      expect(marked.entryFor('10.20.40.20')!.coveredBySourceIds, {
        'avsm',
        'gve',
      });
      expect(marked.version, 1);
    });

    test('ignores ping and NetDisco identities by default', () {
      final marked = markCoverage(baseline(), [
        id('ping', SourceKind.ping, ip: '10.20.30.11'),
        id('nd', SourceKind.netdisco, mac: '00:00:5A:00:00:12'),
      ]);
      expect(marked.entries.any((e) => e.isCovered), isFalse);
      final withNetDisco = markCoverage(
        baseline(),
        [id('nd', SourceKind.netdisco, mac: '00:00:5A:00:00:12')],
        ignoreKinds: {SourceKind.ping},
      );
      expect(withNetDisco.entryFor('10.20.30.12')!.coveredBySourceIds, {'nd'});
    });

    test('recomputes coverage from scratch', () {
      final once = markCoverage(baseline(), [
        id('gve', SourceKind.gve, ip: '10.20.30.13'),
      ]);
      final again = markCoverage(once, []);
      expect(again.entries.any((e) => e.isCovered), isFalse);
    });

    test('monitoredEntries skips retired and covered hosts', () {
      var b = markCoverage(baseline(), [
        id('gve', SourceKind.gve, mac: '00:00:5A:00:00:11'),
      ]);
      b = retireHosts(b, ['10.20.30.12'], now: t1);
      expect(monitoredEntries(b).map((e) => e.ip), [
        '10.20.30.13',
        '10.20.40.20',
      ]);
    });
  });
}

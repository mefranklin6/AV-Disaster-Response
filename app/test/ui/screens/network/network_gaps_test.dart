// The Network page: MAC addresses from NetDisco in the hosts found, saved
// sweep settings, ignored differences that are saved per baseline, and the
// vendor list message for files that had not changed.

import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:av_disaster_response/services/scan_service.dart';
import 'package:av_disaster_response/ui/screens/network/network_format.dart';
import 'package:av_disaster_response/ui/screens/network/sweep_section.dart';
import 'package:av_disaster_response/ui/screens/network/vendor_list_section.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/ui_helpers.dart';
import '../../../services/fakes.dart';
import 'network_harness.dart';

const Size _tall = Size(1280, 4000);

/// NetDisco whose answer waits for [gate], so a test can cancel the sweep
/// during the lookup.
final class _GatedNetdisco implements RemoteMacLookup {
  final Completer<Map<String, String>> gate = Completer();
  int asked = 0;

  @override
  String get name => 'NetDisco';

  @override
  int get batchSize => 64;

  @override
  Future<Map<String, String>> lookup(List<String> ips) {
    asked++;
    return gate.future;
  }
}

/// What was spoken at once (announceNow) since the last call.
List<String> spoken(WidgetTester tester) => [
  for (final a in tester.takeAnnouncements()) a.message,
];

void main() {
  group('MAC addresses from NetDisco', () {
    Future<NetworkHarness> swept(
      WidgetTester tester, {
      FakeNetdiscoMacs? netdisco,
    }) async {
      final h = await NetworkHarness.create(
        signedOffAt: DateTime.utc(2026, 12, 1),
        remoteMacs: netdisco,
        net: FakeNetwork(
          up: {'10.9.0.1', '10.9.0.2', '10.9.0.3'},
          macs: {'10.9.0.1': '00:11:22:33:44:01'},
        ),
      );
      await h.pump(tester, size: _tall);
      await tapOn(tester, find.text('Start sweep'));
      await h.waitForSweep(tester);
      return h;
    }

    testWidgets('are asked for once and marked in the hosts found', (
      tester,
    ) async {
      final netdisco = FakeNetdiscoMacs({'10.9.0.2': 'aa-bb-cc-00-00-02'});
      final h = await swept(tester, netdisco: netdisco);
      expect(netdisco.asked, [
        ['10.9.0.2', '10.9.0.3'],
      ]);
      expect(find.text('Finished'), findsOneWidget);
      expect(
        find.text(
          "MAC addresses: 1 from this computer's ARP table, 1 from NetDisco, "
          '1 unknown. NetDisco did not know the others.',
        ),
        findsOneWidget,
      );
      await reveal(tester, find.text('AA:BB:CC:00:00:02 (from NetDisco)'));
      expect(find.text('00:11:22:33:44:01'), findsOneWidget);

      // The filter finds hosts by where their MAC address came from.
      await tester.enterText(
        find.widgetWithText(TextField, 'Filter hosts found'),
        'netdisco',
      );
      await tester.pump();
      expect(find.text('1 of 3 hosts match.'), findsOneWidget);

      // A baseline keeps the MAC address.
      await tapOn(tester, find.text('Create baseline from the last sweep'));
      expect(
        h.config.current.baselines.single.entryFor('10.9.0.2')!.mac,
        'AA:BB:CC:00:00:02',
      );
    });

    testWidgets('a NetDisco failure is a warning; the sweep finishes', (
      tester,
    ) async {
      final netdisco = FakeNetdiscoMacs({})
        ..fail = NetscanException('NetDisco could not be reached.');
      await swept(tester, netdisco: netdisco);
      expect(find.text('Finished'), findsOneWidget);
      final note = find.text(
        "MAC addresses: 1 from this computer's ARP table, 2 unknown. "
        'NetDisco could not be reached. MAC addresses it did not give are '
        'unknown. The sweep itself is complete.',
      );
      expect(note, findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(of: note, matching: find.byType(InlineNote)),
          matching: find.byIcon(Icons.warning_amber_outlined),
        ),
        findsOneWidget,
      );
    });

    testWidgets('without NetDisco the page says the MACs are unknown', (
      tester,
    ) async {
      await swept(tester);
      expect(find.text('Finished'), findsOneWidget);
      expect(
        find.textContaining(
          'NetDisco is not set up or is turned off, so MAC addresses this '
          "computer's ARP table does not have",
        ),
        findsOneWidget,
      );
    });
  });

  group('macSourceText', () {
    SweepOutcome outcome(RemoteMacReport? report, {int hosts = 2}) =>
        SweepOutcome(
          results: [
            for (var n = 1; n <= hosts; n++)
              ScanResult(
                ip: '10.9.0.$n',
                mac: n == 1 ? '00:11:22:33:44:01' : null,
                seenAt: DateTime.utc(2026, 12, 24),
              ),
          ],
          cancelled: false,
          probed: 6,
          total: 6,
          startedAt: DateTime.utc(2026, 12, 24),
          finishedAt: DateTime.utc(2026, 12, 24),
          remoteMacs: report,
        );

    test('says nothing when MACs were not looked up or no host answered', () {
      expect(macSourceText(outcome(null)), isNull);
      expect(
        macSourceText(
          outcome(RemoteMacReport(state: RemoteMacState.notNeeded), hosts: 0),
        ),
        isNull,
      );
    });

    test('names the limit and a cancel', () {
      final limited = outcome(
        RemoteMacReport(
          state: RemoteMacState.limited,
          source: 'NetDisco',
          needed: 1,
        ),
      );
      expect(macSourceText(limited), contains('was asked about the first'));
      expect(macLookupFellShort(limited), isTrue);
      final cancelled = outcome(
        RemoteMacReport(
          state: RemoteMacState.cancelled,
          source: 'NetDisco',
          needed: 1,
        ),
      );
      expect(
        macSourceText(cancelled),
        contains('The NetDisco lookup was cancelled'),
      );
    });
  });

  group('sweepResultText after a cancel', () {
    SweepOutcome cancelledAt(int probed) => SweepOutcome(
      results: [
        ScanResult(
          ip: '10.9.0.1',
          mac: '00:11:22:33:44:01',
          seenAt: DateTime.utc(2026, 12, 24),
        ),
      ],
      cancelled: true,
      probed: probed,
      total: 6,
      startedAt: DateTime.utc(2026, 12, 24),
      finishedAt: DateTime.utc(2026, 12, 24),
    );

    test('while pinging, nothing was looked up', () {
      expect(
        sweepResultText(ScanStatus(outcome: cancelledAt(3))),
        'Sweep cancelled after 3 of 6 addresses: 1 host found. Hostnames and '
        'MAC addresses were not looked up.',
      );
    });

    test('while looking up, some details were found', () {
      expect(
        sweepResultText(ScanStatus(outcome: cancelledAt(6))),
        'Sweep cancelled while looking up hostnames and MAC addresses: 1 host '
        'found in 6 addresses. Some hostnames and MAC addresses were not '
        'looked up.',
      );
    });

    testWidgets('a cancel during the NetDisco lookup says so', (tester) async {
      final netdisco = _GatedNetdisco();
      final h = await NetworkHarness.create(
        signedOffAt: DateTime.utc(2026, 12, 1),
        remoteMacs: netdisco,
        net: FakeNetwork(
          up: {'10.9.0.1', '10.9.0.2'},
          macs: {'10.9.0.1': '00:11:22:33:44:01'},
        ),
      );
      await h.pump(tester, size: _tall);
      await tapOn(tester, find.text('Start sweep'));
      for (var i = 0; i < 100 && netdisco.asked == 0; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(netdisco.asked, 1);
      await tapOn(tester, find.text('Cancel sweep'));
      await h.waitForSweep(tester);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(
        find.text(
          'Sweep cancelled while looking up hostnames and MAC addresses: 2 '
          'hosts found in 6 addresses. Some hostnames and MAC addresses were '
          'not looked up.',
        ),
        findsOneWidget,
      );
      expect(
        find.textContaining('The NetDisco lookup was cancelled'),
        findsOneWidget,
      );
      netdisco.gate.complete({});
    });
  });

  group('sweep settings', () {
    testWidgets('are saved as they change and come back next time', (
      tester,
    ) async {
      final h = await NetworkHarness.create(
        signedOffAt: DateTime.utc(2026, 12, 1),
      );
      await h.pump(tester, size: _tall);
      final rate = find.widgetWithText(TextField, 'Requests per second');
      final pings = find.widgetWithText(TextField, 'Pings at once');
      await reveal(tester, rate);
      await tester.enterText(rate, '20');
      await tester.enterText(pings, '8');
      await settle(tester);
      var saved = (await h.store.loadPreferences('network'))!;
      expect(saved['sweepRate'], 20);
      expect(saved['sweepConcurrency'], 8);

      // A value out of range is not saved.
      await tester.enterText(rate, '500');
      await settle(tester);
      expect((await h.store.loadPreferences('network'))!['sweepRate'], 20);
      await tester.enterText(rate, '20');
      await settle(tester);

      // Closing and opening the app keeps them.
      final again = h.reopen();
      await again.pump(tester, size: _tall);
      await reveal(tester, rate);
      expect(tester.widget<TextField>(rate).controller!.text, '20');
      expect(tester.widget<TextField>(pings).controller!.text, '8');

      // A sweep uses them.
      await tapOn(tester, find.text('Start sweep'));
      await again.waitForSweep(tester);
      expect(find.text('Finished'), findsOneWidget);

      await tapOn(tester, find.text('Use default settings'));
      saved = (await h.store.loadPreferences('network'))!;
      expect(saved.containsKey('sweepRate'), isFalse);
      expect(saved.containsKey('sweepConcurrency'), isFalse);
      expect(tester.widget<TextField>(rate).controller!.text, '50');
    });

    testWidgets('moving into a field before they load keeps them', (
      tester,
    ) async {
      final h = await NetworkHarness.create(
        signedOffAt: DateTime.utc(2026, 12, 1),
      );
      await h.scan.saveSweepSettings(
        const SweepSettings(rate: 20, concurrency: 8),
      );
      final gate = Completer<void>();
      h.scanState.settingsGate = gate.future;
      await h.pump(tester, size: _tall);
      final rate = find.widgetWithText(TextField, 'Requests per second');
      await reveal(tester, rate);
      // Focus and the cursor move; the text does not change.
      await tester.tap(rate);
      await tester.pump();
      tester.widget<TextField>(rate).controller!.selection =
          const TextSelection.collapsed(offset: 1);
      await tester.pump();
      expect((await h.store.loadPreferences('network'))!['sweepRate'], 20);

      gate.complete();
      await settle(tester);
      expect(tester.widget<TextField>(rate).controller!.text, '20');
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Pings at once'))
            .controller!
            .text,
        '8',
      );
      final saved = (await h.store.loadPreferences('network'))!;
      expect(saved['sweepRate'], 20);
      expect(saved['sweepConcurrency'], 8);
    });

    testWidgets('saved values out of range give the defaults', (tester) async {
      final h = await NetworkHarness.create();
      await h.store.savePreferences('network', {
        'sweepRate': 900,
        'sweepConcurrency': 4,
      });
      await h.pump(tester, size: _tall);
      final rate = find.widgetWithText(TextField, 'Requests per second');
      await reveal(tester, rate);
      expect(tester.widget<TextField>(rate).controller!.text, '50');
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Pings at once'))
            .controller!
            .text,
        '4',
      );
      expect(find.text('Enter a whole number from 1 to 200.'), findsNothing);
    });
  });

  group('ignored differences', () {
    Future<NetworkHarness> withBaseline(WidgetTester tester) async {
      final h = await NetworkHarness.create(
        config: testCampus(sources: [gveConfig()])
            .copyWith(subnets: const [smallSubnet]),
        signedOffAt: DateTime.utc(2026, 12, 1),
        net: FakeNetwork(
          up: {'10.9.0.1', '10.9.0.2'},
          macs: {
            '10.9.0.1': '00:11:22:33:44:01',
            '10.9.0.2': '00:11:22:33:44:02',
          },
          names: {'10.9.0.1': 'proj-1', '10.9.0.2': 'proj-2'},
        ),
      );
      await h.pump(tester, size: _tall);
      await h.sweep(tester);
      await tapOn(tester, find.text('Create baseline from the last sweep'));
      return h;
    }

    final missingRow = find.textContaining('proj-2), last seen');

    testWidgets('stay ignored after later sweeps and a restart, until '
        'shown again', (tester) async {
      final h = await withBaseline(tester);
      h.net.up.remove('10.9.0.2');
      await h.sweep(tester);
      tester.takeAnnouncements();
      await tapOn(tester, buttonNamed('Ignore 10.9.0.2'));
      expect(missingRow, findsNothing);
      expect(
        spoken(tester),
        contains(
          'Ignored 10.9.0.2. It stays hidden after later sweeps until you stop '
          'ignoring it.',
        ),
      );

      // Another sweep: still ignored.
      await h.sweep(tester);
      await reveal(tester, find.text('Show ignored'));
      expect(
        find.textContaining('1 difference ignored for this baseline.'),
        findsOneWidget,
      );
      expect(missingRow, findsNothing);

      // A restart: still ignored.
      final again = h.reopen();
      await again.pump(tester, size: _tall);
      await again.sweep(tester);
      await reveal(tester, find.text('Show ignored'));
      expect(missingRow, findsNothing);

      // Shown, marked, and brought back with Stop ignoring.
      await tapOn(tester, find.text('Show ignored'));
      expect(find.textContaining('(ignored)'), findsOneWidget);
      tester.takeAnnouncements();
      await tapOn(tester, buttonNamed('Stop ignoring 10.9.0.2'));
      expect(spoken(tester), contains('Stopped ignoring 10.9.0.2.'));
      expect(find.textContaining('(ignored)'), findsNothing);
      expect(find.text('Show ignored'), findsNothing);
      expect(missingRow, findsOneWidget);
      expect(
        (await h.store.loadPreferences('network'))!
            .containsKey('ignoredComparisonRows'),
        isFalse,
      );
    });

    testWidgets('Stop ignoring all brings every ignored row back', (
      tester,
    ) async {
      final h = await withBaseline(tester);
      h.net.up
        ..remove('10.9.0.2')
        ..add('10.9.0.3');
      await h.sweep(tester);
      await tapOn(tester, buttonNamed('Ignore 10.9.0.2'));
      await tapOn(tester, buttonNamed('Ignore 10.9.0.3'));
      expect(
        find.textContaining('2 differences ignored for this baseline.'),
        findsOneWidget,
      );
      tester.takeAnnouncements();
      await tapOn(tester, find.text('Stop ignoring all'));
      expect(spoken(tester), contains('Stopped ignoring 2 differences.'));
      expect(missingRow, findsOneWidget);
      expect(buttonNamed('Ignore 10.9.0.3'), findsOneWidget);
    });

    testWidgets('a changed MAC address is ignored only for the value seen', (
      tester,
    ) async {
      final h = await withBaseline(tester);
      h.net.macs['10.9.0.1'] = '00:11:22:33:44:99';
      await h.sweep(tester);
      await tapOn(tester, buttonNamed('Ignore 10.9.0.1'));
      expect(
        find.textContaining('00:11:22:33:44:99 in the sweep'),
        findsNothing,
      );

      // It changes again: the row shows.
      h.net.macs['10.9.0.1'] = '00:11:22:33:44:98';
      await h.sweep(tester);
      await reveal(
        tester,
        find.textContaining('00:11:22:33:44:98 in the sweep'),
      );
      expect(buttonNamed('Ignore 10.9.0.1'), findsOneWidget);
      expect(find.text('Show ignored'), findsNothing);
    });

    testWidgets('deleting the baseline forgets its ignored rows', (
      tester,
    ) async {
      final h = await withBaseline(tester);
      h.net.up.remove('10.9.0.2');
      await h.sweep(tester);
      await tapOn(tester, buttonNamed('Ignore 10.9.0.2'));
      await tapOn(tester, find.text('Delete this baseline'));
      await tester.tap(find.text('Delete baseline'));
      await settle(tester);
      expect(h.config.current.baselines, isEmpty);
      expect(
        (await h.store.loadPreferences('network'))!
            .containsKey('ignoredComparisonRows'),
        isFalse,
      );
    });
  });

  group('vendor list download message', () {
    test('says when files had not changed', () {
      expect(downloadDoneText(3, 0), 'Vendor list downloaded: 3 entries.');
      expect(
        downloadDoneText(3, 2),
        'Vendor list downloaded: 3 entries. 2 of 4 files had not changed, so '
        'they were not downloaded again.',
      );
      expect(
        downloadDoneText(1, 4),
        'The vendor list is already up to date: 1 entry.',
      );
    });
  });
}

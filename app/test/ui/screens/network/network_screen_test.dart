// The Network page with real state classes over a pretend network:
// sign-off gating, subnet validation, sweeps with cancel and announcements,
// baseline comparison actions, retiring, the vendor list and ping
// monitoring.

import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/services/scan_service.dart';
import 'package:av_disaster_response/state/scan_state.dart';
import 'package:av_disaster_response/ui/screens/network/network_screen.dart';
import 'package:av_disaster_response/ui/screens/network/ping_monitoring_section.dart';
import 'package:av_disaster_response/ui/screens/network/scan_warning_section.dart';
import 'package:av_disaster_response/ui/screens/network/vendor_list_section.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/widgets/sortable_table.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/ui_helpers.dart';
import '../../../services/fakes.dart';
import 'network_harness.dart';

/// Whether the button whose label is [label] can be pressed.
bool enabled(WidgetTester tester, String label) {
  final button = tester.widget<ButtonStyleButton>(
    find.ancestor(
      of: find.text(label),
      matching: find.bySubtype<ButtonStyleButton>(),
    ),
  );
  return button.onPressed != null;
}

Future<void> acknowledge(WidgetTester tester) async {
  await tapOn(tester, find.text(ScanWarningSection.checkboxLabel));
}

void main() {
  const tall = Size(1280, 2400);

  testWidgets('one level 1 heading and a level 2 heading per section', (
    tester,
  ) async {
    final h = await NetworkHarness.create();
    await h.pump(tester, size: tall);
    expect(find.widgetWithText(Heading, 'Network'), findsOneWidget);
    for (final title in [
      'Before you scan',
      'Subnets',
      'Sweep',
      'Baseline',
      'MAC vendor list',
      'Ping monitoring',
    ]) {
      final finder = find.widgetWithText(Heading, title);
      await reveal(tester, finder);
      expect(tester.widget<Heading>(finder).level, 2, reason: title);
    }
    final level1 = tester
        .widgetList<Heading>(find.byType(Heading))
        .where((x) => x.level == 1);
    expect(level1.map((x) => x.text), ['Network']);
  });

  group('sign-off', () {
    testWidgets('sweeps stay disabled until sign-off is confirmed and saved', (
      tester,
    ) async {
      final h = await NetworkHarness.create();
      await h.pump(tester, size: tall);
      expect(find.text(ScanWarningSection.warning), findsOneWidget);
      expect(find.text('Sign-off needed'), findsOneWidget);
      await reveal(tester, find.text('Start sweep'));
      expect(enabled(tester, 'Start sweep'), isFalse);
      expect(
        find.textContaining('Confirm network-team sign-off'),
        findsOneWidget,
      );

      await acknowledge(tester);
      expect(await h.signOff(), isNotNull);
      expect(find.text('Sign-off confirmed'), findsOneWidget);
      await reveal(tester, find.text('Start sweep'));
      expect(enabled(tester, 'Start sweep'), isTrue);
    });

    testWidgets('a saved sign-off is remembered', (tester) async {
      final h = await NetworkHarness.create(
        signedOffAt: DateTime.utc(2026, 12, 1, 9),
      );
      await h.pump(tester, size: tall);
      expect(find.text('Sign-off confirmed'), findsOneWidget);
      expect(find.textContaining('Confirmed on 1 Dec 2026'), findsOneWidget);
      await reveal(tester, find.text('Start sweep'));
      expect(enabled(tester, 'Start sweep'), isTrue);

      // Clearing it disables sweeps again.
      await acknowledge(tester);
      expect(await h.signOff(), isNull);
      await reveal(tester, find.text('Start sweep'));
      expect(enabled(tester, 'Start sweep'), isFalse);
    });

    test('the store keeps the sign-off between runs', () async {
      final (store, config) = await configured(testCampus());
      ScanService make() => ScanService(
        store: store,
        config: config,
        ouiDirectory: Directory('adr_network_screen_test_unused'),
      );
      expect(await make().loadScanSignOff(), isNull);
      final at = DateTime.utc(2026, 12, 23, 14, 5);
      await make().saveScanSignOff(at);
      expect(await make().loadScanSignOff(), at);
      // Saved where earlier versions of the page kept it.
      expect(await store.loadPreferences('network'), {
        'scanSignOffConfirmedAt': '2026-12-23T14:05:00.000Z',
      });
      await make().saveScanSignOff(null);
      expect(await make().loadScanSignOff(), isNull);
    });
  });

  group('subnets', () {
    Future<void> openAdd(WidgetTester tester) async {
      await tapOn(tester, find.text('Add subnet'));
      expect(find.byType(AlertDialog), findsOneWidget);
    }

    Future<void> enter(WidgetTester tester, String cidr, String name) async {
      await tester.enterText(
        find.widgetWithText(TextField, 'Subnet (CIDR)'),
        cidr,
      );
      await tester.enterText(find.widgetWithText(TextField, 'Name'), name);
      await tester.pump();
    }

    Future<void> submit(WidgetTester tester) async {
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.widgetWithText(FilledButton, 'Add subnet'),
        ),
      );
      await settle(tester);
    }

    testWidgets('the dialog focuses the subnet field and closes with Escape', (
      tester,
    ) async {
      final h = await NetworkHarness.create();
      await h.pump(tester, size: tall);
      await openAdd(tester);
      final field = tester.widget<TextField>(
        find.widgetWithText(TextField, 'Subnet (CIDR)'),
      );
      expect(field.focusNode!.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(h.config.current.subnets, [smallSubnet]);
    });

    testWidgets('invalid subnets show an error next to the field', (
      tester,
    ) async {
      final h = await NetworkHarness.create();
      await h.pump(tester, size: tall);
      await openAdd(tester);

      await submit(tester);
      expect(find.text('Enter a subnet, such as 10.20.30.0/24.'), findsOne);
      expect(find.text('Enter a name, such as Science Hall AV.'), findsOne);

      for (final (input, message) in [
        ('10.20.300.0/24', 'Not a valid IPv4 subnet'),
        ('10.20.30.0', 'Include the prefix length'),
        ('10.20.30.0/33', 'Not a valid IPv4 subnet'),
        ('10.0.0.0/8', 'larger than /16 are never swept'),
        ('10.9.0.0/29', 'already in the list'),
      ]) {
        await enter(tester, input, 'Test');
        await submit(tester);
        expect(find.textContaining(message), findsOneWidget, reason: input);
      }
      expect(h.config.current.subnets, [smallSubnet]);
    });

    testWidgets('adds a subnet with its size and building', (tester) async {
      final h = await NetworkHarness.create();
      await h.pump(tester, size: tall);
      await openAdd(tester);
      await enter(tester, '10.20.30.7/24', 'Library AV');
      expect(find.textContaining('Network 10.20.30.0/24, 254 hosts'), findsOne);
      await tester.tap(find.text('No building'));
      await settle(tester);
      await tester.tap(find.text('Library (LIB)').last);
      await settle(tester);
      await submit(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(
        h.config.current.subnets.last,
        const SubnetSpec(
          cidr: '10.20.30.0/24',
          label: 'Library AV',
          buildingId: 'lib',
        ),
      );
      expect(find.text('10.20.30.0/24, 254 hosts, Library'), findsOneWidget);
    });

    testWidgets('subnets larger than /20 need the confirmation box', (
      tester,
    ) async {
      final h = await NetworkHarness.create();
      await h.pump(tester, size: tall);
      await openAdd(tester);
      await enter(tester, '10.40.0.0/19', 'Campus core');
      expect(
        find.textContaining('Sweep this large subnet (8,190 hosts)'),
        findsOne,
      );
      await submit(tester);
      expect(find.text('Tick the box to confirm this large subnet.'), findsOne);
      expect(h.config.current.subnets, hasLength(1));

      await tester.tap(find.textContaining('Sweep this large subnet'));
      await tester.pump();
      await submit(tester);
      expect(h.config.current.subnets.last.cidr, '10.40.0.0/19');
      expect(find.text('Larger than /20'), findsOneWidget);
    });

    testWidgets('edits and removes a subnet after confirmation', (
      tester,
    ) async {
      final h = await NetworkHarness.create();
      await h.pump(tester, size: tall);
      await tapOn(tester, buttonNamed('Edit Science AV'));
      await tester.enterText(
        find.widgetWithText(TextField, 'Name'),
        'Science Hall AV',
      );
      await tester.tap(find.text('Save subnet'));
      await settle(tester);
      expect(h.config.current.subnets.single.label, 'Science Hall AV');

      await tapOn(tester, buttonNamed('Remove Science Hall AV'));
      expect(find.text('Remove Science Hall AV?'), findsOneWidget);
      await tester.tap(find.text('Remove subnet'));
      await settle(tester);
      expect(h.config.current.subnets, isEmpty);
      expect(find.textContaining('No subnets yet'), findsOneWidget);
    });
  });

  group('sweep', () {
    testWidgets('runs, shows the hosts found and announces the result', (
      tester,
    ) async {
      final h = await NetworkHarness.create(
        signedOffAt: DateTime.utc(2026, 12, 1),
        net: FakeNetwork(
          up: {'10.9.0.1', '10.9.0.2'},
          macs: {'10.9.0.1': '00:11:22:33:44:55'},
          names: {'10.9.0.1': 'sci-101-proj.example.edu'},
        ),
      );
      await h.pump(tester, size: tall);
      expect(find.textContaining('Sweeps 1 subnet, 6 addresses'), findsOne);
      await tapOn(tester, find.text('Start sweep'));
      await h.waitForSweep(tester);
      await tester.pump(const Duration(seconds: 11));

      expect(find.text('Finished'), findsOneWidget);
      expect(
        find.text('Sweep finished: 2 hosts found in 6 addresses.'),
        findsOneWidget,
      );
      await reveal(tester, find.text('sci-101-proj.example.edu'));
      expect(find.text('00:11:22:33:44:55'), findsOneWidget);
      expect(find.text('10.9.0.2'), findsWidgets);
      expect(find.text('3.2 ms'), findsNWidgets(2));
      expect(
        h.announcements,
        contains('Sweep finished: 2 hosts found in 6 addresses.'),
      );
    });

    testWidgets('settings are checked before a sweep starts', (tester) async {
      final h = await NetworkHarness.create(
        signedOffAt: DateTime.utc(2026, 12, 1),
      );
      await h.pump(tester, size: tall);
      final rate = find.widgetWithText(TextField, 'Requests per second');
      await reveal(tester, rate);
      await tester.enterText(rate, '500');
      await tester.pump();
      expect(find.text('Enter a whole number from 1 to 200.'), findsOneWidget);
      await tapOn(tester, find.text('Start sweep'));
      expect(h.scanState.running, isFalse);

      await tapOn(tester, find.text('Use default settings'));
      expect(find.text('Enter a whole number from 1 to 200.'), findsNothing);
      expect(tester.widget<TextField>(rate).controller!.text, '50');
    });

    testWidgets('cancel stops the sweep and keeps partial results', (
      tester,
    ) async {
      final h = await NetworkHarness.create(
        config: testCampus().copyWith(
          subnets: const [SubnetSpec(cidr: '10.9.1.0/24', label: 'Big room')],
        ),
        signedOffAt: DateTime.utc(2026, 12, 1),
        net: FakeNetwork(
          up: {'10.9.1.1', '10.9.1.2', '10.9.1.200'},
          // One ping at a time, half a second each: about 50 addresses in
          // the 25 seconds below, so 10.9.1.200 is never reached.
          delay: const Duration(milliseconds: 500),
        ),
      );
      await h.pump(tester, size: tall);
      final pings = find.widgetWithText(TextField, 'Pings at once');
      await reveal(tester, pings);
      await tester.enterText(pings, '1');
      await tapOn(tester, find.text('Start sweep'));
      expect(h.scanState.running, isTrue);
      expect(find.text('Sweeping'), findsOneWidget);

      // Progress is announced at most every 10 seconds.
      await tester.pump(const Duration(seconds: 25));
      final progress = h.announcements
          .where((a) => a.contains('addresses probed'))
          .toList();
      expect(progress, hasLength(2));
      expect(find.textContaining('of 254 addresses probed'), findsOneWidget);

      await tapOn(tester, find.text('Cancel sweep'));
      await h.waitForSweep(tester);
      expect(find.text('Cancelled'), findsOneWidget);
      expect(find.textContaining('Sweep cancelled after'), findsOneWidget);
      expect(h.scanState.status.outcome!.cancelled, isTrue);
      expect(h.scanState.lastResults.map((r) => r.ip), [
        '10.9.1.1',
        '10.9.1.2',
      ]);
      expect(h.net.pinged.length, lessThan(254));
      await tester.pump(const Duration(seconds: 11));
      expect(h.announcements.last, contains('Sweep cancelled'));
    });

    testWidgets('a sweep larger than a /20 asks first', (tester) async {
      final h = await NetworkHarness.create(
        config: testCampus().copyWith(
          subnets: const [SubnetSpec(cidr: '10.40.0.0/19', label: 'Core')],
        ),
        signedOffAt: DateTime.utc(2026, 12, 1),
      );
      await h.pump(tester, size: tall);
      await tapOn(tester, find.text('Start sweep'));
      expect(find.text('Sweep 8,190 addresses?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(h.scanState.running, isFalse);
      expect(h.net.pinged, isEmpty);
    });

    testWidgets('a refused sweep says why next to Start', (tester) async {
      final h = await NetworkHarness.create(
        signedOffAt: DateTime.utc(2026, 12, 1),
        sweepRefusal: 'Demo mode does not sweep networks.',
      );
      await h.pump(tester, size: tall);
      await tapOn(tester, find.text('Start sweep'));
      expect(find.text('Demo mode does not sweep networks.'), findsOneWidget);
    });
  });

  group('baseline', () {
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
      await h.pump(tester, size: tall);
      await h.sweep(tester);
      await tapOn(tester, find.text('Create baseline from the last sweep'));
      expect(h.config.current.baselines, hasLength(1));
      return h;
    }

    testWidgets('created from a sweep, then compared with the next one', (
      tester,
    ) async {
      final h = await withBaseline(tester);
      expect(find.text('Matches the baseline'), findsOneWidget);
      final id = h.config.current.baselines.single.id;

      // .2 goes quiet, .3 appears, .1 has a new MAC address.
      h.net.up
        ..remove('10.9.0.2')
        ..add('10.9.0.3');
      h.net.macs['10.9.0.1'] = '00:11:22:33:44:99';
      h.net.names['10.9.0.3'] = 'cam-3';
      await h.sweep(tester);
      await reveal(tester, find.text('Differences found'));
      expect(find.text('New hosts (1)'), findsOneWidget);
      expect(find.text('Missing hosts (1)'), findsOneWidget);
      expect(find.text('MAC address changed (1)'), findsOneWidget);

      await tapOn(tester, buttonNamed('Add to baseline 10.9.0.3'));
      expect(
        h.config.current.baselines.single.entryFor('10.9.0.3')?.hostname,
        'cam-3',
      );
      expect(find.text('New hosts (1)'), findsNothing);

      await tapOn(tester, buttonNamed('Accept change 10.9.0.1'));
      expect(
        h.config.current.baselines.single.entryFor('10.9.0.1')!.mac,
        '00:11:22:33:44:99',
      );

      await tapOn(tester, buttonNamed('Ignore 10.9.0.2'));
      expect(
        find.textContaining('1 difference ignored for this baseline.'),
        findsOneWidget,
      );
      expect(find.textContaining('proj-2), last seen'), findsNothing);
      expect(
        find.text('All ignored. Select Show ignored to see them.'),
        findsOneWidget,
      );
      expect(
        (await h.store.loadPreferences('network'))!['ignoredComparisonRows'],
        {
          id: ['missing:10.9.0.2'],
        },
      );
      await tapOn(tester, find.text('Show ignored'));
      expect(find.textContaining('(ignored)'), findsOneWidget);
      expect(buttonNamed('Stop ignoring 10.9.0.2'), findsOneWidget);
      expect(
        h.config.current.baselines.single.entryFor('10.9.0.2')!.retired,
        isFalse,
      );

      await tapOn(tester, buttonNamed('Retire 10.9.0.2').first);
      expect(find.text('Retire 10.9.0.2?'), findsOneWidget);
      await tester.tap(find.text('Retire host'));
      await settle(tester);
      expect(
        h.config.current.baselines.single.entryFor('10.9.0.2')!.retired,
        isTrue,
      );
      expect(h.config.current.baselines.single.id, id);
    });

    testWidgets('hosts can be retired and tracked again, with confirmation', (
      tester,
    ) async {
      final h = await withBaseline(tester);
      await tapOn(tester, buttonNamed('Retire 10.9.0.1'));
      await tester.tap(find.text('Cancel'));
      await settle(tester);
      expect(
        h.config.current.baselines.single.entryFor('10.9.0.1')!.retired,
        isFalse,
      );

      await tapOn(tester, buttonNamed('Retire 10.9.0.1'));
      await tester.tap(find.text('Retire host'));
      await settle(tester);
      expect(
        h.config.current.baselines.single.entryFor('10.9.0.1')!.retired,
        isTrue,
      );
      expect(find.text('Retired'), findsOneWidget);

      await tapOn(tester, buttonNamed('Track again 10.9.0.1'));
      await tester.tap(find.text('Track again').last);
      await settle(tester);
      expect(
        h.config.current.baselines.single.entryFor('10.9.0.1')!.retired,
        isFalse,
      );
    });

    testWidgets('shows which source covers a host and filters the list', (
      tester,
    ) async {
      final h = await withBaseline(tester);
      final b = h.config.current.baselines.single;
      await h.scan.saveBaseline(
        b.copyWith(
          entries: [
            for (final e in b.entries)
              e.ip == '10.9.0.1' ? e.copyWith(coveredBySourceIds: {'gve'}) : e,
          ],
        ),
      );
      await settle(tester);
      await reveal(tester, find.text('Covered by GVE (test)'));
      expect(find.text('Not covered'), findsOneWidget);

      await tester.tap(find.text('All hosts'));
      await settle(tester);
      await tester.tap(find.text('Not covered').last);
      await settle(tester);
      expect(find.text('Covered by GVE (test)'), findsNothing);

      await tester.enterText(
        find.widgetWithText(TextField, 'Filter baseline hosts'),
        'nothing-matches',
      );
      await tester.pump();
      expect(find.text('0 of 2 hosts shown.'), findsOneWidget);
    });
  });

  group('vendor list', () {
    testWidgets('shows the status, the IEEE note and download errors', (
      tester,
    ) async {
      final h = await NetworkHarness.create();
      await h.pump(tester, size: tall);
      await reveal(tester, find.text('Download vendor list from IEEE'));
      expect(find.text('Not downloaded'), findsOneWidget);
      expect(find.text(VendorListSection.downloadNote), findsOneWidget);
      expect(find.textContaining('standards-oui.ieee.org'), findsOneWidget);

      await tester.tap(find.text('Download vendor list from IEEE'));
      await settle(tester);
      expect(
        find.text('The MAC vendor list could not be downloaded.'),
        findsOneWidget,
      );
    });

    testWidgets('loads a vendor list from a file', (tester) async {
      final dir = Directory.systemTemp.createTempSync('adr_network_oui');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}mam.csv')
        ..writeAsStringSync(
          'Registry,Assignment,Organization Name,Organization Address\n'
          'MA-M,0055DA1,Example Displays,1 Main St\n'
          'MA-M,0055DA2,Example Audio,2 Main St\n'
          'MA-M,0055DA3,Example Control,3 Main St\n',
        );
      final h = await NetworkHarness.create(
        ouiDirectory: Directory('${dir.path}${Platform.pathSeparator}oui'),
      );
      await h.pump(tester, size: tall, pickFile: () async => file.path);
      await tapOn(tester, find.text('Load from file'));
      await waitForIo(tester, find.text('Loaded 3 vendor entries as mam.csv.'));
      expect(h.scanState.oui.length, 3);
      expect(h.scanState.ouiError, isNull);
    });

    testWidgets('a bad file says why', (tester) async {
      final dir = Directory.systemTemp.createTempSync('adr_network_oui');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}notes.csv')
        ..writeAsStringSync('Registry,Assignment,Organization Name\n');
      final h = await NetworkHarness.create(
        ouiDirectory: Directory('${dir.path}${Platform.pathSeparator}oui'),
      );
      await h.pump(tester, size: tall, pickFile: () async => file.path);
      await tapOn(tester, find.text('Load from file'));
      await waitForIo(tester, find.text('The file has no vendor entries.'));
      expect(h.scanState.ouiError, 'The file has no vendor entries.');
    });

    for (final (origin, text) in [
      (OuiOrigin.downloaded, 'Downloaded on 2 Dec 2026'),
      (OuiOrigin.file, 'Loaded from a file on 2 Dec 2026'),
      (OuiOrigin.unknown, 'Saved on 2 Dec 2026'),
    ]) {
      testWidgets('says how the saved list got here: ${origin.name}', (
        tester,
      ) async {
        final dir = Directory.systemTemp.createTempSync('adr_network_oui');
        addTearDown(() => dir.deleteSync(recursive: true));
        File('${dir.path}${Platform.pathSeparator}oui.csv').writeAsStringSync(
          'Registry,Assignment,Organization Name\n'
          'MA-L,00005A,Example Displays\n',
        );
        final h = await NetworkHarness.create(
          ouiDirectory: dir,
          ouiSaved: OuiSaved(
            at: DateTime.utc(2026, 12, 2, 10, 30),
            origin: origin,
          ),
        );
        await tester.runAsync(h.scanState.loadOui);
        expect(h.scanState.oui.length, 1);
        await h.pump(tester, size: tall);
        final status = find.textContaining(text);
        await reveal(tester, status);
        expect(status, findsOneWidget);
        expect(find.textContaining('1 entry.'), findsOneWidget);
      });
    }

    testWidgets('a start-up read error shows without matching words', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('adr_network_oui');
      addTearDown(() => dir.deleteSync(recursive: true));
      File('${dir.path}${Platform.pathSeparator}oui.csv')
          .writeAsStringSync('not,a,vendor list\n');
      final h = await NetworkHarness.create(ouiDirectory: dir);
      await tester.runAsync(h.scanState.loadOui);
      expect(h.scanState.ouiError, ScanState.unreadableOui);
      expect(h.scanState.lastError, isNull);
      await h.pump(tester, size: tall);
      await reveal(tester, find.text(ScanState.unreadableOui));
      expect(find.text(ScanState.unreadableOui), findsOneWidget);
    });
  });

  group('ping monitoring', () {
    testWidgets('turns the ping source on and off for the baseline', (
      tester,
    ) async {
      final h = await NetworkHarness.create(
        signedOffAt: DateTime.utc(2026, 12, 1),
        net: FakeNetwork(up: {'10.9.0.1', '10.9.0.2', '10.9.0.3'}),
      );
      await h.pump(tester, size: tall);
      await reveal(tester, find.textContaining('Save a baseline first'));
      await h.sweep(tester);
      await tapOn(tester, find.text('Create baseline from the last sweep'));
      final b = h.config.current.baselines.single;
      await h.scan.retire(b.id, ['10.9.0.3']);
      await settle(tester);

      final toggle = find.text('Monitor these hosts by ping');
      await reveal(tester, toggle);
      expect(find.text('Monitoring off'), findsOneWidget);
      expect(
        find.textContaining('2 of 3 hosts in ${b.id} are monitored'),
        findsOneWidget,
      );
      await tester.tap(toggle);
      await settle(tester);
      final ping = h.config.current.sources.single;
      expect(ping.kind, SourceKind.ping);
      expect(ping.enabled, isTrue);
      expect(ping.options['baselineId'], b.id);
      expect(find.text('Monitoring on'), findsOneWidget);

      await tester.tap(toggle);
      await settle(tester);
      expect(h.config.current.sources.single.enabled, isFalse);

      await tapOn(tester, find.text('Show the 2 monitored hosts'));
      // The monitored hosts table is the last table on the page.
      final monitoredTable = find.byType(SortableTable<BaselineEntry>).last;
      Finder inTable(String text) =>
          find.descendant(of: monitoredTable, matching: find.text(text));
      expect(inTable('10.9.0.1'), findsOneWidget);
      expect(inTable('10.9.0.2'), findsOneWidget);
      expect(inTable('10.9.0.3'), findsNothing);
    });

    test('withPingMonitoring reuses the existing ping source', () {
      final b = NetworkBaseline(id: 'b2', createdAt: DateTime.utc(2026));
      final config = testCampus(
        sources: [
          SourceConfig(
            id: 'ping',
            kind: SourceKind.ping,
            label: 'Ping',
            enabled: false,
            options: const {'baselineId': 'b1', 'concurrency': 8},
          ),
        ],
      ).copyWith(baselines: [b]);
      final on = withPingMonitoring(config, b, on: true);
      expect(on.sources, hasLength(1));
      expect(on.sources.single.enabled, isTrue);
      expect(on.sources.single.options, {'baselineId': 'b2', 'concurrency': 8});
      expect(pingSourceFor(on, b)?.id, 'ping');
    });
  });

  testWidgets('without the app services it says the tools are unavailable', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: NetworkScreen())),
    );
    expect(find.text('Network tools are not available'), findsOneWidget);
  });
}

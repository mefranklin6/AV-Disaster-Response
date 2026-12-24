// Problems found in review of the Network page: the shown baseline must not
// switch when a save reorders the list, ping monitoring of one baseline
// must not move another baseline's ping source, deleting a baseline turns
// its ping monitoring off, large comparisons are drawn in pages, host
// totals count overlapping subnets once, "Download" fetches every IEEE
// registry file, the vendor list buttons give focus back when their action
// ends, and the busy state survives the page being rebuilt.

import 'dart:async';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/network/network_format.dart';
import 'package:av_disaster_response/ui/screens/network/ping_monitoring_section.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/ui_helpers.dart';
import '../../../services/fakes.dart';
import 'network_harness.dart';

const Size _tall = Size(1280, 2400);

NetworkBaseline _baseline(
  String id,
  List<String> ips, {
  List<SubnetSpec> subnets = const [smallSubnet],
}) {
  final at = DateTime.utc(2026, 12, 1);
  return NetworkBaseline(
    id: id,
    label: 'Baseline $id',
    createdAt: at,
    subnets: subnets,
    entries: [
      for (final ip in ips) BaselineEntry(ip: ip, firstSeen: at, lastSeen: at),
    ],
  );
}

SourceConfig _ping(String id, String baselineId, {bool enabled = true}) =>
    SourceConfig(
      id: id,
      kind: SourceKind.ping,
      label: 'Ping $id',
      enabled: enabled,
      options: {'baselineId': baselineId},
    );

void main() {
  group('withPingMonitoring', () {
    test('turning one baseline on leaves another baseline\'s source', () {
      final a = _baseline('a', ['10.9.0.1']);
      final b = _baseline('b', ['10.9.0.2']);
      final config = testCampus(sources: [_ping('ping', 'a')])
          .copyWith(baselines: [a, b]);

      final on = withPingMonitoring(config, b, on: true);
      expect(on.sources, hasLength(2));
      expect(pingSourceFor(on, a)?.id, 'ping');
      expect(pingSourceFor(on, a)?.enabled, isTrue);
      final forB = pingSourceFor(on, b)!;
      expect(forB.id, 'ping-2');
      expect(forB.enabled, isTrue);
      expect(forB.options['baselineId'], 'b');
    });

    test('turning off disables every source that watches the baseline', () {
      final a = _baseline('a', ['10.9.0.1']);
      final config = testCampus(
        sources: [_ping('ping', 'a'), _ping('ping-2', 'a')],
      ).copyWith(baselines: [a]);
      final off = withPingMonitoring(config, a, on: false);
      expect(off.sources.every((s) => !s.enabled), isTrue);
      expect(pingSourceFor(off, a)?.enabled, isFalse);
    });

    test('prefers the enabled source when several watch a baseline', () {
      final a = _baseline('a', ['10.9.0.1']);
      final config = testCampus(
        sources: [_ping('ping', 'a', enabled: false), _ping('ping-2', 'a')],
      ).copyWith(baselines: [a]);
      expect(pingSourceFor(config, a)?.id, 'ping-2');
    });
  });

  group('distinctHostCount', () {
    test('counts overlapping subnets once and skips invalid ones', () {
      SubnetSpec s(String cidr) => SubnetSpec(cidr: cidr, label: cidr);
      expect(distinctHostCount([s('10.0.0.0/24')]), 254);
      expect(distinctHostCount([s('10.0.0.0/24'), s('10.0.0.0/24')]), 254);
      // The /25s' network and broadcast addresses are hosts of the /24.
      expect(
        distinctHostCount([
          s('10.0.0.0/24'),
          s('10.0.0.0/25'),
          s('10.0.0.128/25'),
        ]),
        254,
      );
      expect(distinctHostCount([s('10.0.0.0/25'), s('10.0.0.128/25')]), 252);
      expect(distinctHostCount([s('10.0.0.0/31'), s('10.0.0.5/32')]), 3);
      expect(distinctHostCount([s('10.0.0.0/16')]), 65534);
      expect(distinctHostCount([s('10.0.0.0/8'), s('nonsense')]), 0);
      expect(distinctHostCount(const []), 0);
    });
  });

  testWidgets('the shown baseline stays shown after a change to it', (
    tester,
  ) async {
    final h = await NetworkHarness.create(
      signedOffAt: DateTime.utc(2026, 12, 1),
    );
    await h.scan.saveBaseline(_baseline('a', ['10.9.0.1', '10.9.0.2']));
    await h.scan.saveBaseline(_baseline('b', ['10.9.0.5']));
    await h.pump(tester, size: _tall);
    await reveal(tester, find.text('Hosts in this baseline'));
    expect(find.text('Baseline a'), findsWidgets);

    await tapOn(tester, buttonNamed('Retire 10.9.0.1'));
    await tester.tap(find.text('Retire host'));
    await settle(tester);
    // Saving replaces baseline a in place; the list order is kept.
    expect(h.config.current.baselines.map((b) => b.id), ['a', 'b']);
    expect(
      h.config.current.baselines.first.entryFor('10.9.0.1')!.retired,
      isTrue,
    );
    expect(find.text('Baseline a'), findsWidgets);
    expect(find.text('Baseline b'), findsNothing);
    expect(buttonNamed('Track again 10.9.0.1'), findsOneWidget);
  });

  testWidgets('deleting a baseline turns its ping monitoring off', (
    tester,
  ) async {
    final h = await NetworkHarness.create(
      config: testCampus(sources: [_ping('ping', 'a')])
          .copyWith(subnets: const [smallSubnet]),
    );
    await h.scan.saveBaseline(_baseline('a', ['10.9.0.1']));
    await h.pump(tester, size: _tall);
    expect(h.config.current.sources.single.enabled, isTrue);

    await tapOn(tester, find.text('Delete this baseline'));
    await tester.tap(find.text('Delete baseline'));
    await settle(tester);
    expect(h.config.current.baselines, isEmpty);
    expect(h.config.current.sources.single.enabled, isFalse);
  });

  testWidgets('a large comparison draws the first 100 rows of each group', (
    tester,
  ) async {
    const wide = SubnetSpec(cidr: '10.9.0.0/24', label: 'Wide');
    final h = await NetworkHarness.create(
      config: testCampus().copyWith(subnets: const [wide]),
      signedOffAt: DateTime.utc(2026, 12, 1),
      net: FakeNetwork(up: {'10.9.0.254'}),
    );
    await h.scan.saveBaseline(
      _baseline(
        'a',
        [for (var i = 1; i <= 150; i++) '10.9.0.$i'],
        subnets: const [wide],
      ),
    );
    await h.pump(tester, size: _tall);
    await h.sweep(tester, const [wide]);
    await reveal(tester, find.text('Missing hosts (150)'));
    expect(
      find.text('Showing the first 100 of 150. Act on these to see the rest.'),
      findsOneWidget,
    );
    expect(buttonNamed('Ignore 10.9.0.100'), findsOneWidget);
    expect(buttonNamed('Ignore 10.9.0.101'), findsNothing);
  });

  testWidgets('download fetches every IEEE registry file', (tester) async {
    final h = await NetworkHarness.create();
    await h.pump(tester, size: _tall);
    await tapOn(tester, find.text('Download vendor list from IEEE'));
    expect(h.downloads, hasLength(4));
    expect(
      find.text('The MAC vendor list could not be downloaded.'),
      findsOneWidget,
    );
  });

  group('vendor list focus and busy state', () {
    /// The focus node of the button whose label is [label].
    FocusNode buttonFocus(WidgetTester tester, String label) =>
        Focus.of(tester.element(find.text(label)));

    testWidgets('Download gives focus back to its button when it ends', (
      tester,
    ) async {
      final h = await NetworkHarness.create(
        downloadDelay: const Duration(milliseconds: 400),
      );
      await h.pump(tester, size: _tall);
      const label = 'Download vendor list from IEEE';
      await reveal(tester, find.text(label));
      final node = buttonFocus(tester, label);
      node.requestFocus();
      await tester.pump();
      expect(node.hasPrimaryFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      // While it runs, the disabled button cannot hold focus.
      expect(h.scanState.downloadingOui, isTrue);
      expect(node.hasPrimaryFocus, isFalse);

      for (var i = 0; i < 40 && h.scanState.downloadingOui; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      await settle(tester);
      expect(h.downloads, hasLength(4));
      expect(
        find.text('The MAC vendor list could not be downloaded.'),
        findsOneWidget,
      );
      expect(node.hasPrimaryFocus, isTrue);
    });

    testWidgets('Load from file gives focus back to its button when it ends', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('adr_network_focus');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}oui.csv')
        ..writeAsStringSync(
          'Registry,Assignment,Organization Name\n'
          'MA-L,00005A,Example Displays\n',
        );
      final h = await NetworkHarness.create(
        ouiDirectory: Directory('${dir.path}${Platform.pathSeparator}oui'),
      );
      await h.pump(tester, size: _tall, pickFile: () async => file.path);
      const label = 'Load from file';
      await reveal(tester, find.text(label));
      final node = buttonFocus(tester, label);
      node.requestFocus();
      await tester.pump();

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await waitForIo(tester, find.text('Loaded 1 vendor entry as oui.csv.'));
      await settle(tester);
      expect(node.hasPrimaryFocus, isTrue);
    });

    testWidgets('a running file load keeps both buttons off after a rebuild', (
      tester,
    ) async {
      final dir = Directory.systemTemp.createTempSync('adr_network_busy');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}${Platform.pathSeparator}oui.csv')
        ..writeAsStringSync(
          'Registry,Assignment,Organization Name\n'
          'MA-L,00005A,Example Displays\n',
        );
      final h = await NetworkHarness.create(
        ouiDirectory: Directory('${dir.path}${Platform.pathSeparator}oui'),
      );
      await h.pump(tester, size: _tall);
      // A load started elsewhere (such as before the page was left and
      // opened again) must still disable both buttons here.
      unawaited(h.scanState.importOuiFile(file.path));
      expect(h.scanState.importingOui, isTrue);
      await tester.pump();
      await reveal(tester, find.text('Download vendor list from IEEE'));
      FilledButton download() => tester.widget<FilledButton>(
        find.ancestor(
          of: find.text('Download vendor list from IEEE'),
          matching: find.byWidgetPredicate((w) => w is FilledButton),
        ),
      );
      expect(download().onPressed, isNull);
      expect(find.text('Loading the vendor list file.'), findsOneWidget);
      // The page did not start this load, so only the status line changes.
      await waitForIo(tester, find.text('1 entry loaded.'));
      expect(h.scanState.importingOui, isFalse);
      expect(download().onPressed, isNotNull);
      expect(h.downloads, isEmpty);
    });
  });
}

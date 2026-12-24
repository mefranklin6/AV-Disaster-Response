// The Network page filled with a sweep, a baseline with differences and
// ping monitoring, MAC addresses from NetDisco and ignored differences, at
// 800 and 1,280 px wide, at 100% and 200% text, in every theme: no overflow (an overflow fails the test), readable contrast,
// labelled and large enough tap targets, headings, and keyboard order
// (WCAG 1.3.1, 1.4.3, 1.4.4, 1.4.10, 2.1.1, 2.1.2, 2.4.3, 2.5.8, 4.1.2).

import 'package:av_disaster_response/ui/screens/network/ping_monitoring_section.dart';
import 'package:av_disaster_response/ui/screens/network/scan_warning_section.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../helpers/ui_helpers.dart';
import '../../../services/fakes.dart';
import 'network_harness.dart';

/// A harness with sign-off, a baseline from a first sweep, a second sweep
/// that differs from it (one new, one missing, one MAC changed), one host
/// covered by another source, one retired host and ping monitoring on. The
/// new host's MAC address comes from NetDisco.
Future<NetworkHarness> filledHarness(WidgetTester tester) async {
  final h = await NetworkHarness.create(
    remoteMacs: FakeNetdiscoMacs({'10.9.0.3': '00:11:22:33:44:03'}),
    config: testCampus(sources: [gveConfig()])
        .copyWith(subnets: const [smallSubnet]),
    signedOffAt: DateTime.utc(2026, 12, 1, 9),
    net: FakeNetwork(
      up: {'10.9.0.1', '10.9.0.2', '10.9.0.4'},
      macs: {'10.9.0.1': '00:11:22:33:44:01', '10.9.0.2': '00:11:22:33:44:02'},
      names: {'10.9.0.1': 'proj-1', '10.9.0.2': 'proj-2'},
    ),
  );
  await h.sweep(tester);
  final created = await h.scanState.createBaseline(
    id: 'baseline-1',
    label: 'Fall term',
  );
  await h.scan.saveBaseline(
    created.copyWith(
      entries: [
        for (final e in created.entries)
          e.ip == '10.9.0.1' ? e.copyWith(coveredBySourceIds: {'gve'}) : e,
      ],
    ),
  );
  await h.scanState.retire('baseline-1', ['10.9.0.4']);
  await h.configState.edit(
    (c) => withPingMonitoring(c, c.baselines.single, on: true),
  );
  h.net.up
    ..remove('10.9.0.2')
    ..add('10.9.0.3');
  h.net.macs['10.9.0.1'] = '00:11:22:33:44:99';
  h.net.names['10.9.0.3'] = 'cam-3';
  await h.sweep(tester);
  return h;
}

/// Whether flutter_test's tap-target check passes where the page is now.
Future<bool> _tapTargetsPass(WidgetTester tester) async =>
    (await androidTapTargetGuideline.evaluate(tester)).passed;

/// Scrolls the page to about [target], moving it by up to 64 px when the
/// tap-target check fails there: that check measures a button cut by the
/// edge of a scrolled area by its visible part, which is not what a user
/// can click once it is scrolled into view. 64 px is more than a button's
/// height, so a button cut at one position is whole at another, while a
/// control that is really too small fails at every position near it.
///
/// Moves only up, so a page stepped through a viewport at a time has no
/// gaps, or either way when [bothWays].
Future<void> _jumpNear(
  WidgetTester tester,
  double target, {
  bool bothWays = false,
}) async {
  final position = tester.state<ScrollableState>(pageScrollable).position;
  for (var shift = 0.0; shift <= 64; shift += 8) {
    for (final offset in [target - shift, if (bothWays) target + shift]) {
      position.jumpTo(offset.clamp(0, position.maxScrollExtent));
      await pumpWithFreshSemantics(tester);
      if (await _tapTargetsPass(tester)) return;
    }
  }
  position.jumpTo(target.clamp(0, position.maxScrollExtent));
  await tester.pump();
}

/// Checks the guidelines at every scroll position of the page, a viewport
/// at a time.
Future<void> expectWholePageAccessible(WidgetTester tester) async {
  final position = tester.state<ScrollableState>(pageScrollable).position;
  var offset = 0.0;
  while (true) {
    await _jumpNear(tester, offset);
    await expectAccessible(tester);
    if (offset >= position.maxScrollExtent) break;
    offset = (offset + position.viewportDimension * 0.8).clamp(
      0,
      position.maxScrollExtent,
    );
  }
  position.jumpTo(0);
  await tester.pump();
}

/// Whether [focus] and [target] are the same element or one contains the
/// other.
bool _related(Element focus, Element target) {
  if (identical(focus, target)) return true;
  var hit = false;
  target.visitAncestorElements((a) {
    if (identical(a, focus)) hit = true;
    return !hit;
  });
  if (hit) return true;
  focus.visitAncestorElements((a) {
    if (identical(a, target)) hit = true;
    return !hit;
  });
  return hit;
}

void main() {
  for (final theme in themeVariants) {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        final name =
            '${theme.name}, ${size.width.toInt()} x ${size.height.toInt()}, '
            'text ${(scale * 100).round()}%';

        testWidgets('filled page: $name', (tester) async {
          final semantics = tester.ensureSemantics();
          final h = await filledHarness(tester);
          await h.pump(tester, size: size, textScale: scale, theme: theme);
          expect(find.widgetWithText(Heading, 'Network'), findsOneWidget);
          // 10.9.0.1 is covered by GVE and 10.9.0.4 is retired.
          await reveal(tester, find.textContaining('1 from NetDisco'));
          await tapOn(tester, find.text('Show the 1 monitored host'));
          await settle(tester);
          await expectWholePageAccessible(tester);

          // An ignored difference, shown, with Stop ignoring.
          await tapOn(tester, buttonNamed('Ignore 10.9.0.2'));
          await tapOn(tester, find.text('Show ignored'));
          await reveal(tester, buttonNamed('Stop ignoring 10.9.0.2'));
          final position = tester
              .state<ScrollableState>(pageScrollable)
              .position;
          await _jumpNear(tester, position.pixels, bothWays: true);
          expect(buttonNamed('Stop ignoring 10.9.0.2').hitTestable(), findsOne);
          await expectAccessible(tester);
          semantics.dispose();
        });

        testWidgets('subnet dialog: $name', (tester) async {
          final semantics = tester.ensureSemantics();
          final h = await NetworkHarness.create();
          await h.pump(tester, size: size, textScale: scale, theme: theme);
          await tapOn(tester, find.text('Add subnet'));
          await tester.enterText(
            find.widgetWithText(TextField, 'Subnet (CIDR)'),
            '10.40.0.0/19',
          );
          await tester.tap(
            find.descendant(
              of: find.byType(AlertDialog),
              matching: find.widgetWithText(FilledButton, 'Add subnet'),
            ),
          );
          await settle(tester);
          expect(
            find.text('Tick the box to confirm this large subnet.'),
            findsOneWidget,
          );
          await expectAccessible(tester);
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(tester);
          expect(find.byType(AlertDialog), findsNothing);
          semantics.dispose();
        });
      }
    }
  }

  testWidgets('headings are header nodes with the right levels', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final h = await filledHarness(tester);
    await h.pump(tester, size: const Size(1280, 6000));
    final headings = tester.widgetList<Heading>(find.byType(Heading)).toList();
    expect(headings.where((x) => x.level == 1).map((x) => x.text), ['Network']);
    expect(headings.where((x) => x.level == 2).map((x) => x.text), [
      'Before you scan',
      'Subnets',
      'Sweep',
      'Baseline',
      'MAC vendor list',
      'Ping monitoring',
    ]);
    for (final title in [
      'Hosts found',
      'Compare with the last sweep',
      'Hosts in this baseline',
    ]) {
      expect(
        tester.widget<Heading>(find.widgetWithText(Heading, title)).level,
        3,
        reason: title,
      );
    }
    for (final heading in headings) {
      // The heading's own node, below the Focus a focusable heading adds.
      final data = tester
          .getSemantics(
            find.descendant(
              of: find.byWidget(heading),
              matching: find.text(heading.text),
            ),
          )
          .getSemanticsData();
      expect(data.label, heading.text);
      expect(data.flagsCollection.isHeader, isTrue, reason: heading.text);
      expect(data.headingLevel, heading.level, reason: heading.text);
    }
    semantics.dispose();
  });

  testWidgets('Tab reaches the main controls in reading order and moves on', (
    tester,
  ) async {
    final h = await filledHarness(tester);
    await h.pump(tester, size: const Size(1280, 6000));
    final targets = <String, Finder>{
      'sign-off': find.text(ScanWarningSection.checkboxLabel),
      'add subnet': find.text('Add subnet'),
      'edit subnet': buttonNamed('Edit Science AV'),
      'remove subnet': buttonNamed('Remove Science AV'),
      'rate': find.widgetWithText(TextField, 'Requests per second'),
      'concurrency': find.widgetWithText(TextField, 'Pings at once'),
      'start': find.text('Start sweep'),
      'defaults': find.text('Use default settings'),
      'filter hosts found': find.widgetWithText(
        TextField,
        'Filter hosts found',
      ),
      'add new host': buttonNamed('Add to baseline 10.9.0.3'),
      'ignore new host': buttonNamed('Ignore 10.9.0.3'),
      'retire missing': buttonNamed('Retire 10.9.0.2').first,
      'accept change': buttonNamed('Accept change 10.9.0.1'),
      'filter baseline': find.widgetWithText(
        TextField,
        'Filter baseline hosts',
      ),
      'coverage': find.text('Update Covered by labels'),
      'create baseline': find.text('Create baseline from the last sweep'),
      'download': find.text('Download vendor list from IEEE'),
      'load file': find.text('Load from file'),
      'ping switch': find.text('Monitor these hosts by ping'),
    };
    for (final entry in targets.entries) {
      expect(entry.value, findsOneWidget, reason: entry.key);
    }
    final elements = {
      for (final entry in targets.entries)
        entry.key: tester.element(entry.value),
    };

    final reached = <String>[];
    FocusNode? first;
    var wrapped = false;
    for (var i = 0; i < 400; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final node = FocusManager.instance.primaryFocus;
      final context = node?.context;
      if (node == null || context == null) continue;
      if (identical(node, first)) {
        wrapped = true;
        break;
      }
      first ??= node;
      for (final entry in elements.entries) {
        if (!reached.contains(entry.key) &&
            _related(context as Element, entry.value)) {
          reached.add(entry.key);
        }
      }
    }
    expect(reached, targets.keys.toList());
    expect(wrapped, isTrue, reason: 'Tab must leave the page and come back');
  });

  testWidgets('Enter on the focused Start button starts a sweep', (
    tester,
  ) async {
    final h = await NetworkHarness.create(
      signedOffAt: DateTime.utc(2026, 12, 1),
    );
    await h.pump(tester, size: const Size(1280, 2400));
    final start = find.text('Start sweep');
    final node = Focus.of(tester.element(start));
    node.requestFocus();
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(h.scanState.running, isTrue);
    await h.waitForSweep(tester);
    expect(find.text('Finished'), findsOneWidget);
  });
}

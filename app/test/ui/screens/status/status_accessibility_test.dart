// The status board at desktop widths, at 100% and 200% text, in every
// theme, with every section on screen: no overflow (an overflow fails the
// test), readable contrast, labelled 48 x 48 targets and headings (WCAG
// 1.3.1, 1.4.3, 1.4.4, 1.4.10, 2.4.6, 2.5.8, 4.1.2).

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:av_disaster_response/ui/screens/status/status_screen.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/fakes.dart';
import 'status_harness.dart';

/// Shows every section: a suggestion, a failing source, the vendor docs
/// tag, offline devices in two buildings, a baseline host not answering
/// ping, the review queue and the paused notice.
Future<Board> busyBoard(
  WidgetTester tester, {
  required Size size,
  required double textScale,
  required ThemeVariant theme,
}) async {
  final board = await pumpBoard(
    tester,
    sources: [gveConfig(), netdiscoConfig(), astraConfig(), pingConfig()],
    baselines: [testBaseline()],
    extraGve: {'x1': 'ZZZ 999'},
    size: size,
    textScale: textScale,
    theme: theme,
  );
  board.netdisco.fail = SourceUnreachableException('Could not connect.');
  board.setGve(sciDevices, ObservedState.offline);
  board.setGve(['l101'], ObservedState.offline);
  board.pinger.silent.add('10.20.0.10');
  await board.poll();
  await board.runDetection();
  board.app.status.pause();
  await settle(tester);
  return board;
}

/// Moves the board up until no control is cut in two by the top or the
/// bottom of the view. A control half scrolled out of view reports its
/// visible part only, which would fail the 48 x 48 target check although
/// the control itself is large enough.
Future<void> _avoidCutControls(
  WidgetTester tester,
  ScrollPosition position,
) async {
  final view = tester.getRect(boardScrollable());
  final controls = find.descendant(
    of: find.byType(StatusScreen),
    matching: find.byWidgetPredicate(
      (w) => w is ButtonStyleButton || w is InkWell,
    ),
  );
  for (var tries = 0; tries < 10; tries++) {
    double? shift;
    for (final e in controls.evaluate()) {
      final box = e.renderObject;
      if (box is! RenderBox || !box.hasSize || !box.attached) continue;
      final r = box.localToGlobal(Offset.zero) & box.size;
      if (r.top < view.top && r.bottom > view.top) {
        // Show it whole at the top.
        shift = r.top - view.top;
        break;
      }
      if (r.top < view.bottom && r.bottom > view.bottom) {
        // Push it whole below the bottom.
        shift = r.top - view.bottom;
        break;
      }
    }
    if (shift == null || shift == 0) return;
    position.jumpTo(
      (position.pixels + shift).clamp(0, position.maxScrollExtent),
    );
    await settle(tester);
  }
}

/// Checks the board from top to bottom, one screen at a time. With
/// [every] (the busy board), also checks that every section's heading was
/// seen.
Future<void> expectWholeBoardAccessible(
  WidgetTester tester, {
  bool every = true,
}) async {
  final scrollable = boardScrollable();
  final position = tester.state<ScrollableState>(scrollable).position;
  position.jumpTo(0);
  await settle(tester);
  final seen = <String>{};
  while (true) {
    final before = position.pixels;
    await _avoidCutControls(tester, position);
    await expectAccessible(tester);
    for (final h in tester.widgetList<Heading>(find.byType(Heading))) {
      seen.add('${h.level} ${h.text}');
    }
    if (position.pixels >= position.maxScrollExtent) break;
    // Always forward, even after moving up for a cut control.
    final next = (before + position.viewportDimension * 0.8).clamp(
      0.0,
      position.maxScrollExtent,
    );
    position.jumpTo(
      next > position.pixels
          ? next
          : (position.pixels + position.viewportDimension * 0.5).clamp(
              0.0,
              position.maxScrollExtent,
            ),
    );
    await settle(tester);
  }
  expect(seen.where((h) => h.startsWith('1 ')), {'1 Status'});
  expect(seen, contains('2 Network baseline'));
  if (!every) return;
  expect(
    seen,
    containsAll(<String>[
      '2 Possible incident',
      '2 Devices',
      '2 Network baseline',
      '2 Sources',
      '2 Buildings by impact',
      '2 Review queue',
      '3 GVE (test)',
      '3 NetDisco (test)',
      '3 Astra (test)',
      '3 Ping (Fall term)',
    ]),
  );
}

void main() {
  for (final theme in themeVariants) {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        final name =
            '${theme.name}, ${size.width.toInt()} x ${size.height.toInt()}, '
            'text ${(scale * 100).round()}%';

        testWidgets('every section: $name', (tester) async {
          final semantics = tester.ensureSemantics();
          final board = await busyBoard(
            tester,
            size: size,
            textScale: scale,
            theme: theme,
          );
          expect(board.app.incident.suggestion, isNotNull);
          expect(find.textContaining('Updates are paused'), findsOneWidget);
          expect(
            find.textContaining('1 of 4 baseline hosts is not answering'),
            findsOneWidget,
          );
          await expectWholeBoardAccessible(tester);
          await board.close();
          semantics.dispose();
        });
      }
    }
  }

  // The baseline section's other states: no baseline saved, and a ping
  // source that is failing (Unknown), with the Network page button.
  for (final theme in themeVariants) {
    for (final (size, scale) in [
      (desktopSizes.first, textScales.last),
      (desktopSizes.last, textScales.first),
    ]) {
      final name =
          '${theme.name}, ${size.width.toInt()} x ${size.height.toInt()}, '
          'text ${(scale * 100).round()}%';

      testWidgets('baseline section without a baseline: $name', (tester) async {
        final semantics = tester.ensureSemantics();
        final board = await pumpBoard(
          tester,
          size: size,
          textScale: scale,
          theme: theme,
        );
        expect(find.textContaining('Network baseline: none saved'), findsOne);
        await expectWholeBoardAccessible(tester, every: false);
        await board.close();
        semantics.dispose();
      });

      testWidgets('baseline section with ping failing: $name', (tester) async {
        final semantics = tester.ensureSemantics();
        final board = await pumpBoard(
          tester,
          sources: [gveConfig(), pingConfig()],
          baselines: [testBaseline()],
          size: size,
          textScale: scale,
          theme: theme,
        );
        board.pinger.fail = NetscanException('Ping is not available.');
        await board.poll();
        expect(find.textContaining('Network baseline: Unknown.'), findsOne);
        await expectWholeBoardAccessible(tester, every: false);
        await board.close();
        semantics.dispose();
      });
    }
  }

  testWidgets('headings are header nodes named by their text', (tester) async {
    final semantics = tester.ensureSemantics();
    final board = await busyBoard(
      tester,
      size: const Size(1280, 800),
      textScale: 1,
      theme: themeVariants.first,
    );
    final position = tester.state<ScrollableState>(boardScrollable()).position;
    final checked = <String>{};
    while (true) {
      final headings = find.descendant(
        of: find.byType(StatusScreen),
        matching: find.byType(Heading),
      );
      for (final h in tester.widgetList<Heading>(headings)) {
        if (!checked.add(h.text)) continue;
        final data = tester
            .getSemantics(
              find.descendant(
                of: find.byWidget(h),
                matching: find.text(h.text),
              ),
            )
            .getSemanticsData();
        expect(data.label, h.text, reason: h.text);
        expect(data.flagsCollection.isHeader, isTrue, reason: h.text);
        expect(data.headingLevel, h.level, reason: h.text);
      }
      if (position.pixels >= position.maxScrollExtent) break;
      position.jumpTo(
        (position.pixels + position.viewportDimension * 0.8).clamp(
          0,
          position.maxScrollExtent,
        ),
      );
      await settle(tester);
    }
    expect(checked, contains('Status'));
    await board.close();
    semantics.dispose();
  });
}

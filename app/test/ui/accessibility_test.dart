// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
//
// The shell and every screen at desktop widths, at 100% and 200% text, in
// every theme: no overflow (an overflow fails the test), readable contrast,
// and labelled, large enough tap targets (WCAG 1.4.3, 1.4.4, 1.4.10, 2.5.8,
// 4.1.2). The pages run over the app state (a test campus), so the real
// screens, the setup wizard included, find their providers.

import 'dart:ui' show Tristate;

import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/widgets/status_chip.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/ui_helpers.dart';

void main() {
  for (final theme in themeVariants) {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        final name =
            '${theme.name}, ${size.width.toInt()} x ${size.height.toInt()}, '
            'text ${(scale * 100).round()}%';

        testWidgets('every destination: $name', (tester) async {
          final semantics = tester.ensureSemantics();
          await pumpApp(
            tester,
            size: size,
            textScale: scale,
            theme: theme,
            withAppState: true,
          );
          for (final d in AppDestination.values) {
            await goTo(tester, d);
            expect(
              find.widgetWithText(Heading, d.label),
              findsOneWidget,
              reason: d.label,
            );
            await expectAccessible(tester);
          }
          semantics.dispose();
        });

        testWidgets('setup wizard: $name', (tester) async {
          final semantics = tester.ensureSemantics();
          await pumpApp(
            tester,
            size: size,
            textScale: scale,
            theme: theme,
            showSetup: true,
            withAppState: true,
          );
          expect(find.widgetWithText(Heading, 'Setup'), findsOneWidget);
          await expectAccessible(tester);
          semantics.dispose();
        });
      }
    }
  }

  testWidgets('every heading is a header node named by its visible text', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester, withAppState: true);
    final first = app.navigation.current;
    for (final d in AppDestination.values) {
      await goTo(tester, d);
      final headings = tester
          .widgetList<Heading>(find.byType(Heading).hitTestable())
          .toList();
      expect(headings, isNotEmpty, reason: d.label);
      expect(headings.where((h) => h.level == 1).map((h) => h.text), [
        d.label,
      ], reason: 'one level 1 heading on ${d.label}');
      for (final h in headings) {
        final data = tester.getSemantics(find.byWidget(h)).getSemanticsData();
        expect(data.label, h.text, reason: '${d.label}: ${h.text}');
        expect(data.flagsCollection.isHeader, isTrue, reason: h.text);
        expect(data.headingLevel, h.level, reason: h.text);
        // A heading that can take focus says so on this same node, so a
        // screen reader follows focus to the heading itself.
        if (h.focusNode case final node?) {
          expect(
            data.flagsCollection.isFocused,
            node.hasPrimaryFocus ? Tristate.isTrue : Tristate.isFalse,
            reason: '${d.label}: ${h.text} focus',
          );
        }
      }
      // Choosing another page moves focus to its heading.
      if (d != first) {
        final page = headings.singleWhere((h) => h.level == 1);
        expect(page.focusNode?.hasPrimaryFocus, isTrue, reason: d.label);
      }
    }
    semantics.dispose();
  });

  testWidgets('status chips on screen show a word', (tester) async {
    await pumpApp(tester);
    final chips = tester.widgetList<StatusChip>(find.byType(StatusChip));
    expect(chips, isNotEmpty);
    for (final chip in chips) {
      expect(chip.label.trim(), isNotEmpty);
      expect(
        find.descendant(
          of: find.byWidget(chip),
          matching: find.text(chip.label),
        ),
        findsOneWidget,
      );
    }
  });

  testWidgets('the rail shows every label at 200% text in a short window', (
    tester,
  ) async {
    await pumpApp(tester, size: const Size(800, 600), textScale: 2);
    final rail = find.byType(NavigationRail);
    for (final d in AppDestination.values) {
      final label = find.descendant(of: rail, matching: find.text(d.label));
      expect(label, findsOneWidget);
      await tester.ensureVisible(label);
      await tester.pump();
      expect(label.hitTestable(), findsOneWidget, reason: d.label);
    }
    expect(
      tester.widget<NavigationRail>(rail).labelType,
      NavigationRailLabelType.all,
    );
  });

  testWidgets('each destination sets the page title', (tester) async {
    await pumpApp(tester);
    for (final d in AppDestination.values) {
      await goTo(tester, d);
      final titles = tester.widgetList<Title>(find.byType(Title));
      expect(
        titles.last.title,
        '${d.label} - AV Disaster Response',
        reason: d.label,
      );
    }
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).title,
      'AV Disaster Response',
    );
  });

  testWidgets('setup closes back to the shell', (tester) async {
    await pumpApp(tester, showSetup: true, withAppState: true);
    await tester.tap(find.text('Close setup'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(Heading, 'Status'), findsOneWidget);
    expect(find.byType(AdrApp), findsOneWidget);
  });
}

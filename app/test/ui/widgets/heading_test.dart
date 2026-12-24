// Headings: one semantics node per heading, named by its visible text,
// flagged as a header at its level, and, with a focus node, focusable and
// reporting focus on that same node so screen readers follow it.

import 'dart:ui' show Tristate;

import 'package:av_disaster_response/ui/widgets/widgets.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/ui_helpers.dart';

SemanticsNode _node(WidgetTester tester, Finder finder) =>
    tester.getSemantics(finder);

void main() {
  for (final withFocus in [false, true]) {
    final name = withFocus ? 'with a focus node' : 'without a focus node';

    testWidgets('a heading $name is one header node named by its text', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final node = withFocus ? FocusNode(debugLabel: 'heading') : null;
      addTearDown(() => node?.dispose());
      await tester.pumpWidget(
        themed(
          Column(
            children: [
              const Text('Before'),
              Heading('Rooms', level: 2, focusNode: node),
              const Text('After'),
            ],
          ),
        ),
      );
      final heading = _node(tester, find.byType(Heading));
      expect(identical(heading, _node(tester, find.text('Rooms'))), isTrue);
      final data = heading.getSemanticsData();
      expect(data.label, 'Rooms');
      expect(data.flagsCollection.isHeader, isTrue);
      expect(data.headingLevel, 2);
      expect(data.flagsCollection.isFocused != Tristate.none, withFocus);
      expect(heading.mergeAllDescendantsIntoThisNode, isFalse);
      semantics.dispose();
    });
  }

  testWidgets('a focused heading reports focus on its own header node', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final node = FocusNode(debugLabel: 'heading');
    addTearDown(node.dispose);
    await tester.pumpWidget(
      themed(
        Column(
          children: [
            OutlinedButton(onPressed: () {}, child: const Text('Before')),
            Heading('Science Hall', focusNode: node),
          ],
        ),
      ),
    );
    SemanticsData data() =>
        _node(tester, find.byType(Heading)).getSemanticsData();
    expect(data().flagsCollection.isFocused, Tristate.isFalse);
    expect(data().hasAction(SemanticsAction.focus), isTrue);

    node.requestFocus();
    await tester.pump();
    expect(data().label, 'Science Hall');
    expect(data().flagsCollection.isHeader, isTrue);
    expect(data().headingLevel, 1);
    expect(data().flagsCollection.isFocused, Tristate.isTrue);

    // Moving focus away clears the flag.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(node.hasFocus, isFalse);
    expect(data().flagsCollection.isFocused, Tristate.isFalse);

    // A screen reader's focus action moves keyboard focus to the heading.
    final heading = _node(tester, find.byType(Heading));
    heading.owner!.performAction(heading.id, SemanticsAction.focus);
    await tester.pump();
    expect(node.hasPrimaryFocus, isTrue);
    expect(data().flagsCollection.isFocused, Tristate.isTrue);
    semantics.dispose();
  });

  testWidgets('Tab skips a heading with a focus node, both ways', (
    tester,
  ) async {
    final node = FocusNode(debugLabel: 'heading');
    addTearDown(node.dispose);
    await tester.pumpWidget(
      themed(
        Column(
          children: [
            OutlinedButton(onPressed: () {}, child: const Text('Before')),
            Heading('Rooms', focusNode: node),
            OutlinedButton(onPressed: () {}, child: const Text('After')),
          ],
        ),
      ),
    );
    bool focused(String label) =>
        Focus.of(tester.element(find.text(label))).hasPrimaryFocus;

    // Tab: Before, then straight to After.
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focused('Before'), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(node.hasFocus, isFalse);
    expect(focused('After'), isTrue, reason: 'Tab passes over the heading');
    // Shift+Tab: from After straight back to Before.
    await simulateShiftTab(tester);
    expect(node.hasFocus, isFalse);
    expect(focused('Before'), isTrue, reason: 'Shift+Tab passes over it');

    // From the heading itself, Tab and Shift+Tab carry on either side.
    node.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(focused('After'), isTrue, reason: 'Tab carries on after it');
    node.requestFocus();
    await tester.pump();
    await simulateShiftTab(tester);
    expect(focused('Before'), isTrue, reason: 'Shift+Tab goes back before it');
  });

  testWidgets('a section card can hand focus to its heading', (tester) async {
    final semantics = tester.ensureSemantics();
    final node = FocusNode(debugLabel: 'section');
    addTearDown(node.dispose);
    await tester.pumpWidget(
      themed(
        SectionCard(
          title: 'Technicians',
          headingFocusNode: node,
          trailing: OutlinedButton(onPressed: () {}, child: const Text('Add')),
          children: const [Text('Tech 1'), Text('Tech 2')],
        ),
      ),
    );
    node.requestFocus();
    await tester.pump();
    final data = _node(tester, find.byType(Heading)).getSemanticsData();
    expect(data.label, 'Technicians');
    expect(data.flagsCollection.isHeader, isTrue);
    expect(data.headingLevel, 2);
    expect(data.flagsCollection.isFocused, Tristate.isTrue);
    semantics.dispose();
  });
}

/// Presses Shift+Tab.
Future<void> simulateShiftTab(WidgetTester tester) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
  await tester.pump();
}

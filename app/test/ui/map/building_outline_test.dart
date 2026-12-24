import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/map/building_editor.dart';
import 'package:av_disaster_response/ui/map/geo_utils.dart';
import 'package:av_disaster_response/ui/map/outline_draft.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../../helpers/ui_helpers.dart' show desktopSizes, themeVariants;
import 'map_kit_harness.dart';

/// The editable text inside the text field labelled [label].
EditableText field(WidgetTester tester, String label) =>
    tester.widget<EditableText>(
      find.descendant(
        of: find.widgetWithText(TextField, label),
        matching: find.byType(EditableText),
      ),
    );

/// Whether the text field labelled [label] has keyboard focus.
bool fieldFocused(WidgetTester tester, String label) =>
    field(tester, label).focusNode.hasFocus;

/// The text of the field labelled [label].
String fieldText(WidgetTester tester, String label) =>
    field(tester, label).controller.text;

/// Clicks the map at [offset] from its top-left corner. The pause keeps
/// two clicks from counting as a double click (which zooms).
Future<void> tapMap(WidgetTester tester, Offset offset) async {
  await tester.ensureVisible(find.byType(FlutterMap));
  await settle(tester);
  final map = tester.getRect(find.byType(FlutterMap));
  await tester.tapAt(map.topLeft + offset);
  await tester.pump(const Duration(milliseconds: 400));
  await settle(tester);
}

/// The button (of any Material kind) labelled [text].
Finder button(String text) => find.ancestor(
  of: find.text(text),
  matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
);

/// Taps the button labelled [text], scrolling it into view first.
Future<void> tapButton(WidgetTester tester, String text) async {
  final finder = button(text);
  // Let any scrolling to a focused field finish first.
  await settle(tester);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

/// Taps the control whose accessible name is [label].
Future<void> tapLabelled(WidgetTester tester, String label) async {
  final finder = find.bySemanticsLabel(label);
  await settle(tester);
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

/// Presses Tab until the focused node's debug label is [label].
Future<void> tabTo(WidgetTester tester, String label) async {
  for (var i = 0; i < 20; i++) {
    if (FocusManager.instance.primaryFocus?.debugLabel == label) return;
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
  }
  fail('Tab never reached "$label"');
}

/// Presses Enter on the focused control.
Future<void> pressEnter(WidgetTester tester) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await settle(tester);
}

/// Types [text] into the focused field, as the keyboard would.
Future<void> type(WidgetTester tester, String text) async {
  tester.testTextInput.enterText(text);
  await tester.pump();
}

/// An editor with no buildings yet, opening at a fixed centre, whose
/// saved list is in [saved].
Widget emptyEditor(List<List<Building>> saved) {
  var buildings = <Building>[];
  return StatefulBuilder(
    builder: (context, setState) => BuildingEditor(
      buildings: buildings,
      center: const GeoPoint(45, -120),
      onChanged: (next) => setState(() {
        buildings = next;
        saved.add(next);
      }),
    ),
  );
}

/// An editor over [twoBuildings], whose saved list is in [saved].
Widget campusEditor(List<List<Building>> saved) {
  var buildings = twoBuildings();
  return StatefulBuilder(
    builder: (context, setState) => BuildingEditor(
      buildings: buildings,
      onChanged: (next) => setState(() {
        buildings = next;
        saved.add(next);
      }),
    ),
  );
}

void main() {
  group('outlineProblem', () {
    test('accepts a simple outline', () {
      final ring = square(45, -120);
      expect(outlineProblem(ring), isNull);
      // Corners are taken as listed: a closing corner is a duplicate.
      expect(
        outlineProblem([...ring, ring.first]),
        startsWith('Corners 1 and 5 are at the same place.'),
      );
      // A concave L shape is still simple.
      expect(
        outlineProblem(const [
          GeoPoint(45.0, -120.0),
          GeoPoint(45.0, -119.998),
          GeoPoint(45.001, -119.998),
          GeoPoint(45.001, -119.999),
          GeoPoint(45.002, -119.999),
          GeoPoint(45.002, -120.0),
        ]),
        isNull,
      );
    });

    test('needs 3 corners', () {
      expect(outlineProblem(const []), 'An outline needs at least 3 corners.');
      expect(
        outlineProblem(square(45, -120).take(2).toList()),
        'An outline needs at least 3 corners.',
      );
    });

    test('rejects corners at the same place', () {
      final ring = square(45, -120);
      expect(
        outlineProblem([...ring, ring[1]]),
        startsWith('Corners 2 and 5 are at the same place.'),
      );
    });

    test('rejects corners in a line', () {
      expect(
        outlineProblem(const [
          GeoPoint(45.0, -120.0),
          GeoPoint(45.001, -120.0),
          GeoPoint(45.002, -120.0),
        ]),
        startsWith('The corners are all in a line.'),
      );
    });

    test('rejects an outline that crosses itself', () {
      final s = square(45, -120);
      // Bow tie: south-west, north-east, south-east, north-west.
      final bowTie = [s[0], s[2], s[1], s[3]];
      expect(
        outlineProblem(bowTie),
        'The outline crosses itself: the edge from corner 1 to corner 2 '
        'crosses the edge from corner 3 to corner 4. Move or remove corners '
        'so no edges cross.',
      );
    });

    test('rejects a corner that touches another edge', () {
      // Corner 4 sits on the edge from corner 1 to corner 2.
      expect(
        outlineProblem(const [
          GeoPoint(45.0, -120.0),
          GeoPoint(45.0, -119.998),
          GeoPoint(45.002, -119.998),
          GeoPoint(45.0, -119.999),
          GeoPoint(45.002, -120.0),
        ]),
        startsWith('The outline crosses itself'),
      );
    });

    test('rejects an outline that doubles back', () {
      expect(
        outlineProblem(const [
          GeoPoint(45.0, -120.0),
          GeoPoint(45.0, -119.998),
          GeoPoint(45.0, -119.999),
          GeoPoint(45.002, -120.0),
        ]),
        startsWith('The outline doubles back on itself at corner 2.'),
      );
    });

    // Typed corners off the grid axes: floating-point slop must not let a
    // line or a touching corner through.
    test('checks diagonal outlines exactly', () {
      expect(
        outlineProblem(const [
          GeoPoint(45.0, -120.0),
          GeoPoint(45.001, -119.999),
          GeoPoint(45.002, -119.998),
        ]),
        startsWith('The corners are all in a line.'),
      );
      expect(
        outlineProblem(const [
          GeoPoint(45.0, -120.0),
          GeoPoint(45.002, -119.998),
          GeoPoint(45.0, -119.998),
          GeoPoint(45.001, -119.999),
        ]),
        startsWith('The outline doubles back on itself at corner 1.'),
      );
      expect(
        outlineProblem(const [
          GeoPoint(45.0, -120.0),
          GeoPoint(45.002, -119.998),
          GeoPoint(45.0, -119.996),
          GeoPoint(45.001, -119.999),
          GeoPoint(44.999, -119.998),
        ]),
        startsWith(
          'The outline crosses itself: the edge from corner 1 to corner 2 '
          'crosses the edge from corner 3 to corner 4.',
        ),
      );
      // Nearly in a line is still a shape.
      expect(
        outlineProblem(const [
          GeoPoint(45.0, -120.0),
          GeoPoint(45.001, -119.999),
          GeoPoint(45.002, -119.997999),
        ]),
        isNull,
      );
    });
  });

  group('OutlineDraft', () {
    testWidgets('loads, reads and removes corners', (tester) async {
      final draft = OutlineDraft();
      addTearDown(draft.dispose);
      draft.load([...square(45, -120), square(45, -120).first]);
      expect(draft.length, 4, reason: 'the closing point is dropped');
      expect(draft.points, hasLength(4));
      final blank = draft.add();
      expect(draft.points, isNull, reason: 'an empty corner is not usable');
      expect(draft.drawable.map((e) => e.$1), [1, 2, 3, 4]);
      draft.remove(blank);
      draft.remove(draft.corners.first);
      expect(draft.length, 3);
      expect(draft.byId(draft.corners.first.id), draft.corners.first);
      await tester.pump();
    });
  });

  group('BuildingEditor outlines', () {
    testWidgets('draws an outline by clicking the map', (tester) async {
      final tiles = offlineTiles();
      final saved = <List<Building>>[];
      await pumpKit(tester, emptyEditor(saved), tiles: tiles);
      await tapButton(tester, 'Add building');
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Annex');
      expect(find.text('No outline yet.'), findsOneWidget);

      await tapButton(tester, 'Draw outline on the map');
      expect(find.byKey(const ValueKey('outline-drawing-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('map-crosshair')), findsOneWidget);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Campus map',
        reason: 'the map takes focus so arrow keys move it',
      );
      expect(find.text('Stop drawing'), findsOneWidget);

      await tapMap(tester, const Offset(120, 120));
      await tapMap(tester, const Offset(420, 120));
      expect(find.textContaining('Drawing the outline: 2 corners'), findsOne);
      // Two corners show as a line, with their numbers.
      expect(find.byType(PolylineLayer), findsOneWidget);
      expect(find.byKey(const ValueKey('outline-corner-2')), findsOneWidget);
      await tapMap(tester, const Offset(600, 300));
      expect(find.textContaining('Drawing the outline: 3 corners'), findsOne);
      expect(find.byKey(const ValueKey('outline-corner-3')), findsOneWidget);

      // Undo takes the last corner away.
      await tapButton(tester, 'Undo last corner');
      expect(find.byKey(const ValueKey('outline-corner-3')), findsNothing);
      expect(find.widgetWithText(TextField, 'Corner 3 latitude'), findsNothing);
      await tapMap(tester, const Offset(300, 320));
      // The corner list matches the drawing.
      expect(find.text('Outline (3 corners)'), findsOneWidget);
      final third = parseCoordinate(fieldText(tester, 'Corner 3 latitude'));
      expect(third, isNotNull);

      await tapButton(tester, 'Finish outline');
      expect(find.byKey(const ValueKey('outline-drawing-bar')), findsNothing);
      expect(find.byKey(const ValueKey('map-crosshair')), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Draw outline',
        reason: 'focus returns to where drawing started',
      );

      // No entrance is needed when the building has an outline.
      await tapButton(tester, 'Save');
      final annex = saved.last.single;
      expect(annex.name, 'Annex');
      expect(annex.entrance, isNull);
      expect(annex.outline, hasLength(3));
      expect(annex.outline[2].lat, closeTo(third!, 1e-6));
      expect(outlineProblem(annex.outline), isNull);
      expect(find.textContaining('Outline of 3 points'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });

    testWidgets('Finish rejects too few corners and crossing edges', (
      tester,
    ) async {
      final tiles = offlineTiles();
      final saved = <List<Building>>[];
      await pumpKit(tester, emptyEditor(saved), tiles: tiles);
      await tapButton(tester, 'Add building');
      await tapButton(tester, 'Draw outline on the map');
      await tapMap(tester, const Offset(120, 100));
      await tapMap(tester, const Offset(500, 300));
      await tapButton(tester, 'Finish outline');
      expect(
        find.text('An outline needs at least 3 corners.'),
        findsWidgets,
        reason: 'said under the map and by the corner list',
      );
      expect(
        find.byKey(const ValueKey('outline-drawing-bar')),
        findsOneWidget,
        reason: 'still drawing',
      );

      // Two more clicks make a bow tie.
      await tapMap(tester, const Offset(500, 100));
      expect(
        find.text('An outline needs at least 3 corners.'),
        findsNothing,
        reason: 'the message goes once the outline changes',
      );
      await tapMap(tester, const Offset(120, 300));
      await tapButton(tester, 'Finish outline');
      expect(find.textContaining('The outline crosses itself'), findsWidgets);
      // The draft is drawn dashed while it has a problem.
      final polygon = tester
          .widgetList<PolygonLayer>(find.byType(PolygonLayer))
          .last
          .polygons
          .single;
      expect(polygon.pattern, isNot(const StrokePattern.solid()));

      // Saving says the same and keeps nothing.
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Annex');
      await tapButton(tester, 'Save');
      expect(saved, isEmpty);
      expect(find.textContaining('The outline crosses itself'), findsWidgets);
      expect(
        find.textContaining('Enter the entrance'),
        findsNothing,
        reason: 'the outline problem is the one to fix',
      );

      // Moving corner 4 to the other side untangles it.
      await tapLabelled(tester, 'Move corner 4 on the map');
      expect(find.text('Click the map where corner 4 goes.'), findsOneWidget);
      await tapMap(tester, const Offset(500, 300));
      // Corners 2 and 4 are now at the same place: still a problem.
      await tapLabelled(tester, 'Remove corner 2');
      await tapButton(tester, 'Finish outline');
      expect(find.byKey(const ValueKey('outline-problem')), findsNothing);
      await tapButton(tester, 'Save');
      expect(saved.single.single.outline, hasLength(3));
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });

    testWidgets('draws an outline with the keyboard alone', (tester) async {
      final tiles = offlineTiles();
      final saved = <List<Building>>[];
      await pumpKit(tester, emptyEditor(saved), tiles: tiles);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tabTo(tester, 'Add building');
      await pressEnter(tester);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Building name');
      await type(tester, 'Arts Annex');

      // Add corner moves focus to the new corner's latitude field.
      await tabTo(tester, 'Add corner');
      await pressEnter(tester);
      expect(fieldFocused(tester, 'Corner 1 latitude'), isTrue);
      await type(tester, '45.0');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(fieldFocused(tester, 'Corner 1 longitude'), isTrue);
      await type(tester, '-120.0');

      await tabTo(tester, 'Add corner');
      await pressEnter(tester);
      expect(fieldFocused(tester, 'Corner 2 latitude'), isTrue);
      await type(tester, '95');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      await type(tester, 'east');

      // The map centre (45, -120 here) can be a corner too.
      await tabTo(tester, 'Add corner');
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(button('Add the map centre as a corner'), findsOneWidget);
      await pressEnter(tester);
      expect(fieldText(tester, 'Corner 3 latitude'), '45.0');
      expect(fieldText(tester, 'Corner 3 longitude'), '-120.0');

      // Saving shows each problem next to its field.
      await tapButton(tester, 'Save');
      expect(saved, isEmpty);
      expect(
        find.descendant(
          of: find.widgetWithText(TextField, 'Corner 2 latitude'),
          matching: find.text('Latitude must be between -90 and 90.'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.widgetWithText(TextField, 'Corner 2 longitude'),
          matching: find.text('Enter a number, such as -120.0034.'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('Some corners need a change'), findsOneWidget);

      // Corner 3 duplicates corner 1: fixing corner 2 shows that next.
      await tester.enterText(
        find.widgetWithText(TextField, 'Corner 2 latitude'),
        '45.0',
      );
      await settle(tester);
      expect(
        find.text('Latitude must be between -90 and 90.'),
        findsNothing,
        reason: 'a field error goes once the field changes',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Corner 2 longitude'),
        '-119.999',
      );
      await tapButton(tester, 'Save');
      expect(
        find.textContaining('Corners 1 and 3 are at the same place'),
        findsOneWidget,
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Corner 3 latitude'),
        '45.001',
      );
      await tapButton(tester, 'Save');
      expect(saved.single.single.outline, const [
        GeoPoint(45.0, -120.0),
        GeoPoint(45.0, -119.999),
        GeoPoint(45.001, -120.0),
      ]);
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });

    testWidgets('removing a corner moves focus to a sensible place', (
      tester,
    ) async {
      final tiles = offlineTiles();
      final saved = <List<Building>>[];
      await pumpKit(tester, campusEditor(saved), tiles: tiles);
      await tapLabelled(tester, 'Edit Library');
      expect(find.text('Outline (4 corners)'), findsOneWidget);
      final third = fieldText(tester, 'Corner 3 latitude');

      // The next corner takes the removed one's place, and focus.
      await tapLabelled(tester, 'Remove corner 2');
      expect(find.text('Outline (3 corners)'), findsOneWidget);
      expect(fieldFocused(tester, 'Corner 2 latitude'), isTrue);
      expect(fieldText(tester, 'Corner 2 latitude'), third);

      // Removing the last corner focuses the one before it.
      await tapLabelled(tester, 'Remove corner 3');
      expect(fieldFocused(tester, 'Corner 2 latitude'), isTrue);

      await tapLabelled(tester, 'Remove corner 2');
      await tapLabelled(tester, 'Remove corner 1');
      expect(find.text('No outline yet.'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Add corner');

      // Saving without the outline keeps the entrance rule.
      await tapButton(tester, 'Save');
      expect(saved, isEmpty);
      expect(find.textContaining('Enter the entrance'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });

    testWidgets('edits a saved outline and keeps an untouched one exactly', (
      tester,
    ) async {
      final tiles = offlineTiles();
      final saved = <List<Building>>[];
      await pumpKit(tester, campusEditor(saved), tiles: tiles);
      await tapLabelled(tester, 'Edit Library');
      // The saved outline is drawn from the form while editing.
      expect(find.byKey(const ValueKey('outline-corner-4')), findsOneWidget);
      expect(find.byKey(const ValueKey('building-marker-lib')), findsNothing);
      await tapButton(tester, 'Save');
      expect(saved.last.last.outline, square(45.0, -120.003));

      // Move corner 1 on the map, then type over corner 2.
      await tapLabelled(tester, 'Edit Library');
      final before = fieldText(tester, 'Corner 1 latitude');
      await tapLabelled(tester, 'Move corner 1 on the map');
      expect(find.text('Stop moving'), findsOneWidget);
      // Escape stops without moving anything.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.text('Click the map where corner 1 goes.'), findsNothing);
      await tapLabelled(tester, 'Move corner 1 on the map');
      final map = tester.getRect(find.byType(FlutterMap));
      await tester.tapAt(map.bottomLeft + const Offset(40, -60));
      await tester.pump(const Duration(milliseconds: 400));
      await settle(tester);
      expect(fieldText(tester, 'Corner 1 latitude'), isNot(before));
      expect(fieldFocused(tester, 'Corner 1 latitude'), isTrue);
      expect(find.text('Click the map where corner 1 goes.'), findsNothing);

      await tapButton(tester, 'Clear outline');
      expect(find.text('No outline yet.'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Draw outline');
      await tester.ensureVisible(find.widgetWithText(TextButton, 'Cancel'));
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await settle(tester);
      expect(
        saved.last.last.outline,
        square(45.0, -120.003),
        reason: 'Cancel keeps the saved outline',
      );
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });

    testWidgets('Escape stops drawing', (tester) async {
      final tiles = offlineTiles();
      await pumpKit(tester, emptyEditor([]), tiles: tiles);
      await tapButton(tester, 'Add building');
      await tapButton(tester, 'Draw outline on the map');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byKey(const ValueKey('outline-drawing-bar')), findsNothing);
      expect(find.text('Draw outline on the map'), findsOneWidget);
      // Map clicks pick a building again, here adding one.
      await tapMap(tester, const Offset(200, 200));
      expect(find.text('No outline yet.'), findsOneWidget);
      await tiles.dispose();
    });

    testWidgets('Escape from the drawing bar keeps focus on the page', (
      tester,
    ) async {
      final tiles = offlineTiles();
      await pumpKit(tester, emptyEditor([]), tiles: tiles);
      await tapButton(tester, 'Add building');
      await tapButton(tester, 'Draw outline on the map');
      await tapMap(tester, const Offset(120, 120));
      await tapMap(tester, const Offset(420, 120));
      // A keyboard user on a bar button adds the map centre, then stops.
      Focus.of(tester.element(find.text('Add the map centre as a corner')))
          .requestFocus();
      await tester.pump();
      await pressEnter(tester);
      expect(find.textContaining('Drawing the outline: 3 corners'), findsOne);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byKey(const ValueKey('outline-drawing-bar')), findsNothing);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'Draw outline',
        reason: 'the focused button went away with the bar',
      );
      expect(tester.takeException(), isNull);
      await tiles.dispose();
    });

    testWidgets('leaves Escape to the page when no map mode is on', (
      tester,
    ) async {
      final tiles = offlineTiles();
      var pageEscapes = 0;
      await pumpKit(
        tester,
        CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.escape): () =>
                pageEscapes++,
          },
          child: emptyEditor([]),
        ),
        tiles: tiles,
      );
      await tapButton(tester, 'Add building');
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'Building name');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(pageEscapes, 1, reason: 'a dialog around the editor can close');

      await tapButton(tester, 'Draw outline on the map');
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.byKey(const ValueKey('outline-drawing-bar')), findsNothing);
      expect(pageEscapes, 1, reason: 'stopping drawing uses the Escape');
      await tiles.dispose();
    });

    group('meets guidelines while drawing at 200% text', () {
      for (final theme in themeVariants) {
        for (final size in desktopSizes) {
          testWidgets('${theme.name}, ${size.width.toInt()} px', (
            tester,
          ) async {
            final tiles = offlineTiles();
            await pumpKit(
              tester,
              campusEditor([]),
              tiles: tiles,
              size: size,
              textScale: 2,
              dark: theme.mode == ThemeMode.dark,
              highContrast: theme.highContrast,
            );
            await tapLabelled(tester, 'Edit Library');
            await tapButton(tester, 'Draw outline on the map');
            // A field error and an outline problem on screen.
            await tester.enterText(
              find.widgetWithText(TextField, 'Corner 1 latitude'),
              'north',
            );
            await tapButton(tester, 'Finish outline');
            expect(tester.takeException(), isNull);
            await tester.ensureVisible(
              find.byKey(const ValueKey('outline-drawing-bar')),
            );
            await settle(tester);
            await expectAccessible(tester);
            await tester.ensureVisible(
              find.widgetWithText(TextField, 'Corner 1 latitude'),
            );
            await settle(tester);
            expect(
              find.text('Enter a number, such as 45.0012.'),
              findsOneWidget,
            );
            await expectAccessible(tester);
            await tapLabelled(tester, 'Move corner 2 on the map');
            await tester.ensureVisible(find.byType(FlutterMap));
            await settle(tester);
            expect(tester.takeException(), isNull);
            await expectAccessible(tester);
            await tiles.dispose();
          });
        }
      }
    });
  });
}

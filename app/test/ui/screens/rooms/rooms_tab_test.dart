// The Rooms tab: order by building then room number, sorting, filters,
// search, the room detail and editing a room through AppConfigState.

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/rooms/rooms_screen.dart';
import 'package:av_disaster_response/ui/screens/rooms/rooms_tab.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'rooms_harness.dart';

/// The room buttons in table order.
List<String> roomOrder(WidgetTester tester) => [
  for (final b in tester.widgetList<RowOpenButton>(
    find.descendant(
      of: find.byType(RoomsMaster),
      matching: find.byType(RowOpenButton),
    ),
  ))
    b.label,
];

void main() {
  testRooms('rooms list in building then room-number order', (tester) async {
    await pumpRooms(tester);
    expect(find.byType(RoomsScreen), findsOneWidget);
    final level1 = tester
        .widgetList<Heading>(find.byType(Heading))
        .where((h) => h.level == 1)
        .map((h) => h.text);
    expect(level1, ['Rooms & devices']);
    expect(roomOrder(tester), [
      for (final b in ['LIB', 'SCI'])
        for (var n = 101; n <= 106; n++) '$b $n',
    ]);
    expect(find.text('12 rooms'), findsOneWidget);
    // The state summary and the PDU and critical columns.
    expect(find.text('1 of 1 offline'), findsOneWidget);
    expect(find.text('Switched PDU'), findsOneWidget);
    expect(find.text('Critical device'), findsOneWidget);
    expect(find.text('In session until 10:50'), findsOneWidget);
  });

  testRooms('a saved schedule in use is named, with its age', (tester) async {
    final r = await pumpRooms(tester);
    expect(find.textContaining('Priorities use'), findsNothing);
    ScriptedSchedule.failAll = SourceUnreachableException('Could not connect.');
    await r.app.scheduleState.refresh();
    await settle(tester);
    expect(
      find.text(
        'Priorities use the schedule as of 10:00:00; Schedule file (test) '
        'is not answering.',
      ),
      findsOneWidget,
    );
  });

  testRooms('sorting by device state puts offline rooms first', (tester) async {
    await pumpRooms(tester);
    await tester.tap(find.text('Devices').first);
    await settle(tester);
    expect(roomOrder(tester).first, 'SCI 101');
    // Again: reversed, rooms with no devices first.
    await tester.tap(find.text('Devices').first);
    await settle(tester);
    expect(roomOrder(tester).last, 'SCI 101');
  });

  testRooms('filters by building, state and priority, and searches', (
    tester,
  ) async {
    final r = await pumpRooms(tester);

    await chooseFilter(tester, 'Building', 'SCI (Science Hall)');
    expect(roomOrder(tester), [for (var n = 101; n <= 106; n++) 'SCI $n']);
    expect(find.text('6 of 12 rooms shown'), findsOneWidget);

    await tester.tap(find.text('Clear filters'));
    await settle(tester);
    expect(roomOrder(tester), hasLength(12));

    await chooseFilter(tester, 'Device state', 'Some devices offline');
    expect(roomOrder(tester), ['SCI 101']);
    await tester.tap(find.text('Clear filters'));
    await settle(tester);

    final level = r.app.scheduleState.priorityFor('sci-101').priority.level;
    expect(level, isNotNull);
    await chooseFilter(tester, 'Priority', 'P$level');
    expect(roomOrder(tester), contains('SCI 101'));
    expect(roomOrder(tester), isNot(contains('LIB 101')));
    await tester.tap(find.text('Clear filters'));
    await settle(tester);

    await tester.enterText(
      find.widgetWithText(TextField, 'Search rooms'),
      'lib 10',
    );
    await settle(tester);
    expect(roomOrder(tester), [for (var n = 101; n <= 106; n++) 'LIB $n']);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search rooms'),
      'nowhere',
    );
    await settle(tester);
    expect(find.text('No rooms match these filters.'), findsOneWidget);
  });

  testRooms('room detail: devices, readings, priority facts, schedule and '
      'the PDU note', (tester) async {
    await pumpRooms(tester);
    await tester.tap(find.text('SCI 101').first);
    await settle(tester);
    final detail = find.byType(RoomDetail);
    expect(detail, findsOneWidget);
    Finder inDetail(Finder f) => find.descendant(of: detail, matching: f);

    expect(
      inDetail(find.textContaining("Reboot outlets from the PDU's own")),
      findsOneWidget,
    );
    expect(inDetail(find.text('SCI 101 Projector')), findsOneWidget);
    expect(inDetail(find.textContaining('GVE (test): Offline')), findsWidgets);
    expect(inDetail(find.text('In session until 10:50')), findsOneWidget);
    expect(inDetail(find.text('Booking 09:30 to 10:50')), findsOneWidget);
    expect(inDetail(find.text('Event type: Lecture')), findsOneWidget);
    expect(inDetail(find.text('Expected headcount: 40')), findsOneWidget);
    // Today's schedule table: times, event type and headcount only.
    await reveal(tester, inDetail(find.text('Headcount')), inside: RoomDetail);
    expect(inDetail(find.text('09:30')), findsOneWidget);
    expect(inDetail(find.text('10:50')), findsOneWidget);
    expect(inDetail(find.text('Lecture')), findsOneWidget);
    expect(inDetail(find.text('40')), findsOneWidget);

    // A room without a PDU has no note.
    await tester.tap(find.text('LIB 102').first);
    await settle(tester);
    expect(
      find.descendant(
        of: find.byType(RoomDetail),
        matching: find.textContaining('PDU'),
      ),
      findsWidgets, // the "Switched PDU: No" fact
    );
    expect(
      find.textContaining("Reboot outlets from the PDU's own"),
      findsNothing,
    );
  });

  testRooms('editing a room saves it through the configuration', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    await tester.tap(find.text('LIB 102').first);
    await settle(tester);
    await tester.tap(find.text('Edit room'));
    await settle(tester);
    expect(find.byType(EditRoomDialog), findsOneWidget);
    // Focus starts in the first field.
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(
      focused
          ?.findAncestorWidgetOfExactType<TextField>()
          ?.decoration
          ?.labelText,
      'Display name',
    );

    Finder field(String label) => find.widgetWithText(TextField, label);
    await tester.enterText(field('Display name'), 'Reading Room');
    await tester.enterText(field('Aliases'), 'Library 102, LIB-102');
    await tester.enterText(field('Weight'), 'abc');
    await tester.tap(find.text('Save room'));
    await settle(tester);
    // The error is next to the field and the dialog stays open.
    expect(
      find.text('Enter a number more than zero, such as 1 or 1.5.'),
      findsOneWidget,
    );
    expect(r.app.configState.config.roomById('lib-102')!.displayName, isNull);

    await tester.enterText(field('Weight'), '2');
    await tester.tap(
      find.descendant(
        of: find.byType(EditRoomDialog),
        matching: find.text('Not pinned'),
      ),
    );
    await settle(tester);
    await tester.tap(find.text('P2').last);
    await settle(tester);
    await tester.tap(find.text('Has a switched PDU'));
    await tester.enterText(field('Notes'), 'Spare HDMI in the lectern.');
    await tester.tap(find.text('Save room'));
    await drain(tester);
    await settle(tester);
    expect(find.byType(EditRoomDialog), findsNothing);

    final room = r.app.configState.config.roomById('lib-102')!;
    expect(room.displayName, 'Reading Room');
    expect(room.aliases, ['Library 102', 'LIB-102']);
    expect(room.weight, 2);
    expect(room.pinnedPriority, 2);
    expect(room.hasSwitchedPdu, isTrue);
    expect(room.notes, 'Spare HDMI in the lectern.');
    final saved = (await r.app.store.loadConfig())!.roomById('lib-102')!;
    expect(saved.displayName, 'Reading Room');
    expect(saved.pinnedPriority, 2);
    expect(
      tester.takeAnnouncements().map((a) => a.message),
      contains('Room saved'),
    );

    // The detail shows the new values and the PDU note.
    expect(find.text('LIB 102, Reading Room'), findsWidgets);
    expect(find.textContaining("Reboot outlets from the PDU's own"), findsOne);
  });

  testRooms('Escape closes the edit dialog without saving', (tester) async {
    final r = await pumpRooms(tester);
    await tester.tap(find.text('LIB 103').first);
    await settle(tester);
    await tester.tap(find.text('Edit room'));
    await settle(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Display name'),
      'Not saved',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(EditRoomDialog), findsNothing);
    expect(r.app.configState.config.roomById('lib-103')!.displayName, isNull);
  });
}

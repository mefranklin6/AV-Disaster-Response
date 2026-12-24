// The Review queue: matching and duplicate items with their facts, single
// actions, and bulk actions over a multi-selection.

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/ui/screens/rooms/room_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'rooms_harness.dart';

Device deviceNamed(AppServices app, String name) =>
    app.status.devices.firstWhere((d) => d.displayName == name);

Future<void> tapText(WidgetTester tester, String text) async {
  final f = find.text(text);
  await revealInQueue(tester, f);
  await tester.tap(f.first);
  await drain(tester);
  await settle(tester);
}

/// Taps the button whose accessible name is [label].
Future<void> tapLabel(WidgetTester tester, String label) async {
  final f = find.bySemanticsLabel(label);
  await revealInQueue(tester, f);
  await tester.tap(f.first);
  await drain(tester);
  await settle(tester);
}

Future<void> confirm(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).last);
  await drain(tester);
  await settle(tester);
}

void main() {
  testRooms('lists matching and duplicate items with their facts', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    final status = r.app.status;
    expect(status.dedupeReview, isNotEmpty);
    expect(status.matchReview, isNotEmpty);
    await openTab(tester, 'Review queue');
    expect(find.text('${status.reviewCount} items to review'), findsOneWidget);

    // A device with no room, a schedule location and a weak match, then
    // an IP-only duplicate with both source records. Each is found in turn
    // because the queue builds lazily.
    for (final f in [
      find.text('No room matched'),
      find.text('Low-confidence match'),
      find.text('Annex Display'),
      find.text('Old Gym 2'),
      find.text('Sciense Hall 104'),
      find.textContaining('Schedule location, used by 1 booking today'),
      find.text('Possible duplicate: IP address 10.40.11.101'),
      find.textContaining('NetDisco (test): host-a, IP 10.40.11.101'),
      find.textContaining('GVE (test): SCI 101 Projector, IP 10.40.11.101'),
    ]) {
      await revealInQueue(tester, f);
      expect(f, findsWidgets);
    }
  });

  testRooms('bulk: select all duplicates and link them', (tester) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Review queue');
    await chooseFilter(tester, 'Kind', 'Possible duplicate');
    final count = r.app.status.dedupeReview.length;
    expect(count, greaterThanOrEqualTo(2));
    await tapText(tester, 'Select all $count shown');
    expect(find.text('$count selected'), findsOneWidget);
    await tapText(tester, 'Link as same device ($count)');
    // More than one item asks first.
    expect(find.text('Link as same device $count items?'), findsOneWidget);
    await confirm(tester, 'Link as same device $count items');

    expect(r.app.status.dedupeReview, isEmpty);
    final projector = deviceNamed(r.app, 'SCI 101 Projector');
    expect(projector.sourceIds, containsAll(['gve', 'nd']));
    await revealInQueue(
      tester,
      find.text('Link as same device: $count items done.'),
    );
    expect(
      find.text('Link as same device: $count items done.'),
      findsOneWidget,
    );
    await revealInQueue(tester, find.text('0 selected'));
    expect(find.text('0 selected'), findsOneWidget);
    // The links are saved as review decisions.
    final saved = await r.app.store.loadDecisions();
    expect(saved.links, hasLength(count));
  });

  testRooms('bulk: keep duplicates separate', (tester) async {
    final r = await pumpRooms(tester);
    final devicesBefore = r.app.status.devices.length;
    await openTab(tester, 'Review queue');
    await chooseFilter(tester, 'Kind', 'Possible duplicate');
    final count = r.app.status.dedupeReview.length;
    await tapText(tester, 'Select all $count shown');
    await tapText(tester, 'Keep separate ($count)');
    await confirm(tester, 'Keep separate $count items');
    expect(r.app.status.dedupeReview, isEmpty);
    expect(r.app.status.devices, hasLength(devicesBefore));
    final saved = await r.app.store.loadDecisions();
    expect(saved.splits, hasLength(count));
  });

  testRooms('bulk: dismiss everything selected', (tester) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Review queue');
    final count = r.app.status.reviewCount;
    await tapText(tester, 'Select all $count shown');
    await tapText(tester, 'Dismiss ($count)');
    await confirm(tester, 'Dismiss $count items');
    expect(r.app.status.reviewCount, 0);
    await revealInQueue(tester, find.text('Nothing to review'));
    expect(find.text('Nothing to review'), findsOneWidget);
    expect(find.text('Review queue (0)'), findsOneWidget);
  });

  testRooms('bulk: assign to the suggested room', (tester) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Review queue');
    await chooseFilter(tester, 'Kind', 'Low-confidence match');
    final weak = [
      for (final i in r.app.status.matchReview)
        if (i.reason == ReviewReason.lowConfidence) i,
    ];
    expect(weak, hasLength(2));
    await tapText(tester, 'Select all 2 shown');
    await tapText(tester, 'Assign to suggested room (2)');
    await confirm(tester, 'Assign to suggested room 2 items');

    // The device goes to the suggested room; the schedule location becomes
    // an alias of its room.
    final device = deviceNamed(r.app, 'Hall Projector');
    expect(device.roomId, 'sci-105');
    expect(device.manualRoomAssignment, isTrue);
    expect(
      r.app.configState.config.roomById('sci-104')!.aliases,
      contains('Sciense Hall 104'),
    );
    expect(
      r.app.status.matchReview.where(
        (i) => i.reason == ReviewReason.lowConfidence,
      ),
      isEmpty,
    );
  });

  testRooms('pick a room for a schedule location adds an alias', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Review queue');
    await tapLabel(tester, 'Pick a room for Old Gym 2');
    expect(find.byType(RoomPickerDialog), findsOneWidget);
    // Schedule locations need a room, so no "building only" choices.
    expect(find.textContaining('building only'), findsNothing);
    await tester.enterText(
      find.descendant(
        of: find.byType(RoomPickerDialog),
        matching: find.byType(TextField),
      ),
      'lib 106',
    );
    await settle(tester);
    await tester.tap(
      find.descendant(
        of: find.byType(RoomPickerDialog),
        matching: find.text('LIB 106'),
      ),
    );
    await drain(tester);
    await settle(tester);
    expect(
      r.app.configState.config.roomById('lib-106')!.aliases,
      contains('Old Gym 2'),
    );
    await revealInQueue(
      tester,
      find.text('"Old Gym 2" added as an alias of LIB 106.'),
    );
    expect(
      find.text('"Old Gym 2" added as an alias of LIB 106.'),
      findsOneWidget,
    );
  });

  testRooms('pick a building only for a device', (tester) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Review queue');
    await tapLabel(tester, 'Pick a room for Annex Display');
    await tester.tap(find.text('SCI, building only (Science Hall)'));
    await drain(tester);
    await settle(tester);
    final device = deviceNamed(r.app, 'Annex Display');
    expect(device.buildingId, 'sci');
    expect(device.roomId, isNull);
    expect(device.manualRoomAssignment, isTrue);
  });

  testRooms('single actions: link one duplicate and dismiss one item', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Review queue');
    final before = r.app.status.dedupeReview.length;
    await tapLabel(
      tester,
      'Link Possible duplicate: IP address 10.40.11.102 as same device',
    );
    expect(r.app.status.dedupeReview, hasLength(before - 1));
    await revealInQueue(tester, find.text('Linked as one device.'));
    expect(find.text('Linked as one device.'), findsOneWidget);
    expect(deviceNamed(r.app, 'SCI 102 Projector').sourceIds, contains('nd'));

    final matches = r.app.status.matchReview.length;
    await tapLabel(tester, 'Dismiss Old Gym 2');
    expect(r.app.status.matchReview, hasLength(matches - 1));
    await revealInQueue(tester, find.text('Item dismissed.'));
    expect(find.text('Item dismissed.'), findsOneWidget);
  });
}

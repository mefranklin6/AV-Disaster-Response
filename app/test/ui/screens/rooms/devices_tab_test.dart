// The Devices tab: columns, filters, the device detail with each source's
// record and reading, manual room assignment, critical and retired.

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/ui/screens/rooms/devices_tab.dart';
import 'package:av_disaster_response/ui/screens/rooms/room_picker.dart';
import 'package:av_disaster_response/ui/screens/rooms/rooms_tab.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'rooms_harness.dart';

/// The device buttons in table order.
List<String> deviceNames(WidgetTester tester) => [
  for (final b in tester.widgetList<RowOpenButton>(
    find.descendant(
      of: find.byType(DevicesMaster),
      matching: find.byType(RowOpenButton),
    ),
  ))
    b.label,
];

Device deviceNamed(AppServices app, String name) =>
    app.status.devices.firstWhere((d) => d.displayName == name);

Future<void> openDevice(WidgetTester tester, String name) async {
  final button = find.descendant(
    of: find.byType(DevicesMaster),
    matching: find.widgetWithText(RowOpenButton, name),
  );
  await tester.ensureVisible(button);
  await tester.tap(button);
  await settle(tester);
}

Finder inDetail(Finder f) =>
    find.descendant(of: find.byType(DeviceDetail), matching: f);

Future<void> tapInDetail(WidgetTester tester, String text) async {
  final f = inDetail(find.text(text));
  await tester.ensureVisible(f);
  await tester.tap(f);
  await drain(tester);
  await settle(tester);
}

void main() {
  testRooms('the table lists every tracked device with its columns', (
    tester,
  ) async {
    await pumpRooms(tester);
    await openTab(tester, 'Devices');
    for (final header in [
      'Name',
      'Type',
      'Room',
      'State',
      'Sources',
      'IP address',
      'MAC address',
      'MAC vendor',
    ]) {
      expect(find.text(header), findsWidgets, reason: header);
    }
    expect(
      deviceNames(tester),
      containsAll(['SCI 101 Projector', 'LIB 103 Projector', 'Annex Display']),
    );
    // Sorted by name.
    final names = deviceNames(tester);
    expect(
      names,
      [...names]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase())),
    );
    expect(find.text('00:05:A6:00:01:01'), findsOneWidget);
    expect(find.text('10.40.12.103'), findsOneWidget);
    expect(find.text('SCI 101'), findsWidgets);
    expect(find.text('Unassigned'), findsWidgets);
  });

  testRooms('filters by state, source, building and no room', (tester) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Devices');

    await chooseFilter(tester, 'State', 'Offline');
    expect(deviceNames(tester), ['SCI 101 Projector']);
    await tester.tap(find.text('Clear filters'));
    await settle(tester);

    await chooseFilter(tester, 'Source', 'NetDisco (test)');
    final fromNetdisco = [
      for (final d in r.app.status.activeDevices)
        if (d.sourceIds.contains('nd')) d.displayName,
    ];
    expect(fromNetdisco, isNotEmpty);
    expect(deviceNames(tester).toSet(), fromNetdisco.toSet());
    await tester.tap(find.text('Clear filters'));
    await settle(tester);

    await chooseFilter(tester, 'Building', 'LIB (Library)');
    expect(deviceNames(tester), ['LIB 103 Projector']);
    await tester.tap(find.text('Clear filters'));
    await settle(tester);

    await tester.tap(find.text('No room only'));
    await settle(tester);
    final noRoom = [
      for (final d in r.app.status.activeDevices)
        if (d.roomId == null) d.displayName,
    ];
    expect(noRoom, contains('Annex Display'));
    expect(deviceNames(tester).toSet(), noRoom.toSet());

    await tester.tap(find.text('Clear filters'));
    await settle(tester);
    await tester.enterText(
      find.widgetWithText(TextField, 'Search devices'),
      '10.40.12',
    );
    await settle(tester);
    expect(deviceNames(tester), ['LIB 103 Projector']);
  });

  testRooms('device detail shows each source record and its reading', (
    tester,
  ) async {
    await pumpRooms(tester);
    await openTab(tester, 'Devices');
    await openDevice(tester, 'SCI 101 Projector');
    expect(find.byType(DeviceDetail), findsOneWidget);
    expect(inDetail(find.text('GVE (test)')), findsOneWidget);
    expect(inDetail(find.text('Read at 09:59:30')), findsWidgets);
    expect(inDetail(find.text('No response')), findsWidgets);
    expect(inDetail(find.text('PJ-100')), findsWidgets);
    expect(inDetail(find.text('SCI 101')), findsWidgets);
    expect(inDetail(find.text('The room comes from room matching.')), findsOne);
  });

  testRooms('manual room assignment and clearing it', (tester) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Devices');
    await openDevice(tester, 'Annex Display');
    expect(deviceNamed(r.app, 'Annex Display').roomId, isNull);

    await tapInDetail(tester, 'Assign room');
    expect(find.byType(RoomPickerDialog), findsOneWidget);
    // Focus starts in the search field.
    expect(
      FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<TextField>()
          ?.decoration
          ?.labelText,
      'Search rooms',
    );
    await tester.enterText(
      find.descendant(
        of: find.byType(RoomPickerDialog),
        matching: find.byType(TextField),
      ),
      'lib 105',
    );
    await settle(tester);
    expect(find.text('1 match.'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(RoomPickerDialog),
        matching: find.text('LIB 105'),
      ),
    );
    await drain(tester);
    await settle(tester);

    var device = deviceNamed(r.app, 'Annex Display');
    expect(device.roomId, 'lib-105');
    expect(device.buildingId, 'lib');
    expect(device.manualRoomAssignment, isTrue);
    await reveal(
      tester,
      inDetail(find.text('Room set by hand')),
      inside: DeviceDetail,
    );
    expect(inDetail(find.text('Room set by hand')), findsOneWidget);
    await reveal(
      tester,
      inDetail(find.text('Assigned to LIB 105.')),
      inside: DeviceDetail,
    );
    expect(inDetail(find.text('Assigned to LIB 105.')), findsOneWidget);

    await tapInDetail(tester, 'Clear manual assignment');
    device = deviceNamed(r.app, 'Annex Display');
    expect(device.manualRoomAssignment, isFalse);
    expect(device.roomId, isNull);
    tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(DeviceDetail),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position
        .jumpTo(0);
    await settle(tester);
    expect(inDetail(find.text('Room set by hand')), findsNothing);
    expect(inDetail(find.text('Unassigned')), findsOneWidget);
  });

  testRooms('the room picker closes with Escape and changes nothing', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Devices');
    await openDevice(tester, 'Annex Display');
    await tapInDetail(tester, 'Assign room');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await settle(tester);
    expect(find.byType(RoomPickerDialog), findsNothing);
    expect(deviceNamed(r.app, 'Annex Display').manualRoomAssignment, isFalse);
  });

  testRooms('mark critical, retire and restore', (tester) async {
    final r = await pumpRooms(tester);
    await openTab(tester, 'Devices');
    await openDevice(tester, 'LIB 103 Projector');

    await tapInDetail(tester, 'Critical device');
    expect(deviceNamed(r.app, 'LIB 103 Projector').critical, isTrue);
    await reveal(tester, inDetail(find.text('Critical')), inside: DeviceDetail);
    expect(inDetail(find.text('Critical')), findsOneWidget);

    await tapInDetail(tester, 'Retire device');
    // A confirmation first.
    expect(find.text('Retire LIB 103 Projector?'), findsOneWidget);
    await tester.tap(find.text('Retire device').last);
    await drain(tester);
    await settle(tester);
    expect(deviceNamed(r.app, 'LIB 103 Projector').retired, isTrue);
    expect(deviceNames(tester), isNot(contains('LIB 103 Projector')));
    await reveal(tester, inDetail(find.text('Retired')), inside: DeviceDetail);
    expect(inDetail(find.text('Retired')), findsOneWidget);

    await tapInDetail(tester, 'Restore device');
    expect(deviceNamed(r.app, 'LIB 103 Projector').retired, isFalse);
    expect(deviceNames(tester), contains('LIB 103 Projector'));
  });

  testRooms('"Show room" opens the room on the Rooms tab', (tester) async {
    await pumpRooms(tester);
    await openTab(tester, 'Devices');
    await openDevice(tester, 'SCI 101 Projector');
    await tapInDetail(tester, 'Show room');
    expect(find.byType(RoomDetail), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(RoomDetail),
        matching: find.text('SCI 101 Projector'),
      ),
      findsOneWidget,
    );
  });
}

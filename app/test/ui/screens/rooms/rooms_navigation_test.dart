// Other pages ask for a room, a device, a building's rooms or the review
// queue with ShellNavigation.goTo.

import 'package:av_disaster_response/ui/screens/rooms/devices_tab.dart';
import 'package:av_disaster_response/ui/screens/rooms/review_tab.dart';
import 'package:av_disaster_response/ui/screens/rooms/rooms_tab.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:flutter_test/flutter_test.dart';

import 'rooms_harness.dart';

void main() {
  testRooms('a request for a device opens it on the Devices tab', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    final device = r.app.status.devices.firstWhere(
      (d) => d.displayName == 'LIB 103 Projector',
    );
    r.navigation.goTo(AppDestination.rooms, deviceId: device.id);
    await settle(tester);
    expect(find.byType(DeviceDetail), findsOneWidget);
    expect(r.navigation.target, isNull);
  });

  testRooms('a request for a room opens it', (tester) async {
    final r = await pumpRooms(tester);
    r.navigation.goTo(AppDestination.status);
    await settle(tester);
    r.navigation.goTo(AppDestination.rooms, roomId: 'sci-101');
    await settle(tester);
    expect(find.byType(RoomDetail), findsOneWidget);
    expect(find.textContaining("Reboot outlets from the PDU's own"), findsOne);
  });

  testRooms("a request for a building filters to its rooms", (tester) async {
    final r = await pumpRooms(tester);
    r.navigation.goTo(AppDestination.rooms, buildingId: 'lib');
    await settle(tester);
    expect(find.text('6 of 12 rooms shown'), findsOneWidget);
    expect(find.text('LIB (Library)'), findsOneWidget);
  });

  testRooms('a request for the review section opens the Review queue tab', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    r.navigation.goTo(AppDestination.status);
    await settle(tester);
    expect(find.byType(ReviewQueue), findsNothing);
    tester.takeAnnouncements();

    r.navigation.goTo(AppDestination.rooms, section: NavigationSection.review);
    await settle(tester);
    // Past the tab animation.
    await settle(tester);
    expect(find.byType(ReviewQueue), findsOneWidget);
    expect(r.navigation.target, isNull, reason: 'the request is taken');
    final count = r.app.status.reviewCount;
    expect(
      tester.takeAnnouncements().map((a) => a.message),
      contains('Showing the review queue, $count items'),
    );
    // Focus stays on the page heading, where the shell put it.
    expect(
      r.navigation.headingFocusNode(AppDestination.rooms).hasPrimaryFocus,
      isTrue,
    );

    // The other requests still work after it.
    r.navigation.goTo(AppDestination.rooms, buildingId: 'lib');
    await settle(tester);
    await settle(tester);
    expect(find.byType(ReviewQueue), findsNothing);
    expect(find.text('6 of 12 rooms shown'), findsOneWidget);
  });

  testRooms('a request for the review section shows the whole queue', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    // The commander left the queue filtered.
    await openTab(tester, 'Review queue');
    await chooseFilter(tester, 'Kind', 'Possible duplicate');
    final count = r.app.status.reviewCount;
    expect(r.app.status.dedupeReview.length, lessThan(count));
    expect(find.text('$count items to review'), findsNothing);
    await openTab(tester, 'Rooms');

    r.navigation.goTo(AppDestination.status);
    await settle(tester);
    tester.takeAnnouncements();
    r.navigation.goTo(AppDestination.rooms, section: NavigationSection.review);
    await settle(tester);
    await settle(tester);
    expect(find.byType(ReviewQueue), findsOneWidget);
    // What is shown matches what is announced.
    expect(find.text('$count items to review'), findsOneWidget);
    expect(
      tester.takeAnnouncements().map((a) => a.message),
      contains('Showing the review queue, $count items'),
    );
  });

  testRooms('a section the page does not know leaves the tab alone', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    r.navigation.goTo(AppDestination.rooms, section: 'no-such-section');
    await settle(tester);
    expect(find.byType(ReviewQueue), findsNothing);
    expect(find.byType(RoomsMaster), findsOneWidget);
    expect(r.navigation.target, isNull);
  });
}

// Regressions found in review: a bulk action that outlives a tab change,
// search results spoken once typing pauses, focus and scroll kept when a
// detail closes in the single-pane layout, and source fields that could
// hold credentials.

import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/rooms/devices_tab.dart';
import 'package:av_disaster_response/ui/screens/rooms/review_actions.dart';
import 'package:av_disaster_response/ui/screens/rooms/room_picker.dart';
import 'package:av_disaster_response/ui/screens/rooms/rooms_tab.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'rooms_harness.dart';

/// Holds every bulk link until [gate] completes, then hands it on.
class GatedActions implements ReviewActions {
  GatedActions(this.inner);

  final ReviewActions inner;
  final Completer<void> gate = Completer<void>();
  int bulkCalls = 0;

  @override
  Future<BulkOutcome> linkAll(
    List<DedupeReviewItem> items, {
    BulkProgress? onProgress,
  }) async {
    bulkCalls++;
    onProgress?.call(0, items.length);
    await gate.future;
    return inner.linkAll(items, onProgress: onProgress);
  }

  @override
  Future<void> assign(MatchReviewItem item, RoomChoice choice) =>
      inner.assign(item, choice);

  @override
  Future<BulkOutcome> assignSuggested(
    List<MatchReviewItem> items, {
    BulkProgress? onProgress,
  }) => inner.assignSuggested(items, onProgress: onProgress);

  @override
  Future<void> dismiss(String reviewId) => inner.dismiss(reviewId);

  @override
  Future<BulkOutcome> dismissAll(
    List<String> reviewIds, {
    BulkProgress? onProgress,
  }) => inner.dismissAll(reviewIds, onProgress: onProgress);

  @override
  Future<BulkOutcome> keepAllSeparate(
    List<DedupeReviewItem> items, {
    BulkProgress? onProgress,
  }) => inner.keepAllSeparate(items, onProgress: onProgress);

  @override
  Future<void> keepSeparate(DedupeReviewItem item) => inner.keepSeparate(item);

  @override
  Future<void> link(DedupeReviewItem item) => inner.link(item);
}

Future<void> tapInQueue(WidgetTester tester, String text) async {
  final f = find.text(text);
  await revealInQueue(tester, f);
  await tester.tap(f.first);
  await settle(tester);
}

void main() {
  testRooms('a bulk action keeps its progress across a tab change and '
      'blocks a second one', (tester) async {
    late GatedActions actions;
    final r = await pumpRoomsScreen(
      tester,
      reviewActions: (app) => actions = GatedActions(
        StateReviewActions(status: app.status, config: app.configState),
      ),
    );
    await openTab(tester, 'Review queue');
    await chooseFilter(tester, 'Kind', 'Possible duplicate');
    final count = r.app.status.dedupeReview.length;
    await tapInQueue(tester, 'Select all $count shown');
    await tapInQueue(tester, 'Link as same device ($count)');
    await tester.tap(find.text('Link as same device $count items').last);
    await settle(tester);
    expect(find.text('Working on $count items…'), findsOneWidget);

    // Away and back while it runs: the progress is still there and the
    // bulk buttons stay off.
    await openTab(tester, 'Devices');
    await openTab(tester, 'Review queue');
    await revealInQueue(tester, find.text('Working on $count items…'));
    expect(find.text('Working on $count items…'), findsOneWidget);
    final again = find.widgetWithText(
      FilledButton,
      'Link as same device ($count)',
    );
    await revealInQueue(tester, again);
    expect(tester.widget<FilledButton>(again).onPressed, isNull);
    expect(actions.bulkCalls, 1);

    actions.gate.complete();
    await drain(tester);
    await settle(tester);
    expect(r.app.status.dedupeReview, isEmpty);
    final done = find.text('Link as same device: $count items done.');
    await revealInQueue(tester, done);
    expect(done, findsOneWidget);
    expect(
      tester.takeAnnouncements().map((a) => a.message),
      contains('Link as same device: $count items done.'),
    );
  });

  testRooms('under reduced motion the waiting bar is still and not read '
      'as 0%', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final semantics = tester.ensureSemantics();
    late GatedActions actions;
    final r = await pumpRoomsScreen(
      tester,
      reviewActions: (app) => actions = GatedActions(
        StateReviewActions(status: app.status, config: app.configState),
      ),
    );
    await openTab(tester, 'Review queue');
    await chooseFilter(tester, 'Kind', 'Possible duplicate');
    final count = r.app.status.dedupeReview.length;
    await tapInQueue(tester, 'Select all $count shown');
    await tapInQueue(tester, 'Link as same device ($count)');
    await tester.tap(find.text('Link as same device $count items').last);
    await settle(tester);
    await revealInQueue(tester, find.text('Working on $count items…'));

    final bar = find.byType(LinearProgressIndicator);
    expect(bar, findsOneWidget);
    expect(tester.widget<LinearProgressIndicator>(bar).value, 0);
    // The words say the work is under way; the still bar adds nothing a
    // screen reader should hear.
    final node = tester.getSemantics(bar);
    expect(node.value, isNot(contains('%')));
    expect(node.label, isNot(contains('Progress')));

    actions.gate.complete();
    await drain(tester);
    await settle(tester);
    expect(r.app.status.dedupeReview, isEmpty);
    semantics.dispose();
  });

  testRooms('a search speaks its result count once typing pauses', (
    tester,
  ) async {
    await pumpRooms(tester);
    tester.takeAnnouncements();
    final search = find.widgetWithText(TextField, 'Search rooms');
    await tester.enterText(search, 'l');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.enterText(search, 'lib');
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeAnnouncements(), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeAnnouncements().map((a) => a.message), ['6 rooms shown']);

    // The drop-downs speak at once and do not add a second message.
    await chooseFilter(tester, 'Building', 'SCI (Science Hall)');
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeAnnouncements().map((a) => a.message), ['0 rooms shown']);
  });

  testRooms('closing a detail in the single-pane layout returns focus to '
      'its row, scrolled into view', (tester) async {
    await pumpRooms(tester, size: const Size(800, 600));
    final row = find.widgetWithText(RowOpenButton, 'SCI 105');
    await reveal(tester, row, inside: RoomsMaster);
    final list = find
        .descendant(
          of: find.byType(RoomsMaster),
          matching: find.byType(Scrollable),
        )
        .first;
    final offset = tester.state<ScrollableState>(list).position.pixels;
    expect(offset, greaterThan(0));
    await tester.tap(row);
    await settle(tester);
    expect(find.byType(RoomDetail), findsOneWidget);
    expect(find.byType(RoomsMaster), findsNothing);

    await tester.tap(find.text('Back to rooms'));
    await settle(tester);
    expect(find.byType(RoomsMaster), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'room sci-105');
    final viewport = tester.getRect(list);
    final button = tester.getRect(row);
    expect(
      viewport.top <= button.top && button.bottom <= viewport.bottom,
      isTrue,
      reason: 'row $button outside list $viewport',
    );
  });

  testRooms('a list keeps its scroll position across tab changes', (
    tester,
  ) async {
    await pumpRooms(tester, size: const Size(800, 600));
    await reveal(
      tester,
      find.widgetWithText(RowOpenButton, 'SCI 106'),
      inside: RoomsMaster,
    );
    double offset() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(RoomsMaster),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position
        .pixels;
    final before = offset();
    expect(before, greaterThan(0));
    await openTab(tester, 'Devices');
    await openTab(tester, 'Rooms');
    expect(offset(), before);
  });

  test('source fields that could hold a credential are recognised', () {
    for (final key in [
      'password',
      'apiKey',
      'api_key',
      'sessionCookie',
      'authToken',
      'clientSecret',
    ]) {
      expect(isSecretLikeKey(key), isTrue, reason: key);
    }
    for (final key in [
      'lampHours',
      'gveRole',
      'switchIp',
      'vlan',
      'contract',
      'clientVersion',
      'lastSeen',
    ]) {
      expect(isSecretLikeKey(key), isFalse, reason: key);
    }
    expect(extraLabel('vlan'), 'VLAN');
    expect(extraLabel('switchIp'), 'Switch IP');
  });
}

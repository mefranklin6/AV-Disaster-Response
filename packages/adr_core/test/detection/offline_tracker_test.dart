import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'detection_fixtures.dart';

Map<String, FusedStatus> one(String id, DeviceState state, DateTime since) => {
  id: FusedStatus(deviceId: id, state: state, since: since),
};

void main() {
  group('OfflineTracker', () {
    test('records when an online device goes offline', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.online, at(0)), at(0));
      tracker.record(one('a', DeviceState.offline, at(1)), at(1));
      final r = tracker['a']!;
      expect(r.isOffline, isTrue);
      expect(r.wasOnlineBefore, isTrue);
      expect(r.offlineSince, at(1));
      expect(tracker.newlyOfflineSince(at(0)), {'a'});
    });

    test('a device first seen offline was not online before', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.offline, at(-60)), at(0));
      expect(tracker['a']!.wasOnlineBefore, isFalse);
      expect(tracker['a']!.offlineSince, at(-60));
      expect(tracker.newlyOfflineSince(at(-120)), isEmpty);
      expect(tracker['a']!.offlineWhenFirstKnown, isTrue);
      expect(tracker.offlineSinceFirstKnown(), {'a'});
    });

    test(
      'offline since first known lasts until the device is seen working',
      () {
        final tracker = OfflineTracker();
        tracker.record(one('a', DeviceState.unknown, at(0)), at(0));
        tracker.record(one('a', DeviceState.offline, at(1)), at(1));
        tracker.record(one('a', DeviceState.unknown, at(2)), at(2));
        expect(
          tracker.offlineSinceFirstKnown(),
          isEmpty,
          reason: 'unknown now',
        );
        tracker.record(one('a', DeviceState.offline, at(3)), at(3));
        expect(tracker.offlineSinceFirstKnown(), {'a'}, reason: 'same episode');
        tracker.record(one('a', DeviceState.degraded, at(4)), at(4));
        tracker.record(one('a', DeviceState.offline, at(5)), at(5));
        expect(tracker['a']!.offlineWhenFirstKnown, isFalse);
        expect(tracker['a']!.wasOnlineBefore, isFalse);
        expect(tracker.offlineSinceFirstKnown(), isEmpty);
      },
    );

    test('records survive JSON, and restore keeps newer knowledge', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.online, at(0)), at(0));
      tracker.record(one('a', DeviceState.offline, at(1)), at(1));
      tracker.record(one('b', DeviceState.offline, at(1)), at(1));
      final saved = [
        for (final r in tracker.records.values)
          OfflineRecord.fromJson(r.toJson()),
      ];
      final a = saved.firstWhere((r) => r.deviceId == 'a');
      expect(a.wasOnlineBefore, isTrue);
      expect(a.offlineSince, at(1));
      expect(a.lastKnownState, DeviceState.offline);
      expect(
        saved.firstWhere((r) => r.deviceId == 'b').offlineWhenFirstKnown,
        isTrue,
      );

      final next = OfflineTracker()
        ..record(one('b', DeviceState.online, at(2)), at(2))
        ..restore(saved, now: at(3));
      expect(next.newlyOfflineSince(at(0)), {'a'});
      expect(next['b']!.state, DeviceState.online, reason: 'newer kept');
      next.restore(saved, now: at(60 * 24));
      expect(next['a'], isNull, reason: 'older than the retention');
    });

    test('unknown is never offline', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.online, at(0)), at(0));
      tracker.record(one('a', DeviceState.unknown, at(1)), at(1));
      expect(tracker['a']!.isOffline, isFalse);
      expect(tracker['a']!.offlineSince, isNull);
      expect(tracker['a']!.lastKnownState, DeviceState.online);
      tracker.record(one('a', DeviceState.online, at(2)), at(2));
      expect(tracker.newlyOfflineSince(at(-10)), isEmpty);
    });

    test('online, unknown, offline counts as online before', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.online, at(0)), at(0));
      tracker.record(one('a', DeviceState.unknown, at(1)), at(1));
      tracker.record(one('a', DeviceState.offline, at(2)), at(2));
      expect(tracker['a']!.wasOnlineBefore, isTrue);
      expect(tracker['a']!.offlineSince, at(2));
    });

    test('an unknown gap does not start a new offline episode', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.online, at(0)), at(0));
      tracker.record(one('a', DeviceState.offline, at(1)), at(1));
      tracker.record(one('a', DeviceState.unknown, at(5)), at(5));
      tracker.record(one('a', DeviceState.offline, at(6)), at(6));
      expect(tracker['a']!.offlineSince, at(1));
      expect(tracker['a']!.wasOnlineBefore, isTrue);
    });

    test('a degraded device going offline was not online before', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.degraded, at(0)), at(0));
      tracker.record(one('a', DeviceState.offline, at(1)), at(1));
      expect(tracker['a']!.wasOnlineBefore, isFalse);
    });

    test('offline time is clamped between the last known reading and now', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.online, at(5)), at(5));
      // Fusion claims an earlier start than the last online reading.
      tracker.record(one('a', DeviceState.offline, at(0)), at(6));
      expect(tracker['a']!.offlineSince, at(5));
      // A future `since` is clamped to the poll time.
      tracker.record(one('b', DeviceState.offline, at(99)), at(6));
      expect(tracker['b']!.offlineSince, at(6));
    });

    test('coming back online ends the episode', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.online, at(0)), at(0));
      tracker.record(one('a', DeviceState.offline, at(1)), at(1));
      tracker.record(one('a', DeviceState.online, at(2)), at(2));
      expect(tracker['a']!.offlineSince, isNull);
      tracker.record(one('a', DeviceState.offline, at(3)), at(3));
      expect(tracker['a']!.offlineSince, at(3));
    });

    test('ignores out-of-order maps', () {
      final tracker = OfflineTracker();
      tracker.record(one('a', DeviceState.online, at(5)), at(5));
      tracker.record(one('a', DeviceState.offline, at(1)), at(1));
      expect(tracker['a']!.state, DeviceState.online);
    });

    test('prunes devices missing for longer than the retention', () {
      final tracker = OfflineTracker(retention: const Duration(minutes: 30));
      tracker.record(one('a', DeviceState.online, at(0)), at(0));
      tracker.record(one('b', DeviceState.online, at(20)), at(20));
      expect(tracker.records.keys, containsAll(['a', 'b']));
      tracker.record(one('b', DeviceState.online, at(31)), at(31));
      expect(tracker.records.keys, ['b']);
    });
  });
}

import 'package:mock_servers/mock_servers.dart';
import 'package:test/test.dart';

/// [t] without its milliseconds and microseconds.
DateTime _toSecond(DateTime t) =>
    DateTime(t.year, t.month, t.day, t.hour, t.minute, t.second);

void main() {
  group('defaultStartFor', () {
    test('a manual clock starts at the fixed default', () {
      expect(defaultStartFor(SimClockMode.manual), defaultSimStart);
      expect(
        defaultStartFor(SimClockMode.manual, now: () => DateTime(2031, 5, 6)),
        defaultSimStart,
      );
    });

    test('a real clock starts now, to the second', () {
      final start = defaultStartFor(
        SimClockMode.real,
        now: () => DateTime(2027, 3, 4, 9, 15, 30, 123, 456),
      );
      expect(start, DateTime(2027, 3, 4, 9, 15, 30));
      expect(start.isUtc, isFalse, reason: 'schedule times are local');
    });
  });

  group('startMockServers', () {
    test('a manual clock keeps the fixed default start', () async {
      final mocks = await startMockServers();
      addTearDown(mocks.close);
      expect(mocks.sim.clock.mode, SimClockMode.manual);
      expect(mocks.sim.clock.start, defaultSimStart);
    });

    test('a real clock starts at the current local time', () async {
      final before = _toSecond(DateTime.now());
      final mocks = await startMockServers(clock: SimClockMode.real);
      addTearDown(mocks.close);
      final after = DateTime.now();
      final start = mocks.sim.clock.start;
      expect(mocks.sim.clock.mode, SimClockMode.real);
      expect(start.isBefore(before), isFalse);
      expect(start.isAfter(after), isFalse);
      expect(start.millisecond, 0);
    });

    test('an explicit start wins with either clock', () async {
      final start = DateTime(2027, 9, 8, 14, 5);
      for (final mode in SimClockMode.values) {
        final mocks = await startMockServers(clock: mode, start: start);
        addTearDown(mocks.close);
        expect(mocks.sim.clock.start, start, reason: mode.name);
        // The day's schedule is laid out around the start.
        expect(
          mocks.sim.campus.schedule.any((e) => e.inSessionAt(start)),
          isTrue,
          reason: mode.name,
        );
      }
    });
  });
}

import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

final DateTime t0 = DateTime.utc(2026, 9, 1, 13, 0);
final DateTime t1 = t0.add(const Duration(minutes: 2));

FusedStatus status(String id, DeviceState state, DateTime since) =>
    FusedStatus(deviceId: id, state: state, since: since);

void main() {
  final previous = {
    'dev-a': status('dev-a', DeviceState.online, t0),
    'dev-b': status('dev-b', DeviceState.online, t0),
    'dev-gone': status('dev-gone', DeviceState.offline, t0),
  };
  final next = {
    'dev-b': status('dev-b', DeviceState.offline, t1),
    'dev-a': status('dev-a', DeviceState.online, t0),
    'dev-new': status('dev-new', DeviceState.unknown, t1),
  };

  test('diff reports changed and new devices, sorted by ID', () {
    expect(TransitionLog.diff(previous, next), [
      DeviceTransition(
        deviceId: 'dev-b',
        from: DeviceState.online,
        to: DeviceState.offline,
        at: t1,
      ),
      DeviceTransition(
        deviceId: 'dev-new',
        from: null,
        to: DeviceState.unknown,
        at: t1,
      ),
    ]);
  });

  test('diff of identical maps is empty', () {
    expect(TransitionLog.diff(next, next), isEmpty);
  });

  test('record appends, trims and filters', () {
    final t2 = t1.add(const Duration(minutes: 2));
    final later = {...next, 'dev-a': status('dev-a', DeviceState.offline, t2)};
    final log = TransitionLog(maxEntries: 2)
        .record(previous, next)
        .record(next, later);
    expect(log.entries.map((e) => e.deviceId), ['dev-new', 'dev-a']);
    expect(log.since(t2).single.deviceId, 'dev-a');
    expect(log.since(t1), hasLength(2));
    expect(log.forDevice('dev-a').single.to, DeviceState.offline);
    expect(TransitionLog(entries: log.entries, maxEntries: 0).entries, isEmpty);
  });

  test('transitions round-trip through JSON', () {
    for (final transition in TransitionLog.diff(previous, next)) {
      final decoded = DeviceTransition.fromJson(
        jsonDecode(jsonEncode(transition.toJson())),
      );
      expect(decoded, transition);
      expect(decoded.hashCode, transition.hashCode);
    }
  });
}

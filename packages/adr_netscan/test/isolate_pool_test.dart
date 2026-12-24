import 'dart:io';
import 'dart:isolate';

import 'package:adr_netscan/src/util/isolate_pool.dart';
import 'package:test/test.dart';

/// Blocks its worker for the requested milliseconds, as an FFI call would,
/// and returns the worker's isolate name.
Object? _blockingHandler(Object? request) {
  if (request == 'fail') throw StateError('handler failed');
  sleep(Duration(milliseconds: request! as int));
  return Isolate.current.debugName;
}

void main() {
  test('runs blocking work in parallel workers', () async {
    final pool = IsolatePool(_blockingHandler, size: 4, debugName: 'w');
    addTearDown(pool.close);
    final watch = Stopwatch()..start();
    final results = await Future.wait([
      for (var i = 0; i < 8; i++) pool.run(150),
    ]);
    watch.stop();
    expect(results, everyElement('w'));
    expect(pool.workerCount, lessThanOrEqualTo(4));
    // Serial would take 1,200 ms; four workers need about 300 ms plus
    // isolate start-up.
    expect(watch.elapsedMilliseconds, lessThan(1100));
  });

  test('the calling isolate keeps running while workers block', () async {
    final pool = IsolatePool(_blockingHandler, size: 1);
    addTearDown(pool.close);
    var ticks = 0;
    final job = pool.run(300);
    while (ticks < 5) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      ticks++;
    }
    expect(ticks, 5);
    await job;
  });

  test('handler errors come back as IsolatePoolException', () async {
    final pool = IsolatePool(_blockingHandler, size: 1);
    addTearDown(pool.close);
    await expectLater(pool.run('fail'), throwsA(isA<IsolatePoolException>()));
    // The worker survives.
    expect(await pool.run(1), isNotNull);
  });

  test('a closed pool refuses work', () async {
    final pool = IsolatePool(_blockingHandler, size: 1);
    await pool.run(1);
    await pool.close();
    await expectLater(pool.run(1), throwsStateError);
  });
}

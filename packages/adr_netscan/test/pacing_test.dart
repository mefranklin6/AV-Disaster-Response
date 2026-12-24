import 'dart:async';

import 'package:adr_netscan/adr_netscan.dart';
import 'package:adr_netscan/src/sweep/pacing.dart' show runBounded;
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  group('RateLimiter', () {
    test('spaces sequential events by the interval', () async {
      final time = FakeTime();
      final limiter = RateLimiter.perSecond(
        10,
        clock: time.clock,
        sleep: time.sleep,
      );
      for (var i = 0; i < 4; i++) {
        await limiter.acquire();
      }
      expect(limiter.interval, const Duration(milliseconds: 100));
      expect(time.sleeps, List.filled(3, const Duration(milliseconds: 100)));
    });

    test('gives concurrent callers distinct slots', () async {
      final time = FakeTime();
      final limiter = RateLimiter.perSecond(
        10,
        clock: time.clock,
        sleep: time.sleep,
      );
      await Future.wait([for (var i = 0; i < 4; i++) limiter.acquire()]);
      expect(time.sleeps, [
        const Duration(milliseconds: 100),
        const Duration(milliseconds: 200),
        const Duration(milliseconds: 300),
      ]);
    });

    test('does not wait after an idle gap', () async {
      final time = FakeTime();
      final limiter = RateLimiter.perSecond(
        10,
        clock: time.clock,
        sleep: time.sleep,
      );
      await limiter.acquire();
      time.advance(const Duration(seconds: 5));
      await limiter.acquire();
      expect(time.sleeps, isEmpty);
    });

    test('infinity means unlimited; NaN is refused', () {
      expect(RateLimiter.perSecond(double.infinity).interval, Duration.zero);
      expect(RateLimiter.perSecond(-5).interval, Duration.zero);
      expect(() => RateLimiter.perSecond(double.nan), throwsArgumentError);
    });

    test('zero means unlimited', () async {
      final time = FakeTime();
      final limiter = RateLimiter.perSecond(
        0,
        clock: time.clock,
        sleep: time.sleep,
      );
      for (var i = 0; i < 5; i++) {
        await limiter.acquire();
      }
      expect(time.sleeps, isEmpty);
    });
  });

  group('runBounded', () {
    test('never exceeds the concurrency and runs every item', () async {
      var running = 0;
      var peak = 0;
      final done = <int>[];
      await runBounded(List.generate(50, (i) => i), 7, (i) async {
        running++;
        peak = running > peak ? running : peak;
        await Future<void>.delayed(const Duration(milliseconds: 1));
        running--;
        done.add(i);
      });
      expect(peak, 7);
      expect(done..sort(), List.generate(50, (i) => i));
    });

    test('stops starting work when cancelled', () async {
      final token = CancelToken();
      var started = 0;
      await runBounded(List.generate(100, (i) => i), 2, (i) async {
        started++;
        if (started == 10) token.cancel();
        await Future<void>.delayed(Duration.zero);
      }, cancel: token);
      expect(started, lessThanOrEqualTo(11));
    });

    test('rethrows the first error', () async {
      await expectLater(
        runBounded([1, 2, 3], 2, (i) async {
          if (i == 2) throw StateError('boom');
        }),
        throwsStateError,
      );
    });
  });
}

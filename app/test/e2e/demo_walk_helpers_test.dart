// The helpers the demo walk relies on (demo_walk.dart). If one of them
// went quiet, the walk would pass without checking what it says it does.

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'demo_walk.dart';

void main() {
  group('findLeak', () {
    const names = ['Avery Larkspur'];

    test('finds nothing in clean text', () {
      expect(
        findLeak(
          'Science Hall: 9 of 64 devices offline. Technician 3: room 206.',
          secrets: const ['mock-gve-password'],
          personNames: names,
          eventTitles: const ['Biology 101 - Cells'],
        ),
        isNull,
      );
    });

    test('finds a secret', () {
      expect(
        findLeak('key=mock-gve-password', secrets: const ['mock-gve-password']),
        contains('secret'),
      );
    });

    test('finds a full name in any case', () {
      expect(
        findLeak('Taught by AVERY LARKSPUR', personNames: names),
        contains('person name'),
      );
    });

    test('finds a name written as an e-mail address', () {
      expect(
        findLeak(
          'mailto:avery.larkspur@mock.tallowmere.example',
          personNames: names,
        ),
        contains('person name'),
      );
    });

    test('finds a surname alone, in any case', () {
      expect(
        findLeak('Room 206 (larkspur)', personNames: names),
        contains('surname'),
      );
    });

    test('finds a first name only as a whole word', () {
      expect(
        findLeak('Call avery about 206', personNames: names),
        contains('first name'),
      );
      expect(findLeak('Bravery Hall', personNames: names), isNull);
      expect(findLeak('Averyville', personNames: names), isNull);
    });

    test('finds an event title', () {
      expect(
        findLeak(
          'Room 206: Biology 101 - Cells',
          eventTitles: const ['Biology 101 - Cells'],
        ),
        contains('event title'),
      );
    });
  });

  group('pumpUntilComplete', () {
    testWidgets('returns the value', (tester) async {
      expect(
        await pumpUntilComplete(tester, Future.value(7), what: 'a value'),
        7,
      );
    });

    testWidgets('throws the error, not hides it', (tester) async {
      await expectLater(
        pumpUntilComplete<void>(
          tester,
          Future<void>.error(StateError('shutdown failed')),
          what: 'a failure',
        ),
        throwsA(isA<StateError>()),
      );
    });

    testWidgets('waits for work that ends in the fake-async zone', (
      tester,
    ) async {
      final work = Future<int>.delayed(
        const Duration(milliseconds: 500),
        () => 3,
      );
      expect(await pumpUntilComplete(tester, work, what: 'the work'), 3);
    });
  });

  group('HeldDetectionTimer', () {
    test('holds timers of its period and runs them only when fired', () {
      final held = HeldDetectionTimer(const Duration(minutes: 1));
      var runs = 0;
      late Timer timer;
      runZoned(() {
        timer = Timer.periodic(const Duration(minutes: 1), (_) => runs++);
      }, zoneSpecification: held.zone);
      expect(held.count, 1);
      expect(timer.isActive, isTrue);
      expect(runs, 0);
      held
        ..fire()
        ..fire();
      expect(runs, 2);
      expect(timer.tick, 2);
      timer.cancel();
      held.fire();
      expect(runs, 2, reason: 'a cancelled timer stays quiet');
    });

    test('leaves timers of other periods alone', () async {
      final held = HeldDetectionTimer(const Duration(minutes: 1));
      final ran = Completer<void>();
      late Timer timer;
      runZoned(() {
        timer = Timer.periodic(const Duration(milliseconds: 1), (t) {
          if (!ran.isCompleted) ran.complete();
        });
      }, zoneSpecification: held.zone);
      addTearDown(timer.cancel);
      await ran.future.timeout(const Duration(seconds: 5));
      expect(held.count, 0);
    });
  });
}

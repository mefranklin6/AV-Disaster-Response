// Batched, polite announcements at most every 10 seconds, silent while
// paused or turned off (WCAG 4.1.3, 2.2.2).

import 'package:av_disaster_response/ui/widgets/announcer.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/ui_helpers.dart';

void main() {
  group('Announcer', () {
    test('a burst is spoken as one summary after the gather delay', () {
      fakeAsync((async) {
        final said = <String>[];
        final a = Announcer(sink: said.add);
        a.announce('2 devices in SCI went offline');
        async.elapse(const Duration(milliseconds: 500));
        a.announce('Source GVE is unreachable.');
        a.announce('2 devices in SCI went offline'); // duplicate
        expect(said, isEmpty);
        async.elapse(const Duration(milliseconds: 500));
        expect(said, [
          '2 devices in SCI went offline. Source GVE is unreachable.',
        ]);
        a.dispose();
      });
    });

    test('announcements are at least 10 seconds apart', () {
      fakeAsync((async) {
        final said = <String>[];
        final a = Announcer(sink: said.add);
        a.announce('First');
        async.elapse(const Duration(seconds: 1));
        expect(said, ['First.']);
        a.announce('Second');
        async.elapse(const Duration(seconds: 5));
        a.announce('Third');
        async.elapse(const Duration(seconds: 4, milliseconds: 999));
        expect(said, [
          'First.',
        ], reason: 'only 9.999 s since the first was spoken');
        async.elapse(const Duration(milliseconds: 1));
        expect(said, ['First.', 'Second. Third.']);
        // A quiet period: the next message only waits the gather delay.
        async.elapse(const Duration(seconds: 30));
        a.announce('Fourth');
        async.elapse(const Duration(seconds: 1));
        expect(said.last, 'Fourth.');
        a.dispose();
      });
    });

    test('nothing is queued or spoken while paused', () {
      fakeAsync((async) {
        final said = <String>[];
        final a = Announcer(sink: said.add);
        a.announce('Before pause');
        a.paused = true;
        a.announce('During pause');
        expect(a.pending, isEmpty);
        async.elapse(const Duration(seconds: 20));
        expect(said, isEmpty);
        a.paused = false;
        a.announce('After resume');
        async.elapse(const Duration(seconds: 1));
        expect(said, ['After resume.']);
        a.dispose();
      });
    });

    test('nothing is spoken when turned off', () {
      fakeAsync((async) {
        final said = <String>[];
        final a = Announcer(sink: said.add, enabled: false);
        a.announce('Off');
        async.elapse(const Duration(seconds: 20));
        expect(said, isEmpty);
        a.enabled = true;
        a.announce('Queued');
        a.enabled = false;
        async.elapse(const Duration(seconds: 20));
        expect(said, isEmpty);
        a.dispose();
      });
    });

    test('dispose stops the timer', () {
      fakeAsync((async) {
        final said = <String>[];
        final a = Announcer(sink: said.add);
        a.announce('Never');
        a.dispose();
        async.elapse(const Duration(seconds: 20));
        expect(said, isEmpty);
        expect(async.pendingTimers, isEmpty);
      });
    });

    test('summaries cap the number of sentences', () {
      expect(Announcer.summarize(['A', 'B.']), 'A. B.');
      expect(
        Announcer.summarize(['A', 'B', 'C', 'D', 'E', 'F']),
        'A. B. C. And 3 more changes.',
      );
      expect(Announcer.summarize(['A', 'B', 'C', 'D']), 'A. B. C. D.');
    });
  });

  group('AnnouncerHost', () {
    testWidgets('speaks through SemanticsService, politely', (tester) async {
      final sent = <Map<Object?, Object?>>[];
      tester.binding.defaultBinaryMessenger
          .setMockDecodedMessageHandler<Object?>(SystemChannels.accessibility, (
            message,
          ) async {
            sent.add(message! as Map<Object?, Object?>);
            return null;
          });
      addTearDown(
        () => tester.binding.defaultBinaryMessenger
            .setMockDecodedMessageHandler<Object?>(
              SystemChannels.accessibility,
              null,
            ),
      );
      late Announcer announcer;
      await tester.pumpWidget(
        themed(
          AnnouncerHost(
            enabled: true,
            paused: false,
            child: Builder(
              builder: (context) {
                announcer = Announcer.maybeOf(context)!;
                return const Text('Body');
              },
            ),
          ),
        ),
      );
      announcer.announce('3 rooms changed state');
      await tester.pump(const Duration(seconds: 1));
      final announce = sent.where((m) => m['type'] == 'announce').toList();
      expect(announce, hasLength(1));
      final data = announce.single['data']! as Map<Object?, Object?>;
      expect(data['message'], '3 rooms changed state.');
      // Assertiveness.polite is encoded as 0.
      expect(data['assertiveness'] ?? 0, 0);
    });

    testWidgets('follows the enabled and paused flags', (tester) async {
      final said = <String>[];
      late Announcer announcer;
      Widget host({required bool enabled, required bool paused}) => themed(
        AnnouncerHost(
          enabled: enabled,
          paused: paused,
          sink: said.add,
          child: Builder(
            builder: (context) {
              announcer = Announcer.maybeOf(context)!;
              return const Text('Body');
            },
          ),
        ),
      );
      await tester.pumpWidget(host(enabled: true, paused: false));
      expect(announcer.enabled, isTrue);
      await tester.pumpWidget(host(enabled: true, paused: true));
      expect(announcer.paused, isTrue);
      announcer.announce('Hidden');
      await tester.pump(const Duration(seconds: 11));
      expect(said, isEmpty);
      await tester.pumpWidget(host(enabled: false, paused: false));
      expect(announcer.enabled, isFalse);
    });

    testWidgets('the shell silences announcements while paused', (
      tester,
    ) async {
      final app = await pumpApp(tester);
      final context = tester.element(find.text('Pause updates'));
      final announcer = Announcer.maybeOf(context)!;
      announcer.announce('Before');
      await tester.pump(const Duration(seconds: 1));
      expect(app.announcements, ['Before.']);
      await tester.tap(find.text('Pause updates'));
      await settle(tester);
      expect(announcer.paused, isTrue);
      announcer.announce('While paused');
      await tester.pump(const Duration(seconds: 11));
      expect(app.announcements, ['Before.']);
      await tester.tap(find.text('Resume updates'));
      await settle(tester);
      announcer.announce('After');
      await tester.pump(const Duration(seconds: 11));
      expect(app.announcements, ['Before.', 'After.']);
    });

    testWidgets('changing a display setting while paused stays silent', (
      tester,
    ) async {
      // End-to-end guard. The host used to re-apply its own `paused: false`
      // on every app rebuild; in the full app the shell happens to re-sync
      // afterwards, so the host-level test below is the one that catches
      // that regression.
      final app = await pumpApp(tester);
      final announcer = Announcer.maybeOf(
        tester.element(find.text('Pause updates')),
      )!;
      await tester.tap(find.text('Pause updates'));
      await settle(tester);
      expect(announcer.paused, isTrue);
      app.prefs
        ..textScale = 1.5
        ..reduceMotion = true
        ..highContrast = true;
      await settle(tester);
      expect(announcer.paused, isTrue, reason: 'still paused');
      announcer.announce('While paused');
      await tester.pump(const Duration(seconds: 11));
      expect(app.announcements, isEmpty);
    });

    testWidgets('the host leaves a paused announcer paused when rebuilt', (
      tester,
    ) async {
      late Announcer announcer;
      Widget host({required bool enabled}) => themed(
        AnnouncerHost(
          enabled: enabled,
          paused: false,
          sink: (_) {},
          child: Builder(
            builder: (context) {
              announcer = Announcer.maybeOf(context)!;
              return const Text('Body');
            },
          ),
        ),
      );
      await tester.pumpWidget(host(enabled: true));
      announcer.paused = true;
      await tester.pumpWidget(host(enabled: true));
      expect(announcer.paused, isTrue);
      await tester.pumpWidget(host(enabled: false));
      expect(announcer.paused, isTrue);
      expect(announcer.enabled, isFalse);
    });

    testWidgets('liveUpdatesOf follows the setting and rebuilds', (
      tester,
    ) async {
      final seen = <bool>[];
      Widget host(bool enabled) => themed(
        AnnouncerHost(
          enabled: enabled,
          paused: false,
          sink: (_) {},
          child: Builder(
            builder: (context) {
              seen.add(Announcer.liveUpdatesOf(context));
              return const Text('Body');
            },
          ),
        ),
      );
      await tester.pumpWidget(host(true));
      await tester.pumpWidget(host(false));
      expect(seen.first, isTrue);
      expect(seen.last, isFalse);
      await tester.pumpWidget(
        themed(
          Builder(
            builder: (context) {
              seen.add(Announcer.liveUpdatesOf(context));
              return const Text('No host');
            },
          ),
        ),
      );
      expect(seen.last, isTrue, reason: 'no host: live regions stay on');
    });

    testWidgets('turning announcements off removes the status live regions', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      final app = await pumpApp(tester);
      bool live(String text) => tester
          .getSemantics(find.text(text))
          .getSemanticsData()
          .flagsCollection
          .isLiveRegion;
      const banner = 'Incident active since 10:05 - 23 rooms affected';
      expect(live('Live'), isTrue);
      expect(live(banner), isTrue);
      app.prefs.announceChanges = false;
      await settle(tester);
      expect(live('Live'), isFalse);
      expect(live(banner), isFalse);
      semantics.dispose();
    });

    testWidgets('turning announcements off in preferences silences them', (
      tester,
    ) async {
      final app = await pumpApp(tester);
      app.prefs.announceChanges = false;
      await settle(tester);
      final announcer = Announcer.maybeOf(
        tester.element(find.text('Pause updates')),
      )!;
      announcer.announce('Nope');
      await tester.pump(const Duration(seconds: 11));
      expect(app.announcements, isEmpty);
    });
  });
}

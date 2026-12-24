// The shell's keyboard groups and its app-wide live announcements.
//
// * The navigation rail and the page are separate focus traversal groups:
//   Tab finishes one before it enters the other, and Shift+Tab retraces
//   Tab exactly.
// * Batched live changes ("1 device went offline.") are announced by the
//   shell on every page, and only once on the Status page.

import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/status/status_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'shell_harness.dart';

bool _inRail(FocusNode node) =>
    node.context?.findAncestorWidgetOfExactType<NavigationRail>() != null;

Future<FocusNode?> _press(WidgetTester tester, {bool back = false}) async {
  if (back) await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
  await tester.sendKeyEvent(LogicalKeyboardKey.tab);
  if (back) await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
  await tester.pump();
  return FocusManager.instance.primaryFocus;
}

/// One stop of the Tab order: the control and whether it was in the rail
/// when it had focus (lazy lists may drop it later).
typedef _Stop = ({FocusNode node, bool rail});

/// Presses Tab up to [limit] times, or until focus comes back to the
/// first control, and returns the controls visited in order.
Future<List<_Stop>> _tabCycle(WidgetTester tester, {int limit = 40}) async {
  final visited = <_Stop>[];
  for (var i = 0; i < limit; i++) {
    final node = await _press(tester);
    if (node == null) break;
    if (visited.isNotEmpty && identical(node, visited.first.node)) break;
    visited.add((node: node, rail: _inRail(node)));
  }
  return visited;
}

/// How often focus crosses between the rail and the rest of the window.
int _crossings(List<_Stop> order) {
  var n = 0;
  for (var i = 1; i < order.length; i++) {
    if (order[i].rail != order[i - 1].rail) n++;
  }
  return n;
}

/// Shift+Tab from where Tab stopped must visit [order] in reverse: from
/// the first control after a full cycle (round to the last), otherwise
/// from the last.
Future<void> _expectRetrace(WidgetTester tester, List<_Stop> order) async {
  final focused = FocusManager.instance.primaryFocus;
  var at = order.indexWhere((s) => identical(s.node, focused));
  expect(at, isNonNegative, reason: 'focus is on a control Tab visited');
  for (var step = 1; step < order.length; step++) {
    at = (at - 1) % order.length;
    final node = await _press(tester, back: true);
    expect(
      identical(node, order[at].node),
      isTrue,
      reason:
          'Shift+Tab step $step should return to ${order[at].node}, '
          'got $node',
    );
  }
}

void main() {
  group('focus groups', () {
    testWidgets('stand-in pages: the rail, then the page; Shift+Tab retraces '
        'Tab', (tester) async {
      final h = await pumpShell(tester, demoMode: true, onLeaveDemo: () {});
      final order = await _tabCycle(tester);
      expect(
        order.where((n) => n.rail),
        isNotEmpty,
        reason: 'the rail is reached',
      );
      expect(order.where((n) => !n.rail), isNotEmpty);
      // One full cycle: into the page once and back to the rail once.
      expect(_crossings(order), lessThanOrEqualTo(1));
      expect(
        order.any(
          (n) =>
              identical(n.node, focusOf(tester, find.text('Action on Status'))),
        ),
        isTrue,
      );
      await _expectRetrace(tester, order);
      await h.close(tester);
    });

    for (final size in const [Size(800, 600), Size(1280, 800)]) {
      testWidgets('the real Status page at ${size.width.toInt()} px: rail '
          'items never mix with page controls', (tester) async {
        final h = await pumpShell(tester, realPages: true, size: size);
        // Through the rail and into the top of the page, then back: the
        // boundary between the two groups is retraced exactly.
        final head = <_Stop>[];
        while (head.length < 30 && head.where((s) => !s.rail).length < 4) {
          final node = await _press(tester);
          if (node == null) break;
          head.add((node: node, rail: _inRail(node)));
        }
        expect(head.where((n) => n.rail), isNotEmpty);
        expect(head.where((n) => !n.rail), hasLength(4));
        await _expectRetrace(tester, head);

        final order = await _tabCycle(tester, limit: 30);
        expect(order.where((n) => n.rail), isNotEmpty);
        expect(order.where((n) => !n.rail), isNotEmpty);
        // The rail comes first, then the page; at most one crossing back
        // when the cycle wraps round.
        expect(_crossings(order), lessThanOrEqualTo(2));
        final firstPage = order.indexWhere((n) => !n.rail);
        final lastPage = order.lastIndexWhere((n) => !n.rail);
        expect(
          order.sublist(firstPage, lastPage + 1).where((n) => n.rail),
          isEmpty,
          reason: 'no rail item between two page controls',
        );
        // And the whole way back, through controls scrolled out of view.
        await _expectRetrace(tester, order);
        expect(tester.takeException(), isNull);
        await h.close(tester);
      });
    }
  });

  group('live announcements', () {
    Future<void> quiet(WidgetTester tester) async {
      for (var i = 0; i < 30; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
    }

    testWidgets('a change is announced while another page is open', (
      tester,
    ) async {
      final h = await pumpShell(tester);
      await quiet(tester);
      h.navigation.go(AppDestination.map);
      await settle(tester);
      h.announcements.clear();

      h.gve.states['s104'] = ObservedState.offline;
      await h.app.status.refresh();
      await settle(tester);
      await quiet(tester);
      expect(h.announcements, ['1 device went offline.']);
      await h.close(tester);
    });

    testWidgets('on the real Status page a change is announced once', (
      tester,
    ) async {
      final h = await pumpShell(tester, realPages: true);
      expect(find.byType(StatusScreen), findsOneWidget);
      await quiet(tester);
      h.announcements.clear();

      h.gve.states['s104'] = ObservedState.offline;
      h.gve.states['s105'] = ObservedState.offline;
      await h.app.status.refresh();
      await settle(tester);
      await quiet(tester);
      final said = h.announcements.join(' ');
      expect(
        '2 devices went offline.'.allMatches(said),
        hasLength(1),
        reason: 'spoken once, not by the shell and the page both',
      );
      await h.close(tester);
    });

    testWidgets('freshness and incident banner changes are announced', (
      tester,
    ) async {
      final h = await pumpShell(tester);
      await quiet(tester);
      h.navigation.go(AppDestination.history);
      await settle(tester);
      h.announcements.clear();

      h.gve.fail = SourceUnreachableException('Could not connect.');
      unawaited(h.app.status.refresh());
      await quiet(tester);
      expect(h.announcements.join(' '), contains('Updates: Reconnecting…'));

      h.gve.fail = null;
      unawaited(h.app.status.refresh());
      await quiet(tester);
      expect(h.announcements.join(' '), contains('Updates: Live.'));

      h.announcements.clear();
      unawaited(h.app.incident.declare());
      await quiet(tester);
      expect(h.announcements.join(' '), contains('Incident opened: active.'));
      await h.close(tester);
    });

    testWidgets('nothing is announced while updates are paused', (
      tester,
    ) async {
      final h = await pumpShell(tester);
      await quiet(tester);
      h.navigation.go(AppDestination.history);
      await settle(tester);
      h.app.status.pause();
      await settle(tester);
      h.announcements.clear();

      h.gve.states['s104'] = ObservedState.offline;
      await h.app.status.refresh();
      await settle(tester);
      await quiet(tester);
      expect(h.announcements, isEmpty);
      await h.close(tester);
    });
  });
}

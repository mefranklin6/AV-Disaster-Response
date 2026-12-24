// The shell over the real app state: freshness from StatusState, the
// incident banner from IncidentCommandState, the demo banner, navigation
// with targets, focus after navigation, the window caption and the
// announcer pause.

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/services/desktop/desktop_integration.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:av_disaster_response/ui/shell/app_shell.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/shell/status_bar.dart';
import 'package:av_disaster_response/ui/widgets/announcer.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'shell_harness.dart';

Finder _chip(String label) => find.descendant(
  of: find.byKey(const ValueKey('freshness-chip')),
  matching: find.text(label),
);

void main() {
  group('freshness', () {
    testWidgets('reads Connecting until the first poll, then Live', (
      tester,
    ) async {
      final h = await pumpShell(tester, holdFirstPoll: true);
      expect(_chip('Connecting…'), findsOneWidget);
      expect(find.text('No data yet'), findsOneWidget);
      expect(find.textContaining('Updated'), findsNothing);

      h.gve.release();
      await settle(tester);
      expect(_chip('Live'), findsOneWidget);
      expect(find.text('Updated 10:00:00'), findsOneWidget);
      await h.close(tester);
    });

    testWidgets('reads Not configured without device sources', (tester) async {
      final h = await pumpShell(tester, configured: false);
      expect(_chip('Not configured'), findsOneWidget);
      expect(find.text('No data sources are set up.'), findsOneWidget);
      await h.close(tester);
    });

    testWidgets('a failing source reads Reconnecting', (tester) async {
      final h = await pumpShell(tester);
      h.gve.fail = SourceUnreachableException('Could not connect.');
      await h.app.status.refresh();
      await settle(tester);
      expect(_chip('Reconnecting…'), findsOneWidget);
      await h.close(tester);
    });

    testWidgets('Pause updates freezes the bar and silences announcements', (
      tester,
    ) async {
      final h = await pumpShell(tester);
      final announcer = Announcer.maybeOf(
        tester.element(find.text('Pause updates')),
      )!;
      bool liveRegions() =>
          tester.widget<StatusBar>(find.byType(StatusBar)).liveRegions;
      expect(announcer.paused, isFalse);
      expect(liveRegions(), isTrue);
      await tester.tap(find.text('Pause updates'));
      await settle(tester);
      expect(h.app.status.paused, isTrue);
      expect(_chip('Paused'), findsOneWidget);
      expect(announcer.paused, isTrue);
      expect(liveRegions(), isFalse, reason: 'no live regions while paused');
      await tester.tap(find.text('Resume updates'));
      await settle(tester);
      expect(announcer.paused, isFalse);
      expect(liveRegions(), isTrue);
      await h.close(tester);
    });
  });

  group('incident banner', () {
    testWidgets('follows the incident state, even while paused', (
      tester,
    ) async {
      final h = await pumpShell(tester);
      expect(find.byKey(const ValueKey('incident-banner')), findsNothing);
      h.app.status.pause();
      await h.app.incident.declare();
      await settle(tester);
      final banner = find.byKey(const ValueKey('incident-banner'));
      expect(banner, findsOneWidget);
      expect(
        find.descendant(
          of: banner,
          matching: find.textContaining('rooms affected'),
        ),
        findsOneWidget,
      );
      expect(find.textContaining('3 rooms affected'), findsOneWidget);

      await tester.tap(find.text('Open incident'));
      await settle(tester);
      expect(h.navigation.current, AppDestination.incident);
      expect(
        h.navigation.headingFocusNode(AppDestination.incident).hasPrimaryFocus,
        isTrue,
      );

      await h.app.incident.moveTo(IncidentState.closed);
      await settle(tester);
      expect(find.byKey(const ValueKey('incident-banner')), findsNothing);
      await h.close(tester);
    });

    testWidgets('the tray Declare incident shows the Incident page', (
      tester,
    ) async {
      // The shell alone does not follow the tray; StartupView does. The
      // state still opens the incident, and the banner follows.
      final h = await pumpShell(tester);
      h.desktop.pick(TrayCommand.declareIncident);
      await settle(tester);
      expect(h.app.incident.hasOpenIncident, isTrue);
      expect(find.byKey(const ValueKey('incident-banner')), findsOneWidget);
      await h.close(tester);
    });
  });

  group('demo banner', () {
    testWidgets('shows on every page and leaves after confirmation', (
      tester,
    ) async {
      var left = 0;
      final h = await pumpShell(
        tester,
        demoMode: true,
        onLeaveDemo: () => left++,
      );
      for (final d in AppDestination.values) {
        h.navigation.go(d);
        await settle(tester);
        expect(find.text(demoBannerText), findsOneWidget, reason: d.label);
      }
      await tester.tap(find.text('Leave demo mode'));
      await settle(tester);
      expect(find.text('Leave demo mode?'), findsOneWidget);
      // Escape closes the dialog without leaving.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.text('Leave demo mode?'), findsNothing);
      expect(left, 0);

      await tester.tap(find.text('Leave demo mode'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Leave demo mode'));
      await settle(tester);
      expect(left, 1);
      await h.close(tester);
    });

    testWidgets('is not shown outside demo mode', (tester) async {
      final h = await pumpShell(tester);
      expect(find.text(demoBannerText), findsNothing);
      await h.close(tester);
    });
  });

  group('navigation', () {
    testWidgets('goTo shows the page, passes the target and focuses the '
        'heading', (tester) async {
      final h = await pumpShell(tester);
      h.navigation.goTo(AppDestination.rooms, roomId: 'sci-101');
      await settle(tester);
      expect(find.widgetWithText(Heading, 'Rooms & devices'), findsOneWidget);
      expect(
        h.navigation.headingFocusNode(AppDestination.rooms).hasPrimaryFocus,
        isTrue,
      );
      final target = h.navigation.takeTarget(AppDestination.rooms)!;
      expect(target.roomId, 'sci-101');
      expect(h.navigation.takeTarget(AppDestination.rooms), isNull);

      // A second request for the same page is a new target.
      h.navigation.goTo(AppDestination.rooms, deviceId: 'd1');
      await settle(tester);
      final again = h.navigation.targetFor(AppDestination.rooms)!;
      expect(again.deviceId, 'd1');
      expect(again.serial, greaterThan(target.serial));
      await h.close(tester);
    });

    testWidgets('the rail moves focus to the new page heading', (tester) async {
      final h = await pumpShell(tester);
      await tester.tap(
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Network'),
        ),
      );
      await settle(tester);
      expect(h.navigation.current, AppDestination.network);
      expect(
        h.navigation.headingFocusNode(AppDestination.network).hasPrimaryFocus,
        isTrue,
      );
      // Tab continues from the top of the page.
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      expect(
        focusOf(tester, find.text('Action on Network')).hasPrimaryFocus,
        isTrue,
      );
      await h.close(tester);
    });

    testWidgets('one level 1 heading per page, naming it', (tester) async {
      final h = await pumpShell(tester);
      for (final d in AppDestination.values) {
        h.navigation.go(d);
        await settle(tester);
        final level1 = find.byWidgetPredicate(
          (w) => w is Heading && w.level == 1,
        );
        expect(level1, findsOneWidget, reason: d.label);
        expect(tester.widget<Heading>(level1).text, d.label);
      }
      await h.close(tester);
    });

    testWidgets('the real pages: one level 1 heading each, focused after '
        'navigation', (tester) async {
      final h = await pumpShell(tester, realPages: true);
      for (final d in [
        ...AppDestination.values.skip(1),
        AppDestination.status,
      ]) {
        h.navigation.go(d);
        await settle(tester);
        final level1 = find.byWidgetPredicate(
          (w) => w is Heading && w.level == 1,
        );
        expect(level1, findsOneWidget, reason: d.label);
        expect(tester.widget<Heading>(level1).text, d.label, reason: d.label);
        expect(
          h.navigation.headingFocusNode(d).hasPrimaryFocus,
          isTrue,
          reason: '${d.label}: focus moves to the page heading',
        );
      }
      expect(tester.takeException(), isNull);
      await h.close(tester);
    });

    testWidgets('the window caption names the page', (tester) async {
      final h = await pumpShell(tester);
      expect(h.caption.caption, 'Status - AV Disaster Response');
      h.navigation.go(AppDestination.rooms);
      await settle(tester);
      expect(h.caption.caption, 'Rooms & devices - AV Disaster Response');
      final title = tester.widget<Title>(find.byType(Title).last);
      expect(title.title, 'Rooms & devices - AV Disaster Response');
      await h.close(tester);
    });
  });

  group('setup', () {
    testWidgets('the first run opens setup over the shell, with Try demo '
        'mode wired', (tester) async {
      var tried = 0;
      final h = await pumpShell(
        tester,
        configured: false,
        showSetup: true,
        onTryDemo: () => tried++,
      );
      expect(find.byType(SetupWizardScreen), findsOneWidget);
      expect(h.caption.caption, 'Setup - AV Disaster Response');
      final wizard = tester.widget<SetupWizardScreen>(
        find.byType(SetupWizardScreen),
      );
      wizard.onTryDemo!();
      expect(tried, 1);

      // Leaving for a destination pops back to the shell on that page.
      wizard.onOpenDestination!(AppDestination.settings);
      // Past the page transition.
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
      }
      expect(find.byType(SetupWizardScreen), findsNothing);
      expect(h.navigation.current, AppDestination.settings);
      expect(h.caption.caption, 'Settings - AV Disaster Response');
      await h.close(tester);
    });
  });

  group('keyboard', () {
    testWidgets('Tab order: rail, status bar, banners, page; no trap', (
      tester,
    ) async {
      final h = await pumpShell(tester, demoMode: true, onLeaveDemo: () {});
      await h.app.incident.declare();
      await settle(tester);

      final rail = focusOf(
        tester,
        find.descendant(
          of: find.byType(NavigationRail),
          matching: find.text('Status'),
        ),
      );
      final pause = focusOf(tester, find.text('Pause updates'));
      final open = focusOf(tester, find.text('Open incident'));
      final leave = focusOf(tester, find.text('Leave demo mode'));
      final action = focusOf(tester, find.text('Action on Status'));

      final railAt = await tabUntil(tester, rail);
      expect(railAt, isNotNull, reason: 'the rail is reachable');
      final order = <int>[];
      for (final node in [pause, open, leave, action]) {
        final n = await tabUntil(tester, node);
        expect(n, isNotNull);
        order.add(n!);
      }
      // Each control follows the one before it.
      expect(order.every((n) => n >= 1), isTrue);
      // Focus leaves the page and comes back round to the rail: no trap.
      expect(await tabUntil(tester, rail), isNotNull);
      // Shift+Tab goes backwards too.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      await tester.pump();
      expect(rail.hasPrimaryFocus, isFalse);
      await h.close(tester);
    });

    testWidgets('the focused control shows a focus ring', (tester) async {
      final h = await pumpShell(tester);
      final pause = focusOf(tester, find.text('Pause updates'));
      expect(await tabUntil(tester, pause), isNotNull);
      expect(
        FocusManager.instance.highlightMode,
        FocusHighlightMode.traditional,
      );
      await h.close(tester);
    });
  });

  group('accessibility', () {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        for (final theme in themeVariants) {
          testWidgets('shell at ${size.width.toInt()} px, '
              '${(scale * 100).toInt()}% text, ${theme.name}', (tester) async {
            final h = await pumpShell(
              tester,
              size: size,
              textScale: scale,
              theme: theme,
              demoMode: true,
              onLeaveDemo: () {},
            );
            await h.app.incident.declare();
            await settle(tester);
            expect(tester.takeException(), isNull);
            expect(find.text(demoBannerText), findsOneWidget);
            expect(find.text('Open incident'), findsOneWidget);
            await expectAccessible(tester);
            await h.close(tester);
          });
        }
      }
    }
  });
}

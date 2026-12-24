// The status bar: freshness in words, the pause button (WCAG 2.2.2) and
// the incident banner.

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/shell/shell_models.dart';
import 'package:av_disaster_response/ui/shell/status_bar.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/widgets/time_text.dart';

import 'dart:ui' show Tristate;

import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/ui_helpers.dart';

void main() {
  testWidgets('the pause button is a named, enabled button', (tester) async {
    final semantics = tester.ensureSemantics();
    final app = await pumpApp(tester);
    final pause = find.widgetWithText(OutlinedButton, 'Pause updates');
    final data = tester.getSemantics(pause).getSemanticsData();
    expect(data.label, 'Pause updates');
    expect(data.flagsCollection.isButton, isTrue);
    expect(data.flagsCollection.isEnabled, Tristate.isTrue);
    expect(data.hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(pause);
    await settle(tester);
    expect(app.status.paused, isTrue);
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Showing data from 10:05:31'), findsOneWidget);
    final resume = find.widgetWithText(FilledButton, 'Resume updates');
    expect(
      tester.getSemantics(resume).getSemanticsData().label,
      'Resume updates',
    );
    await tester.tap(resume);
    await settle(tester);
    expect(app.status.paused, isFalse);
    expect(find.text('Live'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the pause button is the first control after the chip', (
    tester,
  ) async {
    await pumpApp(tester);
    // Tab through the rail; the first control after it is Pause updates.
    final pause = find.widgetWithText(OutlinedButton, 'Pause updates');
    final rail = find.byType(NavigationRail);
    bool inRail(Element e) => find
        .descendant(of: rail, matching: find.byWidget(e.widget))
        .evaluate()
        .isNotEmpty;
    Element? firstAfterRail;
    var sawRail = false;
    for (var i = 0; i < 20 && firstAfterRail == null; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context as Element?;
      if (focused == null) continue;
      if (inRail(focused)) {
        sawRail = true;
      } else if (sawRail) {
        firstAfterRail = focused;
      }
    }
    expect(sawRail, isTrue, reason: 'Tab starts in the rail');
    expect(firstAfterRail, isNotNull);
    expect(
      find.ancestor(of: find.byWidget(firstAfterRail!.widget), matching: pause),
      findsOneWidget,
      reason: 'after the rail, Tab reaches Pause updates first',
    );
    // Reading order: the chip, then the button.
    final chip = tester.getTopLeft(
      find.byKey(const ValueKey('freshness-chip')),
    );
    final button = tester.getTopLeft(pause);
    expect(chip.dx < button.dx || chip.dy < button.dy, isTrue);
  });

  testWidgets('the incident banner states facts and opens the incident', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester);
    expect(
      find.text('Incident active since 10:05 - 23 rooms affected'),
      findsOneWidget,
    );
    await tester.tap(find.text('Open incident'));
    await settle(tester);
    expect(find.widgetWithText(Heading, 'Incident'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('the banner hides when no incident is open', (tester) async {
    final app = await pumpApp(tester);
    app.status.openIncident = null;
    await settle(tester);
    expect(find.byKey(const ValueKey('incident-banner')), findsNothing);
  });

  testWidgets('times follow the 12-hour system setting', (tester) async {
    await pumpApp(tester, use24Hour: false);
    expect(find.text('Updated 10:05:31 AM'), findsOneWidget);
    expect(
      find.text('Incident active since 10:05 AM - 23 rooms affected'),
      findsOneWidget,
    );
  });

  testWidgets('not configured says so in words', (tester) async {
    await pumpApp(tester, status: SimpleShellStatus());
    expect(find.text('Not configured'), findsOneWidget);
    expect(find.text('No data sources are set up.'), findsOneWidget);
  });

  testWidgets('every freshness state is a word in a live region', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    for (final state in FreshnessState.values) {
      await tester.pumpWidget(
        themed(
          StatusBar(
            freshness: state,
            lastUpdated: null,
            paused: state == FreshnessState.paused,
            onPause: () {},
            onResume: () {},
          ),
        ),
      );
      final spec = freshnessSpec(state);
      expect(find.text(spec.label), findsOneWidget);
      final node = tester.getSemantics(find.text(spec.label));
      expect(
        node.getSemanticsData().flagsCollection.isLiveRegion,
        isTrue,
        reason: state.name,
      );
    }
    expect(freshnessSpec(FreshnessState.reconnecting).label, 'Reconnecting…');
    semantics.dispose();
  });

  testWidgets('paused always reads Paused, whatever the freshness', (
    tester,
  ) async {
    // A state layer that forgets to report FreshnessState.paused must not
    // make frozen data look live.
    await tester.pumpWidget(
      themed(
        StatusBar(
          freshness: FreshnessState.live,
          lastUpdated: fixedNow,
          paused: true,
          onPause: () {},
          onResume: () {},
        ),
      ),
    );
    expect(find.text('Paused'), findsOneWidget);
    expect(find.text('Live'), findsNothing);
    expect(find.text('Showing data from 10:05:31'), findsOneWidget);
  });

  testWidgets('live regions can be turned off', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      themed(
        StatusBar(
          freshness: FreshnessState.live,
          lastUpdated: fixedNow,
          paused: false,
          onPause: () {},
          onResume: () {},
          incident: OpenIncidentSummary(
            state: IncidentState.active,
            since: fixedNow,
            roomsAffected: 2,
          ),
          onOpenIncident: () {},
          liveRegions: false,
        ),
      ),
    );
    for (final text in [
      'Live',
      'Incident active since 10:05 - 2 rooms affected',
    ]) {
      expect(
        tester
            .getSemantics(find.text(text))
            .getSemanticsData()
            .flagsCollection
            .isLiveRegion,
        isFalse,
        reason: text,
      );
    }
    semantics.dispose();
  });

  test('banner wording covers every open state and plurals', () {
    const time = TimeText(use24Hour: true);
    final since = DateTime(2026, 3, 9, 14, 7);
    String text(IncidentState s, int n) => StatusBar.incidentText(
      OpenIncidentSummary(state: s, since: since, roomsAffected: n),
      time,
    );
    expect(
      text(IncidentState.suspected, 1),
      'Incident suspected since 14:07 - 1 room affected',
    );
    expect(
      text(IncidentState.recovering, 0),
      'Incident recovering since 14:07 - 0 rooms affected',
    );
  });
}

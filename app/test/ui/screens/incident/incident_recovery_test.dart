// Recovery facts in the incident header, and the held-steady suggestion
// behind them.

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/screens/incident/incident_logic.dart';
import 'package:av_disaster_response/ui/widgets/fact_row.dart';
import 'package:flutter_test/flutter_test.dart';

import 'incident_harness.dart';

/// The value of the header's fact row labelled [label], or `null`.
String? factValue(WidgetTester tester, String label) {
  final rows = tester
      .widgetList<FactRow>(find.byType(FactRow))
      .where((r) => r.label == label);
  return rows.isEmpty ? null : rows.first.value;
}

/// Lets polling run (in test time) until [done] holds, at most ten minutes.
Future<void> pollUntil(WidgetTester tester, bool Function() done) async {
  for (var i = 0; i < 40 && !done(); i++) {
    await tester.pump(const Duration(seconds: 15));
    await settle(tester);
  }
}

void main() {
  testWidgets('recovery facts show, and the suggestion waits for the hold', (
    tester,
  ) async {
    final h = await pumpIncident(
      tester,
      recoveryHold: const Duration(minutes: 2),
    );
    final state = h.app.incident;
    await tapIn(tester, find.text('Declare incident'));
    expect(state.current!.affectedDeviceIds, hasLength(6));
    await pollUntil(tester, () => state.recovery != null);
    expect(factValue(tester, 'Recovery'), contains('0 of 6'));
    expect(factValue(tester, 'Suggested next step'), isNull);

    // Four of six come back: most are back, so Recovering is suggested,
    // but only once it has held for two minutes.
    for (final id in ['s101', 's102', 's103', 's104']) {
      h.gve.states[id] = ObservedState.online;
    }
    await pollUntil(
      tester,
      () => state.recovery?.suggestedState == IncidentState.recovering,
    );
    final firstSeen = state.recovery!.evaluatedAt;
    expect(
      factValue(tester, 'Recovery'),
      startsWith('4 of 6 affected devices are back online'),
    );
    expect(factValue(tester, 'Suggested next step'), isNull);

    await pollUntil(
      tester,
      () =>
          state.recovery!.evaluatedAt.difference(firstSeen) >=
          const Duration(minutes: 2),
    );
    expect(factValue(tester, 'Suggested next step'), 'Mark recovering.');
    // The commander still decides.
    expect(state.current!.state, IncidentState.active);

    // Moving to Recovering clears the old suggestion.
    await tapIn(tester, button('Mark recovering'));
    expect(state.current!.state, IncidentState.recovering);
    expect(factValue(tester, 'Suggested next step'), isNull);
    await h.close(tester);
  });

  group('SteadySuggestion', () {
    final t0 = DateTime(2026, 12, 23, 10);
    DateTime at(int seconds) => t0.add(Duration(seconds: seconds));

    test('the first value shows at once', () {
      final s = SteadySuggestion();
      expect(
        s.update(IncidentState.recovering, at(0)),
        IncidentState.recovering,
      );
    });

    test('a new value shows only after it held for the hold time', () {
      final s = SteadySuggestion(hold: const Duration(seconds: 60));
      expect(s.update(null, at(0)), isNull);
      expect(s.update(IncidentState.recovering, at(10)), isNull);
      expect(s.update(IncidentState.recovering, at(40)), isNull);
      expect(
        s.update(IncidentState.recovering, at(70)),
        IncidentState.recovering,
      );
    });

    test('a brief change does not flicker the shown value', () {
      final s = SteadySuggestion(hold: const Duration(seconds: 60));
      s.update(IncidentState.recovering, at(0));
      expect(s.update(null, at(15)), IncidentState.recovering);
      expect(
        s.update(IncidentState.recovering, at(30)),
        IncidentState.recovering,
      );
      // The interrupted candidate starts again from scratch.
      expect(s.update(null, at(45)), IncidentState.recovering);
      expect(s.update(null, at(90)), IncidentState.recovering);
      expect(s.update(null, at(106)), isNull);
    });

    test('reset shows the next value at once', () {
      final s = SteadySuggestion(hold: const Duration(seconds: 60));
      s.update(null, at(0));
      s.reset();
      expect(s.update(IncidentState.closed, at(1)), IncidentState.closed);
    });
  });

  test('compareTechnicianIds orders numbers by value', () {
    final ids = ['tech-10', 'tech-2', 'tech-1'];
    ids.sort(compareTechnicianIds);
    expect(ids, ['tech-1', 'tech-2', 'tech-10']);
  });
}

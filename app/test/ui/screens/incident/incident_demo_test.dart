// The Incident page over the mock servers in demo mode: real HTTP, real
// adapters and the fictional campus during a building power outage.
// Declare, plan for three technicians, copy the run sheets and check that
// nothing secret reaches the clipboard.

import 'dart:io';

import 'package:av_disaster_response/app.dart' show AdrApp;
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/demo_mode.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/incident/incident_screen.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/widgets/screen_body.dart';
import 'package:clock/clock.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mock_servers/mock_servers.dart';
import 'package:provider/provider.dart';

import 'incident_harness.dart';

Future<void> _tick(WidgetTester tester, [int ms = 100]) async {
  await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
  await tester.pump(const Duration(milliseconds: 50));
}

Future<void> _waitFor(
  WidgetTester tester,
  bool Function() done,
  String what,
) async {
  final end = DateTime.now().add(const Duration(seconds: 90));
  while (!done()) {
    if (DateTime.now().isAfter(end)) fail('Timed out waiting for $what.');
    await _tick(tester);
  }
}

void main() {
  // flutter_test answers every HttpClient request with 400. The mock
  // servers are real loopback servers, so let requests through.
  setUpAll(() => HttpOverrides.global = null);

  testWidgets('demo campus: declare, plan for three, copy run sheets', (
    tester,
  ) async {
    setSize(tester, const Size(1280, 800));
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    late MockServersHandle mocks;
    late Directory oui;
    late AppServices app;
    await tester.runAsync(() async {
      mocks = await startMockServers(scenario: 'building-power');
      oui = await Directory.systemTemp.createTemp('adr-incident-demo-oui-');
      try {
        mocks.sim.advance(const Duration(minutes: 3));
        app = await AppServices.openDemo(
          baseUrl: mocks.baseUri,
          ouiDirectory: oui,
          clock: Clock(() => mocks.sim.now),
        );
      } catch (_) {
        // Nothing else will close them: the try below is not reached.
        await mocks.close();
        await oui.delete(recursive: true);
        rethrow;
      }
    });
    final prefs = UiPrefs();
    final nav = ShellNavigation(AppDestination.incident);
    final copied = <String>[];
    try {
      await tester.runAsync(app.start);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<UiPrefs>.value(value: prefs),
            ...app.providers(),
          ],
          child: AdrApp(
            prefs: prefs,
            status: app.status,
            navigation: nav,
            announcementSink: (_) {},
            pages: {
              for (final d in AppDestination.values)
                d: (_) => ScreenBody(title: d.label, children: const []),
              AppDestination.incident: (_) => IncidentScreen(
                clipboardWriter: (text) async => copied.add(text),
              ),
            },
          ),
        ),
      );
      final status = app.status;
      await _waitFor(
        tester,
        () => status.lastUpdated != null && status.countsFor('sci').offline > 0,
        'the first polls',
      );
      final state = app.incident;

      await tapIn(tester, find.text('Declare incident'));
      await _waitFor(tester, () => state.hasOpenIncident, 'the incident');
      await settle(tester);
      expect(state.current!.affectedDeviceIds, isNotEmpty);

      await setTechnicians(tester, 3);
      await _waitFor(
        tester,
        () => state.current!.technicians.length == 3,
        'three technicians',
      );
      await settle(tester);

      await tapIn(tester, button('Plan'));
      await _waitFor(tester, () => state.plans != null, 'the plan');
      await settle(tester);
      final plan = state.plans!.current;
      expect(plan.routes, hasLength(3));
      final planned = plan.routes.fold(0, (n, r) => n + r.rooms.length);
      expect(planned + plan.unassigned.length, greaterThan(0));

      await tapIn(tester, button('Copy all run sheets'));
      await _tick(tester);
      expect(copied, hasLength(1));
      expect(copied.single, contains('Tech 1'));
      final secrets = DemoMode.secrets().values.where((s) => s.length >= 4);
      for (final secret in secrets) {
        expect(copied.single, isNot(contains(secret)));
      }
      expectNoSecretsOrNames(
        copied.single,
        techLabels: {'Tech 1', 'Tech 2', 'Tech 3'},
      );

      // The message preview fills from the incident.
      await reveal(tester, find.text('Preview'));
      expect(button('Copy message'), findsOneWidget);
      expect(tester.takeException(), isNull);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      // Not inside runAsync: the incident service's queue may end in work
      // started by a tap, in the test's fake-async zone, which only runs
      // when the test pumps. Alternate real time and pumps instead.
      var closed = false;
      Object? error;
      StackTrace? stack;
      app.dispose().then(
        (_) => closed = true,
        onError: (Object e, StackTrace s) {
          error = e;
          stack = s;
          closed = true;
        },
      );
      try {
        await _waitFor(tester, () => closed, 'the app to shut down');
      } finally {
        // Even when the app did not shut down, so no server or temporary
        // folder outlives the test.
        await tester.runAsync(() async {
          await mocks.close();
          await oui.delete(recursive: true);
        });
        nav.dispose();
      }
      // Let "Copied" labels and batched announcements time out.
      await tester.pump(const Duration(minutes: 1));
      if (error case final e?) Error.throwWithStackTrace(e, stack!);
    }
  }, timeout: const Timeout(Duration(minutes: 3)));
}

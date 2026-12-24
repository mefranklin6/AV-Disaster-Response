// The Network page over the real composition root in demo mode: the
// sign-off is saved in the app's local store, and sweeps are refused with
// a reason shown next to Start, so a demo never pings real networks.

import 'dart:convert';
import 'dart:io';

import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/network/network_screen.dart';
import 'package:av_disaster_response/ui/screens/network/scan_warning_section.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/shell/shell_models.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../helpers/ui_helpers.dart';
import 'network_harness.dart';

/// The fictional campus the demo control endpoint returns, with one
/// building subnet.
Map<String, Object?> _campus() => {
  'name': 'Tallowmere University',
  'seed': 1,
  'center': {'lat': 45.0, 'lon': -120.0},
  'buildings': [
    {
      'code': 'SCI',
      'name': 'Science Hall',
      'aliases': <String>[],
      'sourceCodes': {'gve': 'SCIH'},
      'hostnameCode': 'sci',
      'center': {'lat': 45.001, 'lon': -120.0},
      'subnet': '10.40.11.0/24',
      'rooms': ['SCI-101'],
    },
  ],
  'rooms': [
    {'id': 'SCI-101', 'building': 'SCI', 'number': '101'},
  ],
  'devices': <Object?>[],
};

void main() {
  testWidgets('demo mode saves the sign-off and refuses sweeps', (
    tester,
  ) async {
    final inner = MockClient(
      (request) async => request.url.path == '/_control/campus'
          ? http.Response(
              jsonEncode(_campus()),
              200,
              headers: {'content-type': 'application/json'},
            )
          : http.Response('Not found', 404),
    );
    final app = (await tester.runAsync(
      () => AppServices.openDemo(
        inner: inner,
        ouiDirectory: Directory('adr_network_demo_test_unused'),
      ),
    ))!;
    addTearDown(() => tester.runAsync(app.dispose));

    // A subnet to sweep.
    await tester.runAsync(
      () =>
          app.configState.edit((c) => c.copyWith(subnets: const [smallSubnet])),
    );

    setSize(tester, const Size(1280, 2400));
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    final prefs = UiPrefs();
    final announcements = <String>[];
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<UiPrefs>.value(value: prefs),
          ...app.providers(),
        ],
        child: AdrApp(
          prefs: prefs,
          status: SimpleShellStatus(freshness: FreshnessState.live),
          navigation: ShellNavigation()..go(AppDestination.network),
          announcementSink: announcements.add,
          pages: {
            AppDestination.network: (_) =>
                NetworkScreen(pickVendorFile: () async => null),
          },
        ),
      ),
    );
    await settle(tester);
    expect(find.text('Sign-off needed'), findsOneWidget);

    await tapOn(tester, find.text(ScanWarningSection.checkboxLabel));
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await settle(tester);
    expect(find.text('Sign-off confirmed'), findsOneWidget);
    final saved = await tester.runAsync(app.scanState.loadScanSignOff);
    expect(saved, isNotNull);

    await tapOn(tester, find.text('Start sweep'));
    expect(app.scanState.running, isFalse);
    expect(
      find.textContaining('Demo mode does not sweep networks.'),
      findsOneWidget,
    );
  });
}

import 'dart:io';

import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mock_servers/mock_servers.dart'
    show MockServersHandle, startMockServers;
import 'package:provider/provider.dart';

import 'wizard_harness.dart';

/// The wizard in demo mode, over the mock servers on this computer.
void main() {
  late MockServersHandle mock;
  late AppServices app;

  // Widget tests answer every HTTP request with 400; demo mode needs the
  // real loopback connection to the mock servers.
  HttpOverrides? testOverrides;

  setUpAll(() async {
    testOverrides = HttpOverrides.current;
    HttpOverrides.global = null;
    mock = await startMockServers();
  });

  tearDownAll(() async {
    await mock.close();
    HttpOverrides.global = testOverrides;
  });

  setUp(() async {
    app = await AppServices.openDemo(
      baseUrl: mock.baseUri,
      ouiDirectory: Directory(
        '${Directory.systemTemp.path}/adr-test-no-oui-directory',
      ),
    );
  });

  tearDown(() async {
    await app.dispose();
  });

  Future<void> pump(WidgetTester tester, SetupStep step) async {
    setSize(tester, const Size(1280, 800));
    final prefs = UiPrefs();
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ...appProviders(prefs: prefs),
          ...app.providers(),
        ],
        child: AdrApp.screen(
          prefs: prefs,
          announcementSink: (_) {},
          home: SetupWizardScreen(
            mapKit: fakeMapKit,
            initialStep: step,
            onClose: () {},
            onTryDemo: () {},
          ),
        ),
      ),
    );
    await settle(tester);
    addTearDown(() => tester.pumpWidget(const SizedBox()));
  }

  testWidgets('welcome says demo mode is on and offers no second demo', (
    tester,
  ) async {
    expect(app.demoMode, isTrue);
    await pump(tester, SetupStep.welcome);
    expect(find.text('Demo mode is on'), findsOneWidget);
    expect(find.text('Try demo mode'), findsNothing);
    expect(find.text('Set up my campus'), findsOneWidget);
  });

  testWidgets('finish lists the fictional campus and its demo sources', (
    tester,
  ) async {
    await pump(tester, SetupStep.finish);
    final campus = app.configState.config.campus!.name;
    expect(campus, endsWith('(demo)'));
    expect(find.text(campus), findsOneWidget);
    expect(find.textContaining('GVE (demo) (Extron GVE)'), findsOneWidget);
    expect(find.textContaining('Astra Schedule (demo)'), findsOneWidget);
    expect(buttonEnabled(tester, 'Start monitoring'), isTrue);
  });

  testWidgets('a connection test reaches the mock GVE server', (tester) async {
    await pump(tester, SetupStep.sources);
    expect(find.text('GVE (demo)'), findsOneWidget);
    await tapButton(tester, 'Test GVE (demo)');
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();
      if (find.text('Connected').evaluate().isNotEmpty) break;
    }
    expect(find.text('Connected'), findsOneWidget);
    expect(find.textContaining('The connection test passed.'), findsOneWidget);
  });
}

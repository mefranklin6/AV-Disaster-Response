import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/desktop/desktop_integration.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/settings/settings_files.dart';
import 'package:av_disaster_response/ui/screens/settings/settings_form.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/startup/startup_controller.dart';
import 'package:av_disaster_response/ui/widgets/screen_body.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../services/fakes.dart';

/// The secret saved for the GVE source; no export or screen may show it.
const String gveSecret = 'hunter2-not-for-export';

/// Records exports and answers imports instead of the Windows dialogs.
class FakeSettingsFiles implements SettingsFiles {
  /// The path "Save as" returns; `null` acts as Cancel.
  String? saveAnswer = r'C:\Exports\config.json';

  /// The text "Open" returns; `null` acts as Cancel.
  String? openAnswer;

  /// Thrown by "Open" instead of answering, when set.
  Object? openError;

  /// What was saved, by suggested name.
  final Map<String, String> saved = {};

  @override
  Future<String?> saveText({
    required String suggestedName,
    required String text,
  }) async {
    if (saveAnswer == null) return null;
    saved[suggestedName] = text;
    return saveAnswer;
  }

  @override
  Future<String?> openText() async {
    if (openError case final e?) throw e;
    return openAnswer;
  }

  /// The text "Open CSV" returns; `null` acts as Cancel.
  String? csvAnswer;

  /// Thrown by "Open CSV" instead of answering, when set.
  Object? csvError;

  /// Times "Open CSV" was asked for.
  int csvOpened = 0;

  @override
  Future<String?> openCsvText() async {
    csvOpened++;
    if (csvError case final e?) throw e;
    return csvAnswer;
  }
}

/// Real services and state over a memory store, with the fictional test
/// campus, one GVE source and its saved secret.
class SettingsHarness {
  SettingsHarness._(this.app, this.desktop);

  /// The composition root.
  final AppServices app;

  /// The headless tray and notifications.
  final HeadlessDesktopIntegration desktop;

  /// The fake file dialogs.
  final FakeSettingsFiles files = FakeSettingsFiles();

  /// Batched announcements.
  final List<String> announcements = [];

  /// Times the setup wizard was asked for.
  int setupOpened = 0;

  /// The shell's navigation, starting on Settings.
  final ShellNavigation navigation = ShellNavigation(AppDestination.settings);

  bool _monitoring = false;

  /// Builds the services. With [devices] (native ID to room hint), the GVE
  /// source reports them and monitoring is started, so the inventory has
  /// names for the pattern tester.
  ///
  /// [secrets] replaces the memory secret store, such as with one that
  /// fails.
  static Future<SettingsHarness> create({
    Map<String, String> devices = const {},
    AppSettings settings = const AppSettings(),
    SecretStore? secrets,
  }) async {
    final store = MemoryLocalStore();
    await store.saveConfig(
      testCampus(sources: [gveConfig()], settings: settings),
    );
    secrets ??= MemorySecretStore();
    await secrets.write(SecretKeys.source('gve'), gveSecret);
    final gve = FakeDeviceSource('gve')..devices.addAll(devices);
    final desktop = HeadlessDesktopIntegration();
    final app = await AppServices.forTesting(
      store: store,
      secrets: secrets,
      registry: fakeRegistry(devices: {'gve': gve}),
      ouiDirectory: Directory(
        '${Directory.systemTemp.path}/adr-settings-test-no-oui',
      ),
      desktop: desktop,
    );
    final h = SettingsHarness._(app, desktop);
    if (devices.isNotEmpty) {
      await app.status.start();
      await app.monitor.start();
      await app.monitor.pollNow();
      h._monitoring = true;
    }
    return h;
  }

  /// Stops the services and their timers. Call at the end of a test that
  /// created the harness with devices.
  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    if (_monitoring) await app.dispose();
  }

  /// Pumps the app on the Settings page. With [startup], the page finds
  /// it as the running app's start-up controller.
  Future<UiPrefs> pump(
    WidgetTester tester, {
    StartupController? startup,
    Size size = const Size(1280, 800),
    double textScale = 1.0,
    ThemeVariant theme = (
      name: 'light',
      mode: ThemeMode.light,
      highContrast: false,
    ),
  }) async {
    tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
    addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
    setSize(tester, size);
    final prefs = UiPrefs()
      ..themeMode = theme.mode
      ..highContrast = theme.highContrast
      ..textScale = textScale;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<UiPrefs>.value(value: prefs),
          if (startup != null)
            ChangeNotifierProvider<StartupController>.value(value: startup),
          ...app.providers(),
          Provider<SettingsFiles>.value(value: files),
        ],
        child: AdrApp(
          prefs: prefs,
          status: app.status,
          navigation: navigation,
          pages: {
            for (final d in AppDestination.values)
              if (d != AppDestination.settings)
                d: (_) => ScreenBody(title: d.label, children: const []),
          },
          announcementSink: announcements.add,
        ),
      ),
    );
    await settle(tester);
    return prefs;
  }
}

/// The text field of the [SettingsTextField] labelled [label].
Finder settingsField(String label, {int index = 0}) => find
    .descendant(
      of: find.widgetWithText(SettingsTextField, label),
      matching: find.byType(TextField),
    )
    .at(index);

/// The error text shown under the field labelled [label], or `null`.
String? fieldError(WidgetTester tester, String label, {int index = 0}) => tester
    .widget<TextField>(settingsField(label, index: index))
    .decoration
    ?.errorText;

/// Scrolls [finder] into view and taps it.
Future<void> tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pump();
  await tester.tap(finder);
  await settle(tester);
}

/// Scrolls the field into view and types [text] into it.
Future<void> typeInto(WidgetTester tester, Finder field, String text) async {
  await tester.ensureVisible(field);
  await tester.pump();
  await tester.enterText(field, text);
  await settle(tester);
}

/// The Save button of the section titled [section].
Finder saveButton(String section) => find.bySemanticsLabel('Save $section');

/// The Reset button of the section titled [section].
Finder resetButton(String section) =>
    find.bySemanticsLabel('Reset to defaults, $section');

// Local copies of the shared UI test helpers, so these tests do not break
// while the shared helpers change.

/// A theme variant to test.
typedef ThemeVariant = ({String name, ThemeMode mode, bool highContrast});

/// Light, dark, and both high-contrast themes.
const List<ThemeVariant> themeVariants = [
  (name: 'light', mode: ThemeMode.light, highContrast: false),
  (name: 'dark', mode: ThemeMode.dark, highContrast: false),
  (name: 'light high contrast', mode: ThemeMode.light, highContrast: true),
  (name: 'dark high contrast', mode: ThemeMode.dark, highContrast: true),
];

/// The desktop window sizes tested.
const List<Size> desktopSizes = [Size(800, 600), Size(1280, 800)];

/// The text sizes tested.
const List<double> textScales = [1.0, 2.0];

/// Sets the test window to [size] logical pixels.
void setSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

/// Pumps a few frames without waiting for endless animations.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Readable contrast and labelled, large enough tap targets (WCAG 1.4.3,
/// 2.5.8, 4.1.2).
Future<void> expectAccessible(WidgetTester tester) async {
  await expectLater(tester, meetsGuideline(textContrastGuideline));
  await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
  await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
}

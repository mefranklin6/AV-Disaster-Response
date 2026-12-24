// Start-up: the command line, the opening screen, the error screens for
// local data that cannot be opened, deleting local data and starting
// over, and switching in and out of demo mode.

import 'dart:async';

import 'package:av_disaster_response/data/app_paths.dart'
    show LocalDataDeletion;
import 'package:av_disaster_response/data/store_errors.dart';
import 'package:av_disaster_response/services/desktop/desktop_integration.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/demo_mode.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:av_disaster_response/ui/shell/app_shell.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/shell/window_caption.dart';
import 'package:av_disaster_response/ui/startup/startup_controller.dart';
import 'package:av_disaster_response/ui/startup/startup_failure.dart';
import 'package:av_disaster_response/ui/startup/startup_options.dart';
import 'package:av_disaster_response/ui/startup/startup_view.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import 'shell_harness.dart';

/// Stand-in pages that find the navigation from the context.
final Map<AppDestination, DestinationBuilder> _pages = {
  for (final d in AppDestination.values)
    d: (context) => standInPage(d, context.read<ShellNavigation>()),
};

class _Run {
  _Run(this.controller, this.caption, this.opened);

  final StartupController controller;
  final WindowCaption caption;

  /// Every AppServices opened, oldest first.
  final List<AppServices> opened;

  Future<void> close(WidgetTester tester) async {
    unawaited(controller.shutdown());
    await pumpUntil(tester, () => controller.session == null);
    await tester.pump(const Duration(seconds: 1));
    // The controller has stopped every session it opened, including those
    // that failed to start.
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
    await tester.pump(const Duration(seconds: 1));
  }
}

/// Pumps until [done] or about five seconds of fake time.
Future<void> pumpUntil(
  WidgetTester tester,
  bool Function() done, {
  int max = 100,
}) async {
  for (var i = 0; i < max && !done(); i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  await tester.pump();
}

/// Starts a [StartupController] whose real and demo openers come from
/// [openReal] and [openDemo]; by default both open the fake campus.
Future<_Run> _start(
  WidgetTester tester, {
  Future<AppServices> Function(List<AppServices> opened)? openReal,
  Future<AppServices> Function(Uri url, List<AppServices> opened)? openDemo,
  Future<LocalDataDeletion> Function()? deleteLocalData,
  StartupOptions? options,
  Size size = const Size(1280, 800),
  double textScale = 1.0,
  ThemeVariant? theme,
}) async {
  tester.platformDispatcher.alwaysUse24HourFormatTestValue = true;
  addTearDown(tester.platformDispatcher.clearAlwaysUse24HourTestValue);
  setSize(tester, size);
  final opened = <AppServices>[];
  final clock = testClock(tester);
  Future<AppServices> fake({bool configured = true}) async {
    final o = await openTestServices(clock, configured: configured);
    opened.add(o.app);
    return o.app;
  }

  final controller = StartupController(
    options: options,
    openReal: () => openReal?.call(opened) ?? fake(),
    openDemo: (url) => openDemo?.call(url, opened) ?? fake(),
    deleteLocalData: deleteLocalData,
  );
  final caption = WindowCaption();
  final prefs = UiPrefs()..textScale = textScale;
  if (theme != null) {
    prefs
      ..themeMode = theme.mode
      ..highContrast = theme.highContrast;
  }
  addTearDown(prefs.dispose);
  await tester.pumpWidget(
    StartupView(
      controller: controller,
      windowCaption: caption,
      pages: _pages,
      prefs: prefs,
    ),
  );
  unawaited(controller.start());
  await pumpUntil(tester, () => controller.phase != StartupPhase.opening);
  return _Run(controller, caption, opened);
}

Finder _level1(String text) => find.byWidgetPredicate(
  (w) => w is Heading && w.level == 1 && w.text == text,
);

void main() {
  group('command line', () {
    test('--demo opens demo mode at the default address', () {
      final o = StartupOptions.parse(['--demo']);
      expect(o.demo, isTrue);
      expect(o.demoUrl, DemoMode.defaultBaseUrl);
    });

    test('--demo-url picks another loopback port and implies --demo', () {
      final o = StartupOptions.parse(['--demo-url=http://127.0.0.1:8701']);
      expect(o.demo, isTrue);
      expect(o.demoUrl.port, 8701);
      final spaced = StartupOptions.parse([
        '--demo-url',
        'http://127.0.0.1:8702',
      ]);
      expect(spaced.demoUrl.port, 8702);
    });

    test('no arguments, or unknown ones, open the real data', () {
      expect(StartupOptions.parse(const []).demo, isFalse);
      expect(StartupOptions.parse(['--unknown', 'x']).demo, isFalse);
    });
  });

  group('opening', () {
    testWidgets('shows Opening the app, then the shell', (tester) async {
      final gate = Completer<void>();
      final r = await _start(
        tester,
        openReal: (opened) async {
          await gate.future;
          final o = await openTestServices(testClock(tester));
          opened.add(o.app);
          return o.app;
        },
      );
      final semantics = tester.ensureSemantics();
      expect(_level1('Opening the app'), findsOneWidget);
      expect(find.text('Opening the encrypted local data.'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Opening the encrypted local data.'),
        findsOneWidget,
      );
      semantics.dispose();
      expect(r.caption.caption, 'Opening the app - AV Disaster Response');
      await expectAccessible(tester);

      gate.complete();
      await pumpUntil(tester, () => r.controller.phase == StartupPhase.ready);
      expect(find.byType(AppShell), findsOneWidget);
      expect(_level1('Status'), findsOneWidget);
      expect(r.caption.caption, 'Status - AV Disaster Response');
      await r.close(tester);
    });

    testWidgets('the first run opens the setup wizard', (tester) async {
      final r = await _start(
        tester,
        openReal: (opened) async {
          final o = await openTestServices(
            testClock(tester),
            configured: false,
          );
          opened.add(o.app);
          return o.app;
        },
      );
      expect(r.controller.phase, StartupPhase.ready);
      expect(find.byType(SetupWizardScreen), findsOneWidget);
      final wizard = tester.widget<SetupWizardScreen>(
        find.byType(SetupWizardScreen),
      );
      expect(wizard.onTryDemo, isNotNull, reason: 'Try demo mode is wired');
      await r.close(tester);
    });

    testWidgets('the tray Declare incident shows the Incident page', (
      tester,
    ) async {
      final r = await _start(tester);
      final session = r.controller.session!;
      (session.services.desktop as HeadlessDesktopIntegration).pick(
        TrayCommand.declareIncident,
      );
      await settle(tester);
      expect(session.navigation.current, AppDestination.incident);
      expect(session.services.incident.hasOpenIncident, isTrue);
      await r.close(tester);
    });
  });

  group('error screens', () {
    final cases = <(Object, String, bool)>[
      (const AppAlreadyRunningException(), 'The app is already running', false),
      (
        const StoreNotEncryptedException('The file is not encrypted.'),
        'The local data is not encrypted',
        true,
      ),
      (
        const StoreKeyMissingException('No key was found.'),
        'The key for the local data is missing',
        true,
      ),
      (
        const StoreKeyMismatchException('The key does not fit.'),
        'The local data cannot be unlocked',
        true,
      ),
      (
        const StoreVersionException('Saved by version 9.'),
        'The local data is from a newer version',
        true,
      ),
      (
        const StoreOpenException('The file is locked.'),
        'The local data could not be opened',
        true,
      ),
    ];
    for (final (error, title, offersDelete) in cases) {
      testWidgets('${error.runtimeType} reads "$title"', (tester) async {
        final r = await _start(
          tester,
          openReal: (_) async => throw error,
          deleteLocalData: () async => LocalDataDeletion(
            deleted: const ['Local data'],
            failed: const [],
          ),
        );
        expect(r.controller.phase, StartupPhase.failed);
        expect(_level1(title), findsOneWidget);
        expect(
          find.byWidgetPredicate((w) => w is Heading && w.level == 1),
          findsOneWidget,
        );
        expect(find.widgetWithText(Heading, 'What you can do'), findsOneWidget);
        expect(find.text('Not opened'), findsOneWidget);
        expect(find.text('Try again'), findsOneWidget);
        expect(
          find.text('Delete local data and start over'),
          offersDelete ? findsOneWidget : findsNothing,
        );
        if (error is LocalStoreException) {
          expect(find.text(error.message), findsOneWidget);
        }
        expect(r.caption.caption, '$title - AV Disaster Response');
        await r.close(tester);
      });
    }

    testWidgets('an unexpected error reads plainly and is reported', (
      tester,
    ) async {
      final r = await _start(
        tester,
        openReal: (_) async => throw StateError('secret-ish internals'),
      );
      expect(tester.takeException(), isA<StateError>());
      expect(_level1('The app could not start'), findsOneWidget);
      expect(find.textContaining('secret-ish'), findsNothing);
      await r.close(tester);
    });

    testWidgets('Try again opens the app once the other copy has closed', (
      tester,
    ) async {
      var attempts = 0;
      final r = await _start(
        tester,
        openReal: (opened) async {
          if (attempts++ == 0) throw const AppAlreadyRunningException();
          final o = await openTestServices(testClock(tester));
          opened.add(o.app);
          return o.app;
        },
      );
      expect(_level1('The app is already running'), findsOneWidget);
      await tester.tap(find.text('Try again'));
      await pumpUntil(tester, () => r.controller.phase == StartupPhase.ready);
      expect(find.byType(AppShell), findsOneWidget);
      await r.close(tester);
    });

    testWidgets('Delete local data asks first, then starts over with setup', (
      tester,
    ) async {
      var deletes = 0;
      var attempts = 0;
      final r = await _start(
        tester,
        openReal: (opened) async {
          if (attempts++ == 0) {
            throw const StoreKeyMismatchException('The key does not fit.');
          }
          final o = await openTestServices(
            testClock(tester),
            configured: false,
          );
          opened.add(o.app);
          return o.app;
        },
        deleteLocalData: () async {
          deletes++;
          return LocalDataDeletion(
            deleted: const ['Local data'],
            failed: const [],
          );
        },
      );
      await tester.tap(find.text('Delete local data and start over'));
      await settle(tester);
      expect(find.text('Delete local data?'), findsOneWidget);
      // Escape cancels without deleting.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await settle(tester);
      expect(find.text('Delete local data?'), findsNothing);
      expect(deletes, 0);

      await tester.tap(find.text('Delete local data and start over'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete local data'));
      await pumpUntil(tester, () => r.controller.phase == StartupPhase.ready);
      expect(deletes, 1);
      expect(find.byType(SetupWizardScreen), findsOneWidget);
      await r.close(tester);
    });

    testWidgets('a delete that leaves files behind says what is left', (
      tester,
    ) async {
      final r = await _start(
        tester,
        openReal: (_) async =>
            throw const StoreOpenException('The file is locked.'),
        deleteLocalData: () async => LocalDataDeletion(
          deleted: const [],
          failed: const ['The local database'],
        ),
      );
      unawaited(r.controller.deleteLocalDataAndStartOver());
      await pumpUntil(tester, () => r.controller.phase == StartupPhase.failed);
      expect(_level1('Some local data was not deleted'), findsOneWidget);
      expect(find.text('Not deleted: The local database.'), findsOneWidget);
      await r.close(tester);
    });
  });

  group('demo mode', () {
    testWidgets('without the mock servers, says how to start them', (
      tester,
    ) async {
      Uri? asked;
      final r = await _start(
        tester,
        options: StartupOptions(demo: true),
        openDemo: (url, opened) async {
          asked = url;
          // The campus could not be read, so nothing is configured.
          final o = await openTestServices(
            testClock(tester),
            configured: false,
          );
          opened.add(o.app);
          return o.app;
        },
      );
      expect(asked, DemoMode.defaultBaseUrl);
      expect(_level1('Demo mode needs the mock servers'), findsOneWidget);
      expect(find.text('Not connected'), findsOneWidget);
      expect(
        find.text('Run: ${StartupFailure.mockServersCommand}'),
        findsOneWidget,
      );
      expect(find.text('Copy command'), findsOneWidget);
      expect(find.text('Delete local data and start over'), findsNothing);

      await tester.tap(find.text('Open without demo mode'));
      await pumpUntil(tester, () => r.controller.phase == StartupPhase.ready);
      expect(r.controller.demoMode, isFalse);
      expect(find.byType(AppShell), findsOneWidget);
      await r.close(tester);
    });

    testWidgets('an address off this computer is refused in plain words', (
      tester,
    ) async {
      final r = await _start(
        tester,
        options: StartupOptions.parse(['--demo-url=http://192.0.2.10:8700']),
        // The real opener: DemoMode refuses the address before any request.
        openDemo: (url, _) => AppServices.openDemo(baseUrl: url),
      );
      expect(tester.takeException(), isNull, reason: 'not an unexpected error');
      expect(r.controller.phase, StartupPhase.failed);
      expect(_level1('Demo mode only uses this computer'), findsOneWidget);
      expect(find.textContaining('http://192.0.2.10:8700'), findsOneWidget);
      expect(find.text('Not connected'), findsOneWidget);
      expect(find.text('Try again'), findsNothing);
      expect(find.text('Copy command'), findsNothing);
      await tester.tap(find.text('Open without demo mode'));
      await pumpUntil(tester, () => r.controller.phase == StartupPhase.ready);
      expect(r.controller.demoMode, isFalse);
      expect(find.byType(AppShell), findsOneWidget);
      await r.close(tester);
    });

    testWidgets('switching to demo mode stops the running session and keeps '
        'the display settings', (tester) async {
      final r = await _start(tester);
      final first = r.controller.session!;
      first.prefs.themeMode = ThemeMode.dark;
      unawaited(r.controller.switchToDemo());
      await pumpUntil(
        tester,
        () =>
            r.controller.phase == StartupPhase.ready &&
            !identical(r.controller.session, first),
      );
      final second = r.controller.session!;
      expect(r.controller.demoMode, isTrue);
      expect(second.prefs.themeMode, ThemeMode.dark);
      expect(
        () => first.navigation.addListener(() {}),
        throwsFlutterError,
        reason: 'the old session was disposed',
      );
      await r.close(tester);
    });
  });

  group('accessibility', () {
    for (final size in desktopSizes) {
      for (final scale in textScales) {
        for (final theme in themeVariants) {
          testWidgets('error screen at ${size.width.toInt()} px, '
              '${(scale * 100).toInt()}% text, ${theme.name}', (tester) async {
            final r = await _start(
              tester,
              size: size,
              textScale: scale,
              theme: theme,
              openReal: (_) async => throw const StoreKeyMismatchException(
                'The key does not fit.',
              ),
              deleteLocalData: () async =>
                  LocalDataDeletion(deleted: const [], failed: const []),
            );
            expect(
              _level1('The local data cannot be unlocked'),
              findsOneWidget,
            );
            expect(tester.takeException(), isNull);
            await expectAccessible(tester);
            await r.close(tester);
          });

          testWidgets('demo error screen at ${size.width.toInt()} px, '
              '${(scale * 100).toInt()}% text, ${theme.name}', (tester) async {
            final r = await _start(
              tester,
              size: size,
              textScale: scale,
              theme: theme,
              options: StartupOptions(demo: true),
              openDemo: (url, opened) async {
                final o = await openTestServices(
                  testClock(tester),
                  configured: false,
                );
                opened.add(o.app);
                return o.app;
              },
            );
            expect(_level1('Demo mode needs the mock servers'), findsOneWidget);
            expect(tester.takeException(), isNull);
            await expectAccessible(tester);
            // The buttons, scrolled into view at large text sizes.
            await tester.scrollUntilVisible(
              find.text('Copy command'),
              200,
              scrollable: find.byType(Scrollable).first,
            );
            await tester.pump();
            expect(tester.takeException(), isNull);
            await expectAccessible(tester);
            await r.close(tester);
          });
        }
      }
    }
  });
}

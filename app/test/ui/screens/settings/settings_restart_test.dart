import 'dart:async';

import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/ui/screens/settings/data_section.dart';
import 'package:av_disaster_response/ui/shell/shut_down_panel.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:av_disaster_response/ui/startup/startup_controller.dart';
import 'package:av_disaster_response/ui/startup/startup_options.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_harness.dart';

/// A start-up controller that only counts restarts.
class RecordingStartup extends StartupController {
  RecordingStartup({bool demo = false})
    : super(
        options: StartupOptions(demo: demo),
        openReal: () => throw StateError('Not opened in these tests.'),
        openDemo: (_) => throw StateError('Not opened in these tests.'),
      );

  /// Times [restart] was called.
  int restarts = 0;

  @override
  Future<void> restart() async => restarts++;
}

/// A secret store whose "delete everything" fails.
final class FailingDeleteSecrets implements SecretStore {
  final MemorySecretStore _inner = MemorySecretStore();

  @override
  Future<String?> read(String ref) => _inner.read(ref);

  @override
  Future<void> write(String ref, String value) => _inner.write(ref, value);

  @override
  Future<void> delete(String ref) => _inner.delete(ref);

  @override
  Future<bool> contains(String ref) => _inner.contains(ref);

  @override
  Future<void> deleteAllOwned() async =>
      throw const SecretStoreException('Credential Manager is locked.');
}

/// A secret store whose "delete everything" waits for [release].
final class SlowDeleteSecrets implements SecretStore {
  final MemorySecretStore _inner = MemorySecretStore();
  final Completer<void> _release = Completer<void>();

  /// Whether the deletion has started.
  bool started = false;

  /// Lets the deletion finish.
  void release() => _release.complete();

  @override
  Future<String?> read(String ref) => _inner.read(ref);

  @override
  Future<void> write(String ref, String value) => _inner.write(ref, value);

  @override
  Future<void> delete(String ref) => _inner.delete(ref);

  @override
  Future<bool> contains(String ref) => _inner.contains(ref);

  @override
  Future<void> deleteAllOwned() async {
    started = true;
    await _release.future;
    await _inner.deleteAllOwned();
  }
}

Future<void> _deleteAll(WidgetTester tester) async {
  await tapVisible(
    tester,
    find.widgetWithText(FilledButton, 'Delete all local data'),
  );
  final field = find.descendant(
    of: find.byType(DeleteAllDialog),
    matching: find.byType(EditableText),
  );
  await tester.enterText(field, deleteConfirmWord);
  await settle(tester);
  await tester.tap(
    find.descendant(
      of: find.byType(DeleteAllDialog),
      matching: find.widgetWithText(FilledButton, 'Delete all local data'),
    ),
  );
  await settle(tester);
}

void main() {
  testWidgets('deleting all local data starts the app again with setup', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    final startup = RecordingStartup();
    addTearDown(startup.dispose);
    await h.pump(tester, startup: startup);
    await _deleteAll(tester);

    expect(await h.app.secrets.contains(SecretKeys.source('gve')), isFalse);
    expect(startup.restarts, 1);
    // Nothing asks the commander to quit: the app reopens by itself.
    expect(find.byType(DeletedDialog), findsNothing);
    expect(h.desktop.quitCalled, isFalse);
    expect(
      tester.takeAnnouncements().map((a) => a.message),
      contains('All local data was deleted. The app starts again with setup.'),
    );
  });

  testWidgets('a deletion that fails says so, then starts the app again', (
    tester,
  ) async {
    final h = await SettingsHarness.create(secrets: FailingDeleteSecrets());
    final startup = RecordingStartup();
    addTearDown(startup.dispose);
    await h.pump(tester, startup: startup);
    await _deleteAll(tester);

    expect(find.text('Not everything was deleted'), findsOneWidget);
    expect(find.text('Quit the app'), findsNothing);
    expect(startup.restarts, 0, reason: 'the problem is shown first');
    await tester.tap(find.widgetWithText(FilledButton, 'Start again'));
    await settle(tester);
    expect(find.byType(DeletedDialog), findsNothing);
    expect(startup.restarts, 1);
    expect(h.desktop.quitCalled, isFalse);
  });

  testWidgets('Settings closed during the deletion still starts again', (
    tester,
  ) async {
    final secrets = SlowDeleteSecrets();
    final h = await SettingsHarness.create(secrets: secrets);
    final startup = RecordingStartup();
    addTearDown(startup.dispose);
    await h.pump(tester, startup: startup);
    await _deleteAll(tester);
    expect(secrets.started, isTrue);
    expect(startup.restarts, 0);

    // The page goes away before the deletion ends. (The shell keeps
    // visited pages built, so this stands in for anything that rebuilds
    // the tree, such as a layout change.)
    await tester.pumpWidget(const SizedBox());
    expect(find.byType(DataSection, skipOffstage: false), findsNothing);
    secrets.release();
    await settle(tester);

    expect(await secrets.contains(SecretKeys.source('gve')), isFalse);
    expect(startup.restarts, 1, reason: 'no half-closed app is left open');
    expect(tester.takeException(), isNull);
  });

  testWidgets('in demo mode the message says the demo starts again', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    final startup = RecordingStartup(demo: true);
    addTearDown(startup.dispose);
    await h.pump(tester, startup: startup);
    await _deleteAll(tester);
    expect(startup.restarts, 1);
    final said = tester.takeAnnouncements().map((a) => a.message);
    expect(
      said,
      contains('All local data was deleted. Demo mode starts again.'),
    );
    expect(said.where((m) => m.contains('setup')), isEmpty);
  });

  testWidgets('without start-up, Quit the app stays the way out', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    await _deleteAll(tester);
    expect(find.text('Local data deleted'), findsOneWidget);
    expect(find.text('Start again'), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byType(DeletedDialog),
        matching: find.text('Quit the app'),
      ),
    );
    await settle(tester);
    expect(h.desktop.quitCalled, isTrue);
    expect(h.app, isA<AppServices>());
  });
  testWidgets('without start-up, the window is covered until the app quits', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    await h.pump(tester);
    await _deleteAll(tester);
    // The report comes first; closing it leaves the blocking panel.
    await tester.tap(
      find.descendant(
        of: find.byType(DeletedDialog),
        matching: find.widgetWithText(OutlinedButton, 'Close'),
      ),
    );
    await settle(tester);
    expect(find.byType(ShutDownPanel), findsOneWidget);
    expect(find.text('Local data was deleted'), findsOneWidget);
    expect(find.text('Restart the app to set it up again.'), findsOneWidget);
    expect(find.text('Restart'), findsNothing, reason: 'nothing to restart');
    // Focus is on the panel heading, and the pages are out of reach.
    final focused = FocusManager.instance.primaryFocus?.context;
    expect(
      focused?.findAncestorWidgetOfExactType<Heading>()?.text,
      'Local data was deleted',
    );
    expect(
      tester.takeAnnouncements().map((a) => a.message),
      contains(shutDownMessage),
    );
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final ctx = FocusManager.instance.primaryFocus?.context;
      expect(
        ctx?.findAncestorWidgetOfExactType<ShutDownPanel>(),
        isNotNull,
        reason: 'Tab stays in the panel',
      );
    }
    await tester.tap(find.widgetWithText(OutlinedButton, 'Quit'));
    await settle(tester);
    expect(h.desktop.quitCalled, isTrue);
  });

  testWidgets('a restart that does not happen leaves Restart on the panel', (
    tester,
  ) async {
    final h = await SettingsHarness.create();
    final startup = RecordingStartup();
    addTearDown(startup.dispose);
    await h.pump(tester, startup: startup);
    await _deleteAll(tester);
    // RecordingStartup never replaces the session, as a failed restart.
    expect(startup.restarts, 1);
    expect(find.byType(ShutDownPanel), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Restart'));
    await settle(tester);
    expect(startup.restarts, 2);
    expect(h.desktop.quitCalled, isFalse);
  });
}

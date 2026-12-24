// The app root applies the preferences: theme, high contrast, text size
// multiplied by the system size, and reduced motion from either source.

import 'package:av_disaster_response/app.dart';
import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:av_disaster_response/ui/shell/destinations.dart';
import 'package:av_disaster_response/ui/theme/motion.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../helpers/ui_helpers.dart';

BuildContext _page(WidgetTester tester) =>
    tester.element(find.text('Pause updates'));

void main() {
  testWidgets('text size multiplies the system text scale', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, textScale: 2);
    expect(MediaQuery.textScalerOf(_page(tester)).scale(10), 30);
  });

  testWidgets('text size changes apply at once', (tester) async {
    final app = await pumpApp(tester);
    expect(MediaQuery.textScalerOf(_page(tester)).scale(10), 10);
    app.prefs.textScale = 1.5;
    await settle(tester);
    expect(MediaQuery.textScalerOf(_page(tester)).scale(10), 15);
  });

  testWidgets('reduce motion turns animations off', (tester) async {
    final app = await pumpApp(tester);
    expect(Motion.isReduced(_page(tester)), isFalse);
    app.prefs.reduceMotion = true;
    await settle(tester);
    final context = _page(tester);
    expect(Motion.isReduced(context), isTrue);
    expect(Motion.of(context).medium, Duration.zero);
    expect(MediaQuery.disableAnimationsOf(context), isTrue);
    final builders = Theme.of(context).pageTransitionsTheme.builders;
    expect(
      builders[TargetPlatform.windows].runtimeType.toString(),
      '_NoTransitionsBuilder',
    );
  });

  testWidgets('the operating system setting also reduces motion', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpApp(tester);
    expect(Motion.isReduced(_page(tester)), isTrue);
  });

  testWidgets('a system setting Flutter does not report reduces motion', (
    tester,
  ) async {
    // Such as Windows "Animation effects" off, read again on resume.
    var off = false;
    await tester.pumpWidget(
      AdrApp.screen(
        prefs: UiPrefs(),
        systemReducesMotion: () => off,
        home: const Text('Home'),
      ),
    );
    BuildContext home() => tester.element(find.text('Home'));
    expect(Motion.isReduced(home()), isFalse);
    off = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(Motion.isReduced(home()), isTrue);
  });

  testWidgets('theme mode and high contrast pick the theme', (tester) async {
    final app = await pumpApp(tester);
    expect(Theme.of(_page(tester)).brightness, Brightness.light);
    app.prefs.themeMode = ThemeMode.dark;
    await tester.pumpAndSettle();
    expect(Theme.of(_page(tester)).brightness, Brightness.dark);
    app.prefs.highContrast = true;
    await tester.pumpAndSettle();
    expect(Theme.of(_page(tester)).colorScheme.surface, Colors.black);
  });

  testWidgets('Windows high contrast selects the high-contrast theme', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(highContrast: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpApp(tester);
    expect(Theme.of(_page(tester)).colorScheme.surface, Colors.white);
  });

  group('display settings', () {
    testWidgets('the text size slider is named with its value', (tester) async {
      final semantics = tester.ensureSemantics();
      await pumpApp(tester);
      await goTo(tester, AppDestination.settings);
      final data = tester.getSemantics(find.byType(Slider)).getSemanticsData();
      expect(data.value, '100 percent');
      expect(data.label, 'Text size');
      expect(data.flagsCollection.isSlider, isTrue);
      semantics.dispose();
    });

    testWidgets('controls change the preferences', (tester) async {
      final app = await pumpApp(tester);
      await goTo(tester, AppDestination.settings);
      await tester.tap(find.text('Dark'));
      await settle(tester);
      expect(app.prefs.themeMode, ThemeMode.dark);
      for (final (label, read) in <(String, bool Function(UiPrefs))>[
        ('High contrast', (p) => p.highContrast),
        ('Reduce motion', (p) => p.reduceMotion),
      ]) {
        await tester.ensureVisible(find.text(label));
        await tester.tap(find.text(label));
        await settle(tester);
        expect(read(app.prefs), isTrue, reason: label);
      }
      await tester.ensureVisible(find.text('Announce changes'));
      await tester.tap(find.text('Announce changes'));
      await settle(tester);
      expect(app.prefs.announceChanges, isFalse);

      final semantics = tester.ensureSemantics();
      await tester.ensureVisible(find.byType(Slider));
      tester
          .getSemantics(find.byType(Slider))
          .owner!
          .performAction(
            tester.getSemantics(find.byType(Slider)).id,
            SemanticsAction.increase,
          );
      await settle(tester);
      expect(app.prefs.textScale, closeTo(1.1, 0.001));
      semantics.dispose();
    });
  });
}

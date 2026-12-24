import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'package:av_disaster_response/ui/widgets/heading.dart';
import 'package:flutter_test/flutter_test.dart';

import 'wizard_harness.dart';

/// A campus with one source of each tested kind, so the source cards show.
WizardWorld _world() => WizardWorld(
  config: smallCampus(
    sources: [
      SourceConfig(
        id: 'gve',
        kind: SourceKind.gve,
        label: 'GVE (test)',
        baseUrl: Uri.parse('https://gve.example.edu'),
        secretRef: SecretKeys.source('gve'),
        options: const {'username': 'svc-readonly'},
      ),
    ],
  ),
);

Future<void> _check(WidgetTester tester, SetupStep step) async {
  expect(
    find.byWidgetPredicate((w) => w is Heading && w.level == 1),
    findsOneWidget,
  );
  expect(
    find.byWidgetPredicate(
      (w) => w is Heading && w.level == 2 && w.text == step.title,
    ),
    findsOneWidget,
  );
  expect(stepLine(step.index + 1, step.title), findsOneWidget);
  expect(tester.takeException(), isNull);
  await expectAccessible(tester);
}

void main() {
  for (final size in desktopSizes) {
    for (final scale in textScales) {
      final name = '${size.width.toInt()} px, ${(scale * 100).toInt()}% text';
      for (final step in SetupStep.values) {
        testWidgets('${step.title} at $name', (tester) async {
          await pumpWizard(
            tester,
            world: _world(),
            size: size,
            textScale: scale,
            initialStep: step,
          );
          await _check(tester, step);
        });
      }

      testWidgets('GVE source form at $name', (tester) async {
        await pumpWizard(
          tester,
          world: _world(),
          size: size,
          textScale: scale,
          initialStep: SetupStep.sources,
        );
        await tapButton(tester, 'Add Extron GVE');
        await tapButton(tester, 'Save source');
        expect(find.text('Enter the server address.'), findsOneWidget);
        await _check(tester, SetupStep.sources);
      });
    }
  }

  for (final theme in themeVariants) {
    for (final step in [
      SetupStep.welcome,
      SetupStep.campus,
      SetupStep.sources,
      SetupStep.finish,
    ]) {
      testWidgets('${step.title} in ${theme.name}', (tester) async {
        await pumpWizard(
          tester,
          world: _world(),
          theme: theme,
          initialStep: step,
        );
        if (step == SetupStep.sources) {
          await tapButton(tester, 'Add NetDisco');
          await tapButton(tester, 'Save source');
        }
        if (step == SetupStep.campus) {
          await enterField(tester, 'Campus name (required)', '');
          await enterField(tester, 'Shop latitude', '200');
          await tapButton(tester, 'Next');
        }
        await _check(tester, step);
      });
    }
  }
}

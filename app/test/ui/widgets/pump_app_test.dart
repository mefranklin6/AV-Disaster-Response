// The shared pumpApp helper: with app state, the real screens find their
// providers, and the services are disposed when the test ends.

import 'package:av_disaster_response/state/app_services.dart';
import 'package:av_disaster_response/state/setup_state.dart';
import 'package:av_disaster_response/state/status_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../helpers/ui_helpers.dart';

void main() {
  testWidgets('withAppState provides the app state and disposes it after', (
    tester,
  ) async {
    AppServices? opened;
    // Registered first, so it runs after pumpApp's own teardown.
    addTearDown(() {
      final services = opened!;
      expect(
        () => ChangeNotifier.debugAssertNotDisposed(services.status),
        throwsFlutterError,
        reason: 'pumpApp disposes the services when the test ends',
      );
      expect(
        () => ChangeNotifier.debugAssertNotDisposed(services.setupState),
        throwsFlutterError,
      );
    });
    final app = await pumpApp(tester, withAppState: true);
    opened = app.services;
    expect(opened, isNotNull);
    final context = tester.element(find.byType(Scaffold).first);
    expect(identical(context.read<SetupState>(), opened!.setupState), isTrue);
    expect(identical(context.read<StatusState>(), opened.status), isTrue);
  });

  testWidgets('without app state there are no services', (tester) async {
    final app = await pumpApp(tester);
    expect(app.services, isNull);
  });
}

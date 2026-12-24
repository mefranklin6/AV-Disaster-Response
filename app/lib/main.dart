import 'package:material_ui/material_ui.dart';

// `appProviders` lives in app.dart; screens' tests import it from either.
export 'app.dart' show appProviders;

import 'data/app_paths.dart';
import 'secrets/secure_secret_store.dart';
import 'services/desktop/system_motion.dart';
import 'services/desktop/desktop_integration.dart' show SingleInstanceGuard;
import 'state/app_services.dart';
import 'ui/shell/window_caption.dart';
import 'ui/startup/startup_controller.dart';
import 'ui/startup/startup_options.dart';
import 'ui/startup/startup_view.dart';

/// Starts the app.
///
/// It performs the following:
/// 1. Reads the command line: `--demo` opens demo mode, and
///    `--demo-url=http://127.0.0.1:<port>` points it at another port.
/// 2. Shows "Opening the app" while [StartupController] opens the
///    encrypted local data (`AppServices.open`) or demo mode
///    (`AppServices.openDemo`), starts the services and loads the display
///    preferences from the local data.
/// 3. Shows the shell, or the setup wizard on the first run. A failure
///    shows a start-up screen with plain words and safe next steps.
///
/// Demo mode in the app connects to the mock servers already running on
/// this computer (`http://127.0.0.1:8700` unless `--demo-url` says
/// otherwise): run `dart run mock_servers` in `tools/mock_servers` first.
/// Debug and release builds behave the same. The mock servers are a
/// development dependency, so they are never part of the app; when they do
/// not answer, the start-up screen shows the command to start them. The
/// end-to-end and integration tests start them in-process instead and pass
/// their own opener to [StartupController].
Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  final controller = StartupController(
    options: StartupOptions.parse(args),
    openReal: AppServices.open,
    openDemo: (url) => AppServices.openDemo(baseUrl: url),
    deleteLocalData: _deleteLocalData,
  );
  runApp(
    StartupView(
      controller: controller,
      windowCaption: WindowCaption.native(),
      systemReducesMotion: windowsAnimationsOff,
    ),
  );
  await controller.start();
}

/// Deletes local data that could not be opened: the database and its side
/// files, the MAC vendor lists, the database key and every saved source
/// secret.
///
/// It holds the single-instance lock while it deletes, so it never removes
/// data that another copy of the app, started meanwhile, has open.
Future<LocalDataDeletion> _deleteLocalData() async {
  final paths = await AppPaths.resolve();
  final guard = await SingleInstanceGuard.acquire(paths.instanceLock);
  if (guard == null) {
    return LocalDataDeletion(
      deleted: const [],
      failed: const ['Local data (another copy of the app is open)'],
    );
  }
  try {
    return await deleteAllLocalData(paths: paths, secrets: SecureSecretStore());
  } finally {
    await guard.release();
  }
}

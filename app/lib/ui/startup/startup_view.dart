import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../app.dart';
import '../../services/desktop/desktop_integration.dart';
import '../../services/desktop/system_motion.dart';
import '../../state/ui_prefs.dart';
import '../shell/app_shell.dart';
import '../shell/destinations.dart';
import '../shell/window_caption.dart';
import '../widgets/announcer.dart';
import 'startup_controller.dart';
import 'startup_screen.dart';

/// The root widget: the start-up screen until the app is open, then the
/// app with every provider.
///
/// Above the app it provides the [StartupController] (so the setup wizard
/// can switch to demo mode and the settings can restart after deleting
/// local data), [UiPrefs], the app state from `AppServices.providers()`,
/// and the session's [ShellNavigation]. The tray's "Declare incident"
/// shows the Incident page.
class StartupView extends StatefulWidget {
  /// Creates the root for [controller].
  const StartupView({
    super.key,
    required this.controller,
    this.windowCaption,
    this.announcementSink,
    this.pages = const {},
    this.prefs,
    this.systemReducesMotion,
  });

  /// The start-up state.
  final StartupController controller;

  /// Sets the Windows caption.
  final WindowCaption? windowCaption;

  /// Replaces the screen reader output of announcements. For tests.
  final AnnouncementSink? announcementSink;

  /// Pages that replace the defaults. For tests.
  final Map<AppDestination, DestinationBuilder> pages;

  /// Display preferences for the start-up screens before the first
  /// session has loaded the saved ones. Defaults to [UiPrefs] defaults.
  final UiPrefs? prefs;

  /// Reads the operating system's "less motion" setting; see
  /// [AdrApp.systemReducesMotion].
  final SystemMotionReader? systemReducesMotion;

  @override
  State<StartupView> createState() => _StartupViewState();
}

class _StartupViewState extends State<StartupView> {
  late final UiPrefs _fallbackPrefs = widget.prefs ?? UiPrefs();
  late final WindowCaption _caption = widget.windowCaption ?? WindowCaption();
  StartupSession? _bridged;
  StreamSubscription<TrayCommand>? _tray;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onController);
    _onController();
  }

  /// Follows the tray of the running session.
  void _onController() {
    final session = widget.controller.session;
    if (identical(session, _bridged)) return;
    unawaited(_tray?.cancel());
    _tray = null;
    _bridged = session;
    if (session == null) return;
    _tray = session.services.desktop.commands.listen((command) {
      if (command == TrayCommand.declareIncident) {
        session.navigation.go(AppDestination.incident);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onController);
    unawaited(_tray?.cancel());
    if (widget.prefs == null) _fallbackPrefs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final session = controller.session;
        if (controller.phase != StartupPhase.ready || session == null) {
          return ChangeNotifierProvider<StartupController>.value(
            value: controller,
            child: AdrApp.screen(
              prefs: controller.lastPrefs ?? _fallbackPrefs,
              windowCaption: _caption,
              announcementSink: widget.announcementSink,
              systemReducesMotion: widget.systemReducesMotion,
              home: StartupScreen(controller: controller),
            ),
          );
        }
        final services = session.services;
        return MultiProvider(
          key: ObjectKey(session),
          providers: [
            ChangeNotifierProvider<StartupController>.value(value: controller),
            ...appProviders(prefs: session.prefs),
            ...services.providers(),
          ],
          child: AdrApp(
            prefs: session.prefs,
            status: services.status,
            navigation: session.navigation,
            showSetup: services.isFirstRun,
            demoMode: session.demoMode,
            onLeaveDemo: session.demoMode ? controller.switchToReal : null,
            onTryDemo: session.demoMode ? null : controller.switchToDemo,
            windowCaption: _caption,
            announcementSink: widget.announcementSink,
            systemReducesMotion: widget.systemReducesMotion,
            pages: widget.pages,
          ),
        );
      },
    );
  }
}

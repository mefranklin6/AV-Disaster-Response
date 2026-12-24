// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:provider/single_child_widget.dart';

import 'services/desktop/system_motion.dart';
import 'state/ui_prefs.dart';
import 'ui/screens/setup_wizard/setup_wizard_screen.dart';
import 'ui/shell/app_shell.dart';
import 'ui/shell/destinations.dart';
import 'ui/shell/shell_models.dart';
import 'ui/shell/window_caption.dart';
import 'ui/theme/app_theme.dart';
import 'ui/theme/motion.dart';
import 'ui/widgets/announcer.dart';
import 'ui/widgets/focus_ring.dart';

/// The providers above the app, before the app state's own
/// (`AppServices.providers()`). Screens read [UiPrefs] with
/// `context.watch<UiPrefs>()`.
List<SingleChildWidget> appProviders({required UiPrefs prefs}) => [
  ChangeNotifierProvider<UiPrefs>.value(value: prefs),
];

/// Route names.
abstract final class AppRoutes {
  /// The shell with the navigation rail.
  static const String shell = '/';

  /// The first-run setup wizard.
  static const String setup = '/setup';
}

/// The application: themes, text size, reduced motion, announcements, the
/// focus ring and the routes.
///
/// It reads [UiPrefs] for the theme mode, high contrast, text size, reduce
/// motion and change announcements:
/// * The four themes (light, dark, high-contrast light and dark) come from
///   [AppTheme]. The high-contrast themes are used when the preference is
///   on or when Windows high contrast is on.
/// * The in-app text size multiplies the operating system's text scale.
/// * Motion is reduced when the preference is on or the operating system
///   asks for it: page transitions, theme changes and every animation timed
///   through [Motion] drop to zero.
///
/// It provides [ShellNavigation] and [WindowCaption] to every route, so
/// the setup wizard and dialogs can move between pages too.
class AdrApp extends StatefulWidget {
  /// Creates the app: the shell, or the setup wizard first when
  /// [showSetup].
  const AdrApp({
    super.key,
    required this.prefs,
    required ShellStatusModel this.status,
    this.pages = const {},
    this.navigation,
    this.showSetup = false,
    this.announcementSink,
    this.demoMode = false,
    this.onLeaveDemo,
    this.onTryDemo,
    this.windowCaption,
    this.systemReducesMotion,
  }) : home = null;

  /// Creates the app showing only [home], such as a start-up screen, with
  /// the same themes, text size and motion settings.
  const AdrApp.screen({
    super.key,
    required this.prefs,
    required Widget this.home,
    this.announcementSink,
    this.windowCaption,
    this.systemReducesMotion,
  }) : status = null,
       pages = const {},
       navigation = null,
       showSetup = false,
       demoMode = false,
       onLeaveDemo = null,
       onTryDemo = null;

  /// Display and accessibility preferences.
  final UiPrefs prefs;

  /// Freshness, pause and the open incident for the status bar; null for
  /// [AdrApp.screen].
  final ShellStatusModel? status;

  /// The only page, for [AdrApp.screen].
  final Widget? home;

  /// Pages that replace the shell's placeholders.
  final Map<AppDestination, DestinationBuilder> pages;

  /// The shell's navigation state; the shell creates its own when null.
  final ShellNavigation? navigation;

  /// Whether to open the setup wizard first, such as on the first run.
  final bool showSetup;

  /// Replaces the screen reader output of batched announcements. For tests.
  final AnnouncementSink? announcementSink;

  /// Whether the app runs on the mock servers' fake campus; the shell
  /// shows a banner on every page.
  final bool demoMode;

  /// Called by "Leave demo mode" in the demo banner.
  final VoidCallback? onLeaveDemo;

  /// Called by the setup wizard's "Try demo mode"; no button when null.
  final VoidCallback? onTryDemo;

  /// Sets the Windows caption per page. Only remembered when null.
  final WindowCaption? windowCaption;

  /// Reads an operating system "less motion" setting that Flutter does not
  /// report, such as Windows "Animation effects" off. Read at start, when
  /// accessibility features change and when the app is resumed. None when
  /// null, as in tests.
  final SystemMotionReader? systemReducesMotion;

  @override
  State<AdrApp> createState() => _AdrAppState();
}

class _AdrAppState extends State<AdrApp> with WidgetsBindingObserver {
  bool _platformReducesMotion = false;
  late final ShellNavigation _navigation =
      widget.navigation ?? ShellNavigation();
  late final WindowCaption _caption = widget.windowCaption ?? WindowCaption();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _platformReducesMotion = _readPlatformReduceMotion();
  }

  bool _readPlatformReduceMotion() {
    final flutter = WidgetsBinding
        .instance
        .platformDispatcher
        .accessibilityFeatures
        .disableAnimations;
    return flutter || (widget.systemReducesMotion?.call() ?? false);
  }

  void _updatePlatformReduceMotion() {
    final reduce = _readPlatformReduceMotion();
    if (reduce != _platformReducesMotion) {
      setState(() => _platformReducesMotion = reduce);
    }
  }

  @override
  void didChangeAccessibilityFeatures() => _updatePlatformReduceMotion();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The Windows setting sends no change event the app can see; it is
    // read again whenever the window comes back.
    if (state == AppLifecycleState.resumed) _updatePlatformReduceMotion();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.navigation == null) _navigation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final prefs = widget.prefs;
    final status = widget.status;
    final home = widget.home;
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<ShellNavigation>.value(value: _navigation),
        Provider<WindowCaption>.value(value: _caption),
      ],
      child: ListenableBuilder(
        listenable: prefs,
        builder: (context, _) {
          final reduceMotion = prefs.reduceMotion || _platformReducesMotion;
          return MaterialApp(
            title: appName,
            debugShowCheckedModeBanner: false,
            themeMode: prefs.themeMode,
            theme: AppTheme.light(
              highContrast: prefs.highContrast,
              reduceMotion: reduceMotion,
            ),
            darkTheme: AppTheme.dark(
              highContrast: prefs.highContrast,
              reduceMotion: reduceMotion,
            ),
            highContrastTheme: AppTheme.light(
              highContrast: true,
              reduceMotion: reduceMotion,
            ),
            highContrastDarkTheme: AppTheme.dark(
              highContrast: true,
              reduceMotion: reduceMotion,
            ),
            themeAnimationDuration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 250),
            builder: (context, child) {
              final mq = MediaQuery.of(context);
              final systemScale = mq.textScaler.scale(14) / 14;
              // The in-app size multiplies the system size. The cap never
              // undoes a large system setting on its own.
              final scaler = TextScaler.linear(systemScale * prefs.textScale)
                  .clamp(
                    minScaleFactor: 1.0,
                    maxScaleFactor: math.max(3.0, systemScale),
                  );
              return MediaQuery(
                data: mq.copyWith(
                  textScaler: scaler,
                  disableAnimations: reduceMotion || mq.disableAnimations,
                ),
                child: MotionPreferences(
                  reduceMotion: reduceMotion,
                  child: AnnouncerHost(
                    enabled: prefs.announceChanges,
                    // The shell sets this from the pause state.
                    paused: false,
                    sink: widget.announcementSink,
                    child: FocusRingOverlay(
                      child: child ?? const SizedBox.shrink(),
                    ),
                  ),
                ),
              );
            },
            home: home,
            initialRoute: home != null
                ? null
                : widget.showSetup
                ? AppRoutes.setup
                : AppRoutes.shell,
            routes: status == null
                ? const {}
                : {
                    AppRoutes.shell: (context) => AppShell(
                      status: status,
                      navigation: _navigation,
                      pages: widget.pages,
                      demoMode: widget.demoMode,
                      onLeaveDemo: widget.onLeaveDemo,
                    ),
                    AppRoutes.setup: (context) => PageTitle(
                      page: 'Setup',
                      child: SetupWizardScreen(
                        onClose: () => Navigator.of(context).maybePop(),
                        onTryDemo: widget.onTryDemo,
                        onOpenDestination: (destination) {
                          // The shell sits under the wizard (the setup
                          // route is a deep link from '/').
                          Navigator.of(context).maybePop();
                          _navigation.go(destination);
                        },
                      ),
                    ),
                  },
          );
        },
      ),
    );
  }
}

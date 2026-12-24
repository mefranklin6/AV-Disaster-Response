import 'package:adr_core/adr_core.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../app.dart' show AppRoutes;
import '../../../state/app_config_state.dart';
import '../../../state/desktop_state.dart';
import '../../../state/schedule_state.dart';
import '../../../state/status_state.dart';
import '../../../state/ui_prefs.dart';
import '../../theme/motion.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/focus_ring.dart';
import '../../widgets/screen_body.dart';
import 'about_section.dart';
import 'accessibility_settings.dart';
import 'data_section.dart';
import 'desktop_section.dart';
import 'detection_section.dart';
import 'matching_section.dart';
import 'polling_section.dart';
import 'priority_section.dart';
import 'settings_files.dart';
import 'sources_section.dart';
import 'travel_section.dart';

/// The most inventory names the pattern tester is offered per kind.
const int maxInventorySamples = 50;

/// Names from the inventory for the pattern tester: room names from
/// sources, device hostnames and schedule locations. Never person names;
/// the models hold none.
Map<MatchTarget, List<String>> inventorySamples({
  required AppConfig config,
  Iterable<Device> devices = const [],
  Iterable<ScheduleEntry> entries = const [],
}) {
  List<String> tidy(Iterable<String?> names) {
    final set = <String>{
      for (final n in names)
        if (n != null && n.trim().isNotEmpty) n.trim(),
    };
    return (set.toList()..sort()).take(maxInventorySamples).toList();
  }

  final identities = [for (final d in devices) ...d.identities];
  return {
    MatchTarget.roomName: tidy([
      for (final i in identities) i.roomHint,
      for (final r in config.rooms) ...r.aliases,
    ]),
    MatchTarget.hostname: tidy([for (final i in identities) i.hostname]),
    MatchTarget.location: tidy([for (final e in entries) e.locationText]),
  };
}

const _samplesEquality = DeepCollectionEquality();

/// The Settings page: data sources, schedule priority, incident detection,
/// polling, travel and dispatch, room matching, display and accessibility,
/// desktop, data and privacy, and about.
///
/// Each section that edits settings keeps a draft with Save and Reset to
/// defaults; validation messages from the settings' own checks appear
/// under the field they are about. A list of links at the top jumps to a
/// section and moves keyboard focus there.
class SettingsScreen extends StatefulWidget {
  /// Creates the page.
  const SettingsScreen({
    super.key,
    this.headingFocusNode,
    this.files,
    this.onOpenSetup,
  });

  /// Lets the shell move focus to the page heading.
  final FocusNode? headingFocusNode;

  /// Picks files for exporting and importing the configuration and for
  /// importing building aliases. Without it, a provided [SettingsFiles] is
  /// used, then the Windows file dialogs.
  final SettingsFiles? files;

  /// Opens the setup wizard; by default pushes the setup route.
  final VoidCallback? onOpenSetup;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

/// The sections, in page order.
enum SettingsSectionId {
  /// Data sources.
  sources('Data sources'),

  /// Schedule priority.
  priority('Schedule priority'),

  /// Incident detection.
  detection('Incident detection'),

  /// Polling.
  polling('Polling'),

  /// Travel and dispatch.
  travel('Travel and dispatch'),

  /// Room matching.
  matching('Room matching'),

  /// Display and accessibility.
  accessibility('Display and accessibility'),

  /// Desktop.
  desktop('Desktop'),

  /// Data and privacy.
  data('Data and privacy'),

  /// About.
  about('About');

  const SettingsSectionId(this.title);

  /// The section's heading.
  final String title;
}

class _SettingsScreenState extends State<SettingsScreen> {
  final Map<SettingsSectionId, GlobalKey> _keys = {
    for (final s in SettingsSectionId.values) s: GlobalKey(debugLabel: s.name),
  };
  final Map<SettingsSectionId, FocusNode> _focus = {};

  FocusNode _focusOf(SettingsSectionId id) => _focus.putIfAbsent(id, () {
    final node = FocusNode(debugLabel: 'settings ${id.name}');
    FocusRingOverlay.ignore(node);
    return node;
  });

  @override
  void dispose() {
    for (final f in _focus.values) {
      f.dispose();
    }
    super.dispose();
  }

  Future<void> _jump(SettingsSectionId id) async {
    final target = _keys[id]?.currentContext;
    if (target == null) return;
    final motion = Motion.of(context);
    _focusOf(id).requestFocus();
    await Scrollable.ensureVisible(
      target,
      duration: motion.medium,
      curve: Curves.easeInOut,
    );
  }

  void _openSetup() {
    final open = widget.onOpenSetup;
    if (open != null) {
      open();
      return;
    }
    Navigator.of(context).pushNamed(AppRoutes.setup);
  }

  Widget _section(SettingsSectionId id, Widget child) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: KeyedSubtree(
      key: _keys[id],
      child: Focus(focusNode: _focusOf(id), skipTraversal: true, child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final prefs = context.watch<UiPrefs?>();
    final configState = context.watch<AppConfigState?>();
    final desktop = context.watch<DesktopState?>();
    final config = configState?.config;
    final samples = context.select<StatusState?, _Samples>(
      (s) => _Samples(
        inventorySamples(
          config: config ?? AppConfig(),
          devices: s?.devices ?? const [],
        ),
      ),
    );
    final locations = context.select<ScheduleState?, _Samples>(
      (s) => _Samples({
        MatchTarget.location: inventorySamples(
          config: config ?? AppConfig(),
          entries: s?.entries ?? const [],
        )[MatchTarget.location]!,
      }),
    );
    final allSamples = {...samples.value, ...locations.value};

    final shown = <SettingsSectionId>[
      if (config != null) ...[
        SettingsSectionId.sources,
        SettingsSectionId.priority,
        SettingsSectionId.detection,
        SettingsSectionId.polling,
        SettingsSectionId.travel,
        SettingsSectionId.matching,
      ],
      if (prefs != null) SettingsSectionId.accessibility,
      if (desktop != null) SettingsSectionId.desktop,
      if (config != null) SettingsSectionId.data,
      SettingsSectionId.about,
    ];

    final files =
        widget.files ??
        context.read<SettingsFiles?>() ??
        const FileSelectorSettingsFiles();

    Widget build(SettingsSectionId id) => switch (id) {
      SettingsSectionId.sources => SourcesSection(
        sources: config!.sources,
        onOpenSetup: _openSetup,
      ),
      SettingsSectionId.priority => PrioritySection(config: config!),
      SettingsSectionId.detection => DetectionSection(config: config!),
      SettingsSectionId.polling => PollingSection(config: config!),
      SettingsSectionId.travel => TravelSection(config: config!),
      SettingsSectionId.matching => MatchingSection(
        config: config!,
        samples: allSamples,
        files: files,
      ),
      SettingsSectionId.accessibility => AccessibilitySettings(prefs: prefs!),
      SettingsSectionId.desktop => DesktopSection(desktop: desktop!),
      SettingsSectionId.data => DataSection(config: config!, files: files),
      SettingsSectionId.about => const AboutSection(),
    };

    // One group in widget order: Tab follows the page from top to bottom
    // and Shift+Tab walks the same way back, whatever the layout.
    return FocusTraversalGroup(
      policy: WidgetOrderTraversalPolicy(),
      child: ScreenBody(
        title: 'Settings',
        headingFocusNode: widget.headingFocusNode,
        children: [
          // One child, so every section is built and the jump links can
          // always reach their target.
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Jump to a section',
                style: Theme.of(context).textTheme.titleSmall,
              ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final id in shown)
                    TextButton(
                      onPressed: () => _jump(id),
                      child: Text(id.title),
                    ),
                ],
              ),
              const SizedBox(height: 16),
              if (config == null)
                const Padding(
                  padding: EdgeInsets.only(bottom: 16),
                  child: EmptyState(
                    icon: Icons.tune,
                    title: 'App data not open',
                    text:
                        'Sources, priorities, detection, polling, travel, '
                        'matching and data settings appear once the app data '
                        'is open.',
                  ),
                ),
              for (final id in shown) _section(id, build(id)),
            ],
          ),
        ],
      ),
    );
  }
}

/// Sample names with deep equality, so the page rebuilds only when they
/// change.
@immutable
class _Samples {
  const _Samples(this.value);

  final Map<MatchTarget, List<String>> value;

  @override
  bool operator ==(Object other) =>
      other is _Samples && _samplesEquality.equals(other.value, value);

  @override
  int get hashCode => _samplesEquality.hash(value);
}

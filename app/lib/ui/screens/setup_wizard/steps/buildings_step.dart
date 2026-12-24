import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../services/osm/overpass_client.dart';
import '../../../../state/app_config_state.dart';
import '../../../../state/setup_state.dart';
import '../../../widgets/announcer.dart';
import '../../../widgets/error_panel.dart';
import '../../../widgets/heading.dart';
import '../../../widgets/status_chip.dart';
import '../../../widgets/time_text.dart';
import '../setup_map_kit.dart';
import '../wizard_common.dart';
import 'wizard_step.dart';

/// Step 3: buildings from OpenStreetMap for the campus area, and the
/// building editor for names, short codes, aliases and entrances.
///
/// Edits from the editor are saved a moment after the last change, and
/// at once when the wizard leaves the step.
class BuildingsStep extends StatefulWidget {
  /// Creates the step.
  const BuildingsStep({
    super.key,
    required this.session,
    required this.kit,
    required this.onGoToCampus,
  });

  /// Holds the campus area.
  final SetupSession session;

  /// The map widgets.
  final SetupMapKit kit;

  /// Goes back to the campus step to choose the area.
  final VoidCallback onGoToCampus;

  @override
  State<BuildingsStep> createState() => BuildingsStepState();
}

/// The state of [BuildingsStep].
class BuildingsStepState extends State<BuildingsStep>
    implements WizardStepState {
  /// How long after the last edit the editor's buildings are saved.
  static const Duration saveDelay = Duration(milliseconds: 800);

  List<Building>? _draft;
  Timer? _saveTimer;
  String? _saveError;
  String? _importMessage;
  OsmImportResult? _shownResult;
  final Set<String> _chosen = {};
  bool _importing = false;
  AppConfigState? _configState;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _configState = context.read<AppConfigState>();
  }

  @override
  void dispose() {
    _saveTimer?.cancel();
    // The wizard can be closed without leaving the step (its route popped
    // by the system); edits still waiting for the save delay are saved.
    final draft = _draft;
    final config = _configState;
    if (draft != null && config != null) {
      unawaited(
        config
            .edit((c) => c.copyWith(buildings: draft))
            .then<void>((_) {}, onError: (Object _) {}),
      );
    }
    super.dispose();
  }

  @override
  Future<bool> leave({bool check = true}) async {
    await _flush();
    return true;
  }

  void _edited(List<Building> buildings) {
    setState(() => _draft = buildings);
    _saveTimer?.cancel();
    _saveTimer = Timer(saveDelay, () => unawaited(_flush()));
  }

  Future<void> _flush() async {
    _saveTimer?.cancel();
    _saveTimer = null;
    final draft = _draft;
    if (draft == null) return;
    List<ValidationIssue> issues;
    try {
      issues = await context.read<AppConfigState>().edit(
        (c) => c.copyWith(buildings: draft),
      );
    } on Object {
      if (mounted) {
        setState(
          () => _saveError =
              'The buildings could not be saved. Your changes are still '
              'here; try again.',
        );
      }
      return;
    }
    if (!mounted) return;
    setState(() {
      // An edit made while this one was saving is newer: keep it, and
      // its own timer saves it.
      if (identical(_draft, draft)) _draft = null;
      _saveError = issues.isEmpty ? null : _describe(issues);
    });
  }

  static String _describe(List<ValidationIssue> issues) {
    if (issues.any((i) => i.path.startsWith('rooms.'))) {
      return 'The buildings could not be saved: some rooms are in a '
          'building you removed. Put the building back, or remove those '
          'rooms on the Rooms & devices screen first.';
    }
    if (issues.any((i) => i.path.startsWith('buildings.'))) {
      return 'The buildings could not be saved: each building needs its own '
          'ID.';
    }
    return 'The buildings could not be saved: ${issues.first.message}';
  }

  void _syncResult(OsmImportResult? result) {
    if (identical(result, _shownResult)) return;
    _shownResult = result;
    _chosen
      ..clear()
      ..addAll([for (final b in result?.buildings ?? const <Building>[]) b.id]);
    _importMessage = null;
  }

  Future<void> _fetch(GeoBounds area) async {
    setState(() => _importMessage = null);
    final setup = context.read<SetupState>();
    await setup.fetchBuildings(area);
    if (!mounted) return;
    // The result appears below the button; say it too, for screen reader
    // users (WCAG 4.1.3).
    final found = setup.fetchedBuildings?.buildings.length;
    final error = setup.lastError;
    Announcer.announceNow(
      context,
      error != null
          ? 'Buildings could not be imported. $error'
          : found == null || found == 0
          ? 'No buildings found.'
          : 'Found ${plural(found, 'building')}.',
    );
  }

  Future<void> _import(OsmImportResult result) async {
    final chosen = [
      for (final b in result.buildings)
        if (_chosen.contains(b.id)) b,
    ];
    if (chosen.isEmpty) return;
    await _flush();
    if (!mounted) return;
    setState(() => _importing = true);
    final setup = context.read<SetupState>();
    String message;
    try {
      final added = await setup.importBuildings(chosen);
      final updated = chosen.length - added;
      message = updated == 0
          ? 'Added ${plural(added, 'building')}.'
          : 'Added ${plural(added, 'building')}. Updated $updated that were '
                'already there.';
    } on Object {
      message = 'The buildings could not be added. Try again.';
    }
    if (!mounted) return;
    setState(() {
      _importing = false;
      _importMessage = message;
    });
    Announcer.announceNow(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final setup = context.watch<SetupState>();
    final config = setup.config;
    final area = widget.session.area ?? initialArea(config);
    final result = setup.fetchedBuildings;
    _syncResult(result);
    final buildings = _draft ?? config.buildings;
    final cs = Theme.of(context).colorScheme;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Add the campus buildings. Import them from OpenStreetMap, add them '
          'by hand, or both. Each building can have a short code (such as '
          'SCI) and other names that your sources use for it.',
        ),
        gap,
        const Heading('Import from OpenStreetMap', level: 3),
        smallGap,
        const WizardNote(
          icon: Icons.public,
          title: 'What this sends',
          text:
              "The import sends the campus area's corner coordinates to the "
              'public Overpass service (overpass-api.de) to read building '
              'names, outlines and short codes (the OpenStreetMap ref tag). '
              'Nothing else is sent.',
        ),
        smallGap,
        if (area == null) ...[
          const Text('Choose the campus area in step 2 first.'),
          smallGap,
          ButtonRow(
            children: [
              OutlinedButton.icon(
                onPressed: widget.onGoToCampus,
                icon: const Icon(Icons.arrow_back),
                label: const Text('Go to the campus step'),
              ),
            ],
          ),
        ] else ...[
          Text('Area: ${formatArea(area)}.'),
          smallGap,
          ButtonRow(
            children: [
              FilledButton.icon(
                onPressed: setup.fetchingBuildings ? null : () => _fetch(area),
                icon: const Icon(Icons.cloud_download_outlined),
                label: const Text('Import buildings from OpenStreetMap'),
              ),
            ],
          ),
        ],
        if (setup.fetchingBuildings) ...[
          smallGap,
          Row(
            children: [
              if (reduceMotion)
                const ExcludeSemantics(child: Icon(Icons.hourglass_top))
              else
                const SizedBox.square(
                  dimension: 24,
                  child: CircularProgressIndicator(strokeWidth: 3),
                ),
              const SizedBox(width: 12),
              const Expanded(
                child: Text('Reading buildings from OpenStreetMap.'),
              ),
            ],
          ),
        ],
        if (!setup.fetchingBuildings && setup.lastError != null) ...[
          smallGap,
          ErrorPanel(
            title: 'Buildings could not be imported',
            message: setup.lastError!,
            onRetry: area == null ? null : () => _fetch(area),
          ),
        ],
        if (result != null && !setup.fetchingBuildings) ...[
          gap,
          _ImportPreview(
            result: result,
            existing: config.buildings,
            chosen: _chosen,
            busy: _importing,
            onToggle: (id, on) => setState(() {
              if (on) {
                _chosen.add(id);
              } else {
                _chosen.remove(id);
              }
            }),
            onAll: () => setState(
              () => _chosen.addAll([for (final b in result.buildings) b.id]),
            ),
            onNone: () => setState(_chosen.clear),
            onImport: () => _import(result),
          ),
        ],
        if (_importMessage case final message?) ...[smallGap, Text(message)],
        gap,
        const Heading('Buildings on record', level: 3),
        smallGap,
        Text(
          buildings.isEmpty
              ? 'No buildings yet.'
              : '${plural(buildings.length, 'building')} on record.',
        ),
        smallGap,
        widget.kit.buildingEditor(
          context,
          buildings: buildings,
          onChanged: _edited,
          center:
              config.campus?.center ?? (area == null ? null : areaCenter(area)),
        ),
        if (_saveError case final error?) ...[
          smallGap,
          Text(error, style: TextStyle(color: cs.error)),
        ],
      ],
    );
  }
}

class _ImportPreview extends StatelessWidget {
  const _ImportPreview({
    required this.result,
    required this.existing,
    required this.chosen,
    required this.busy,
    required this.onToggle,
    required this.onAll,
    required this.onNone,
    required this.onImport,
  });

  final OsmImportResult result;
  final List<Building> existing;
  final Set<String> chosen;
  final bool busy;
  final void Function(String id, bool on) onToggle;
  final VoidCallback onAll;
  final VoidCallback onNone;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    final found = result.buildings;
    final known = {
      for (final b in existing)
        if (b.osmId != null) b.osmId!,
    };
    final left = [
      if (result.skippedUnnamed > 0)
        '${plural(result.skippedUnnamed, 'building')} without a name',
      if (result.skippedNoOutline > 0)
        '${plural(result.skippedNoOutline, 'building')} without an outline',
    ];
    final count = chosen.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Heading(
          found.isEmpty
              ? 'No buildings found'
              : 'Found ${plural(found.length, 'building')}',
          level: 4,
        ),
        if (left.isNotEmpty) ...[
          smallGap,
          Text('Left out: ${left.join(' and ')}.'),
        ],
        if (found.isEmpty) ...[
          smallGap,
          const Text(
            'OpenStreetMap has no named buildings in this area. Check the '
            'campus area, or add buildings by hand below.',
          ),
        ] else ...[
          smallGap,
          const Text(
            'Uncheck any building you do not want. The short code comes '
            "from the building's OpenStreetMap ref tag.",
          ),
          smallGap,
          ButtonRow(
            children: [
              OutlinedButton(onPressed: onAll, child: const Text('Select all')),
              OutlinedButton(
                onPressed: onNone,
                child: const Text('Select none'),
              ),
            ],
          ),
          smallGap,
          for (final b in found)
            CheckboxListTile(
              value: chosen.contains(b.id),
              onChanged: (on) => onToggle(b.id, on ?? false),
              controlAffinity: ListTileControlAffinity.leading,
              title: Text(b.name),
              subtitle: Text(
                [
                  b.acronym == null
                      ? 'No short code'
                      : 'Short code (ref): ${b.acronym}',
                  if (b.osmId != null && known.contains(b.osmId))
                    'Already added; adding it again updates its outline',
                ].join('. '),
              ),
            ),
          smallGap,
          Text('${plural(count, 'building')} selected.'),
          smallGap,
          ButtonRow(
            children: [
              FilledButton.icon(
                onPressed: count == 0 || busy ? null : onImport,
                icon: const Icon(Icons.add_business_outlined),
                label: Text('Add ${plural(count, 'selected building')}'),
              ),
            ],
          ),
          if (count == 0) ...[
            smallGap,
            const WizardNote(
              tone: Tone.neutral,
              text: 'Select at least one building to add.',
            ),
          ],
        ],
      ],
    );
  }
}

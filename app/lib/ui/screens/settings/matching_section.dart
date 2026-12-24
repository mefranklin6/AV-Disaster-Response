import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/announcer.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import '../../widgets/heading.dart';
import 'alias_import.dart';
import 'settings_files.dart';
import 'settings_form.dart';
import 'travel_section.dart' show buildingChoices;

/// The plain name of what a pattern reads.
String matchTargetLabel(MatchTarget target) => switch (target) {
  MatchTarget.roomName => 'Room names from sources',
  MatchTarget.hostname => 'Device hostnames',
  MatchTarget.location => 'Schedule locations',
};

/// The word, icon and tone for a match confidence.
StatusSpec confidenceSpec(MatchConfidence confidence) => switch (confidence) {
  MatchConfidence.high => const StatusSpec(
    'High',
    Icons.check_circle_outline,
    Tone.good,
    semanticLabel: 'High confidence',
  ),
  MatchConfidence.medium => const StatusSpec(
    'Medium',
    Icons.adjust,
    Tone.info,
    semanticLabel: 'Medium confidence',
  ),
  MatchConfidence.low => const StatusSpec(
    'Low',
    Icons.help_outline,
    Tone.attention,
    semanticLabel: 'Low confidence',
  ),
  MatchConfidence.none => const StatusSpec(
    'No match',
    Icons.remove_circle_outline,
    Tone.neutral,
  ),
};

/// The most samples the tester shows per run.
const int maxTesterSamples = 30;

class _PatternRow {
  _PatternRow(this.row, this.id, this.target, this.enabled);
  final int row;
  final String id;
  MatchTarget target;
  bool enabled;
}

class _LinkRow {
  _LinkRow(this.row, this.buildingId);
  final int row;
  String? buildingId;
}

/// "Room matching": the patterns that read building codes and room numbers
/// out of names (add, edit, turn on and off, reorder), a live tester over
/// names from the current inventory, the building alias table, the
/// subnet-to-building map, and importing building acronyms and aliases
/// from CSV ([AliasCsvImport]).
class MatchingSection extends SettingsFormSection {
  /// Creates the section. [samples] are names from the inventory, by what
  /// they are; [files] picks the alias CSV file.
  const MatchingSection({
    super.key,
    required super.config,
    this.samples = const {},
    this.files = const FileSelectorSettingsFiles(),
  });

  /// Picks the CSV file for importing aliases.
  final SettingsFiles files;

  /// Sample names for the tester: room hints, hostnames and schedule
  /// locations.
  final Map<MatchTarget, List<String>> samples;

  @override
  State<MatchingSection> createState() => _MatchingSectionState();
}

class _MatchingSectionState
    extends SettingsFormState<MatchingSection, MatchingSettings> {
  final List<_PatternRow> _patterns = [];
  final List<_LinkRow> _aliases = [];
  final List<_LinkRow> _subnets = [];
  final _ownSamples = TextEditingController();
  final _addPatternButton = FocusNode(debugLabel: 'Add pattern');
  final _addAliasButton = FocusNode(debugLabel: 'Add alias');
  final _addSubnetButton = FocusNode(debugLabel: 'Add subnet');
  final Map<String, FocusNode> _moveButtons = {};
  int _next = 0;
  int? _selected;

  FocusNode _moveButton(_PatternRow row, String way) => _moveButtons
      .putIfAbsent('${row.row}.$way', () => FocusNode(debugLabel: way));

  @override
  void initState() {
    super.initState();
    _ownSamples.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _ownSamples.dispose();
    _addPatternButton.dispose();
    _addAliasButton.dispose();
    _addSubnetButton.dispose();
    for (final f in _moveButtons.values) {
      f.dispose();
    }
    super.dispose();
  }

  /// Puts focus on [node] after the next frame, such as after the focused
  /// Remove button went away with its row.
  void _focusAfterFrame(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.context != null) node.requestFocus();
    });
  }

  @override
  void reveal(String key) {
    for (final row in _patterns) {
      if (key.startsWith('matching.p.${row.row}.')) _selected = row.row;
    }
  }

  @override
  String get title => 'Room matching';

  @override
  MatchingSettings get defaults => const MatchingSettings();

  @override
  MatchingSettings savedFrom(AppConfig config) => config.settings.matching;

  String _p(_PatternRow r, String part) => 'matching.p.${r.row}.$part';
  String _a(_LinkRow r, String part) => 'matching.a.${r.row}.$part';
  String _s(_LinkRow r, String part) => 'matching.s.${r.row}.$part';

  void _dropAll() {
    for (final r in _patterns) {
      for (final part in ['label', 'regex', 'buildingGroup', 'roomGroup']) {
        fields.remove(_p(r, part));
      }
    }
    for (final r in _aliases) {
      fields
        ..remove(_a(r, 'alias'))
        ..remove(_a(r, 'building'));
    }
    for (final r in _subnets) {
      fields
        ..remove(_s(r, 'cidr'))
        ..remove(_s(r, 'building'));
    }
    _patterns.clear();
    _aliases.clear();
    _subnets.clear();
  }

  @override
  void load(MatchingSettings value) {
    _dropAll();
    _selected = null;
    for (final p in value.patterns) {
      final row = _PatternRow(_next++, p.id, p.target, p.enabled);
      _patterns.add(row);
      fields
        ..set(_p(row, 'label'), p.label ?? '')
        ..set(_p(row, 'regex'), p.regex)
        ..set(_p(row, 'buildingGroup'), '${p.buildingGroup}')
        ..set(_p(row, 'roomGroup'), '${p.roomGroup}');
    }
    for (final a in value.aliases) {
      final row = _LinkRow(_next++, a.buildingId);
      _aliases.add(row);
      fields.set(_a(row, 'alias'), a.alias);
    }
    for (final s in value.subnetBuildings) {
      final row = _LinkRow(_next++, s.buildingId);
      _subnets.add(row);
      fields.set(_s(row, 'cidr'), s.cidr);
    }
  }

  MatchPattern _patternOf(_PatternRow row, [FieldReader? r]) {
    final label = fields.text(_p(row, 'label')).trim();
    int group(String part, int fallback) => r != null
        ? r.whole(_p(row, part), fallback: fallback)
        : parseWhole(fields.text(_p(row, part))) ?? fallback;
    return MatchPattern(
      id: row.id,
      regex: fields.text(_p(row, 'regex')),
      target: row.target,
      label: label.isEmpty ? null : label,
      buildingGroup: group('buildingGroup', 1),
      roomGroup: group('roomGroup', 2),
      enabled: row.enabled,
    );
  }

  @override
  DraftResult<MatchingSettings> read() {
    final r = FieldReader(fields);
    final patterns = [for (final row in _patterns) _patternOf(row, r)];
    final aliases = <AliasEntry>[];
    for (final row in _aliases) {
      if (row.buildingId == null) {
        r.errors[_a(row, 'building')] = 'Choose a building.';
      }
      aliases.add(
        AliasEntry(
          alias: fields.text(_a(row, 'alias')).trim(),
          buildingId: row.buildingId ?? '',
        ),
      );
    }
    final subnets = <SubnetBuilding>[];
    for (final row in _subnets) {
      if (row.buildingId == null) {
        r.errors[_s(row, 'building')] = 'Choose a building.';
      }
      subnets.add(
        SubnetBuilding(
          cidr: fields.text(_s(row, 'cidr')).trim(),
          buildingId: row.buildingId ?? '',
        ),
      );
    }
    return r.result(
      MatchingSettings(
        patterns: List.unmodifiable(patterns),
        aliases: List.unmodifiable(aliases),
        subnetBuildings: List.unmodifiable(subnets),
      ),
    );
  }

  @override
  List<ValidationIssue> check(MatchingSettings value) => [
    for (final i in value.validate()) i.under('matching'),
  ];

  @override
  AppConfig apply(AppConfig config, MatchingSettings value) =>
      config.copyWith(settings: config.settings.copyWith(matching: value));

  static final RegExp _issuePath = RegExp(
    r'^matching\.(patterns|aliases|subnetBuildings)\.(\d+)\.(\w+)$',
  );

  @override
  String? fieldFor(String path) {
    final m = _issuePath.firstMatch(path);
    if (m == null) return super.fieldFor(path);
    final i = int.parse(m.group(2)!);
    final part = m.group(3)!;
    switch (m.group(1)) {
      case 'patterns':
        if (i >= _patterns.length) return null;
        final key = switch (part) {
          'buildingGroup' || 'roomGroup' => part,
          _ => 'regex',
        };
        return _p(_patterns[i], key);
      case 'aliases':
        if (i >= _aliases.length) return null;
        return _a(_aliases[i], part == 'buildingId' ? 'building' : 'alias');
      default:
        if (i >= _subnets.length) return null;
        return _s(_subnets[i], part == 'buildingId' ? 'building' : 'cidr');
    }
  }

  // ------------------------------------------------------------ editing

  void _addPattern() {
    final ids = {for (final p in _patterns) p.id};
    var n = _patterns.length + 1;
    while (ids.contains('custom-$n')) {
      n++;
    }
    setState(() {
      final row = _PatternRow(_next++, 'custom-$n', MatchTarget.roomName, true);
      _patterns.add(row);
      fields
        ..set(_p(row, 'label'), 'New pattern')
        ..set(_p(row, 'regex'), r'^([A-Z]+)[ -]*(\d+[A-Z]?)$')
        ..set(_p(row, 'buildingGroup'), '1')
        ..set(_p(row, 'roomGroup'), '2');
      _selected = row.row;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _patterns.isEmpty) return;
      fields.focusNode(_p(_patterns.last, 'regex')).requestFocus();
    });
  }

  void _move(int index, int by) {
    final to = index + by;
    if (to < 0 || to >= _patterns.length) return;
    final row = _patterns[index];
    setState(() {
      _patterns.removeAt(index);
      _patterns.insert(to, row);
    });
    // At the top or bottom the pressed button turns off; keep focus on
    // the other one.
    if (to == 0) _focusAfterFrame(_moveButton(row, 'down'));
    if (to == _patterns.length - 1) _focusAfterFrame(_moveButton(row, 'up'));
    Announcer.announceNow(context, 'Pattern moved to position ${to + 1}.');
  }

  void _removePattern(_PatternRow row) {
    setState(() {
      _patterns.remove(row);
      for (final part in ['label', 'regex', 'buildingGroup', 'roomGroup']) {
        fields.remove(_p(row, part));
      }
      if (_selected == row.row) _selected = null;
    });
    _focusAfterFrame(_addPatternButton);
    Announcer.announceNow(
      context,
      'Pattern removed. Select Save to keep the change.',
    );
  }

  void _addLink(List<_LinkRow> rows, String Function(_LinkRow) key) {
    setState(() {
      final row = _LinkRow(_next++, null);
      rows.add(row);
      fields.set(key(row), '');
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && rows.isNotEmpty) {
        fields.focusNode(key(rows.last)).requestFocus();
      }
    });
  }

  void _removeLink(
    List<_LinkRow> rows,
    _LinkRow row,
    String Function(_LinkRow) key,
    String Function(_LinkRow) building,
  ) {
    setState(() {
      rows.remove(row);
      fields
        ..remove(key(row))
        ..remove(building(row));
    });
    _focusAfterFrame(
      identical(rows, _aliases) ? _addAliasButton : _addSubnetButton,
    );
  }

  // ------------------------------------------------------------- tester

  List<String> _samplesFor(MatchTarget target) {
    final own = [
      for (final line in _ownSamples.text.split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ];
    final seen = <String>{};
    return [
      for (final s in [...own, ...?widget.samples[target]])
        if (seen.add(s)) s,
    ].take(maxTesterSamples).toList();
  }

  RoomMatcher _matcher() {
    final c = widget.config;
    return RoomMatcher(
      buildings: c.buildings,
      rooms: c.rooms,
      settings: MatchingSettings(
        patterns: const [],
        aliases: [
          for (final row in _aliases)
            if (row.buildingId != null &&
                fields.text(_a(row, 'alias')).trim().isNotEmpty)
              AliasEntry(
                alias: fields.text(_a(row, 'alias')).trim(),
                buildingId: row.buildingId!,
              ),
        ],
      ),
    );
  }

  String _resultText(MatchResult? result) {
    if (result == null || !result.isMatched) return 'No building';
    final building = result.buildingId == null
        ? null
        : widget.config.buildingById(result.buildingId!);
    final name = building?.name ?? result.buildingId ?? 'No building';
    final room = result.roomNumber;
    if (room == null) return name;
    final known = result.roomId != null ? '' : ' (not a known room)';
    return '$name, room $room$known';
  }

  Widget _tester(BuildContext context, _PatternRow row) {
    final pattern = _patternOf(row);
    final samples = _samplesFor(row.target);
    final report = PatternTester(_matcher()).testPattern(pattern, samples);
    final error = report.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 16),
        const Heading('Pattern tester', level: 4),
        SettingsNote(
          'Runs this pattern on ${matchTargetLabel(row.target).toLowerCase()} '
          'from the current inventory and on your own samples, as you type.',
        ),
        SettingsTextField(
          label: 'Your own samples, one per line',
          controller: _ownSamples,
          numeric: false,
          maxLines: 4,
          width: 480,
        ),
        const SizedBox(height: 12),
        if (error != null)
          SettingsMessage('The expression is not valid: $error', isError: true)
        else if (samples.isEmpty)
          const SettingsNote(
            'No sample names yet. Type your own above, or add data sources '
            'so the inventory has names.',
          )
        else ...[
          Semantics(
            container: true,
            child: Text(
              'Matched ${report.matchedCount} of ${samples.length} samples. '
              '${report.resolvedCount} found a building with medium or high '
              'confidence.',
            ),
          ),
          const SizedBox(height: 8),
          SortableTable<PatternSampleResult>(
            rowKey: (s) => s.input,
            columns: [
              TableColumnSpec(label: 'Sample', cell: (s) => Text(s.input)),
              TableColumnSpec(
                label: 'Building text',
                cell: (s) => Text(s.building ?? (s.matched ? '-' : 'No match')),
              ),
              TableColumnSpec(label: 'Room', cell: (s) => Text(s.room ?? '-')),
              TableColumnSpec(
                label: 'Result',
                cell: (s) => Text(s.error ?? _resultText(s.result)),
              ),
              TableColumnSpec(
                label: 'Confidence',
                cell: (s) => StatusChip.spec(
                  confidenceSpec(s.result?.confidence ?? MatchConfidence.none),
                ),
              ),
            ],
            rows: report.samples,
          ),
        ],
      ],
    );
  }

  // -------------------------------------------------------------- build

  Widget _patternItem(
    BuildContext context,
    int index,
    _PatternRow row,
    Map<String, String> errors,
  ) {
    final cs = Theme.of(context).colorScheme;
    final label = fields.text(_p(row, 'label')).trim();
    final name = label.isEmpty ? 'Pattern ${index + 1}' : label;
    final open = _selected == row.row;
    final rowErrors = [
      for (final part in ['regex', 'buildingGroup', 'roomGroup'])
        ?errors[_p(row, part)],
    ];
    return Container(
      key: ValueKey('pattern-${row.row}'),
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: open ? cs.primary : cs.outline),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Heading('${index + 1}. $name', level: 3),
              StatusChip.spec(
                row.enabled
                    ? const StatusSpec(
                        'On',
                        Icons.toggle_on_outlined,
                        Tone.good,
                      )
                    : const StatusSpec(
                        'Turned off',
                        Icons.toggle_off_outlined,
                        Tone.neutral,
                      ),
              ),
              Text(matchTargetLabel(row.target)),
            ],
          ),
          const SizedBox(height: 4),
          SelectableText(
            fields.text(_p(row, 'regex')),
            style: const TextStyle(fontFamily: 'Consolas'),
          ),
          if (!open && rowErrors.isNotEmpty) ...[
            const SizedBox(height: 4),
            SettingsMessage(rowErrors.first, isError: true),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: () =>
                    setState(() => _selected = open ? null : row.row),
                icon: Icon(open ? Icons.expand_less : Icons.edit_outlined),
                label: Text(
                  open ? 'Close editor' : 'Edit and test',
                  semanticsLabel: open
                      ? 'Close editor for $name'
                      : 'Edit and test $name',
                ),
              ),
              OutlinedButton.icon(
                focusNode: _moveButton(row, 'up'),
                onPressed: index == 0 ? null : () => _move(index, -1),
                icon: const Icon(Icons.arrow_upward),
                label: Text('Move up', semanticsLabel: 'Move up: $name'),
              ),
              OutlinedButton.icon(
                focusNode: _moveButton(row, 'down'),
                onPressed: index == _patterns.length - 1
                    ? null
                    : () => _move(index, 1),
                icon: const Icon(Icons.arrow_downward),
                label: Text('Move down', semanticsLabel: 'Move down: $name'),
              ),
              OutlinedButton.icon(
                onPressed: () => _removePattern(row),
                icon: const Icon(Icons.delete_outline),
                label: Text('Remove', semanticsLabel: 'Remove $name'),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Use this pattern',
                    semanticsLabel: 'Use this pattern: $name',
                  ),
                  value: row.enabled,
                  onChanged: (v) => setState(() => row.enabled = v),
                ),
              ),
            ],
          ),
          if (open) ...[
            const SizedBox(height: 12),
            FieldWrap(
              children: [
                SettingsTextField(
                  label: 'Description',
                  controller: fields.controller(_p(row, 'label')),
                  focusNode: fields.focusNode(_p(row, 'label')),
                  numeric: false,
                ),
                SettingsDropdown<MatchTarget>(
                  label: 'Reads',
                  value: row.target,
                  items: [
                    for (final t in MatchTarget.values)
                      (t, matchTargetLabel(t)),
                  ],
                  onChanged: (v) =>
                      setState(() => row.target = v ?? row.target),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SettingsTextField(
              label: 'Regular expression',
              helper:
                  'Runs on upper-case text. One group captures the building, '
                  'another the room number.',
              controller: fields.controller(_p(row, 'regex')),
              focusNode: fields.focusNode(_p(row, 'regex')),
              numeric: false,
              monospace: true,
              width: 720,
              error: errors[_p(row, 'regex')],
            ),
            const SizedBox(height: 16),
            FieldWrap(
              children: [
                SettingsTextField(
                  label: 'Building group',
                  width: 200,
                  controller: fields.controller(_p(row, 'buildingGroup')),
                  focusNode: fields.focusNode(_p(row, 'buildingGroup')),
                  error: errors[_p(row, 'buildingGroup')],
                ),
                SettingsTextField(
                  label: 'Room group',
                  width: 200,
                  controller: fields.controller(_p(row, 'roomGroup')),
                  focusNode: fields.focusNode(_p(row, 'roomGroup')),
                  error: errors[_p(row, 'roomGroup')],
                ),
              ],
            ),
            _tester(context, row),
          ],
        ],
      ),
    );
  }

  Widget _linkRow({
    required int index,
    required List<_LinkRow> rows,
    required _LinkRow row,
    required String Function(_LinkRow, String) key,
    required String textLabel,
    required String textPart,
    required String what,
    required Map<String, String> errors,
    required List<(String, String)> buildings,
  }) {
    final textKey = key(row, textPart);
    final text = fields.text(textKey);
    final shown = text.trim().isEmpty ? '$what ${index + 1}' : text.trim();
    return Padding(
      key: ValueKey('$what-${row.row}'),
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        spacing: 16,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          SettingsTextField(
            label: textLabel,
            semanticLabel: '$textLabel, $what ${index + 1}',
            controller: fields.controller(textKey),
            focusNode: fields.focusNode(textKey),
            numeric: false,
            error: errors[textKey],
          ),
          SettingsDropdown<String>(
            label: 'Building',
            semanticLabel: 'Building for $shown',
            focusNode: fields.focusNode(key(row, 'building')),
            value: row.buildingId,
            items: buildings,
            error: errors[key(row, 'building')],
            onChanged: (v) => setState(() => row.buildingId = v),
          ),
          OutlinedButton.icon(
            onPressed: () => _removeLink(
              rows,
              row,
              (r) => key(r, textPart),
              (r) => key(r, 'building'),
            ),
            icon: const Icon(Icons.delete_outline),
            label: Text('Remove', semanticsLabel: 'Remove $shown'),
          ),
        ],
      ),
    );
  }

  /// The alias CSV import saves on its own, so it sits after Save.
  @override
  List<Widget> buildAfter(BuildContext context) => [
    const SizedBox(height: 24),
    AliasCsvImport(config: widget.config, files: widget.files),
  ];

  @override
  List<Widget> buildFields(BuildContext context, Map<String, String> errors) {
    final buildings = buildingChoices(widget.config);
    return [
      const SettingsNote(
        'Patterns read a building code and room number out of room names, '
        'hostnames and schedule locations. They are tried in order; the '
        'first match wins.',
      ),
      if (_patterns.isEmpty) const SettingsNote('No patterns.'),
      for (final (i, row) in _patterns.indexed)
        _patternItem(context, i, row, errors),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          focusNode: _addPatternButton,
          onPressed: _addPattern,
          icon: const Icon(Icons.add),
          label: const Text('Add pattern'),
        ),
      ),
      const SizedBox(height: 24),
      const Heading('Building aliases', level: 3),
      const SettingsNote(
        'Other spellings of a building name, such as the one a source uses.',
      ),
      if (_aliases.isEmpty) const SettingsNote('No aliases.'),
      for (final (i, row) in _aliases.indexed)
        _linkRow(
          index: i,
          rows: _aliases,
          row: row,
          key: _a,
          textLabel: 'Alias',
          textPart: 'alias',
          what: 'alias',
          errors: errors,
          buildings: buildings,
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          focusNode: _addAliasButton,
          onPressed: buildings.isEmpty
              ? null
              : () => _addLink(_aliases, (r) => _a(r, 'alias')),
          icon: const Icon(Icons.add),
          label: const Text('Add alias'),
        ),
      ),
      const SizedBox(height: 24),
      const Heading('Subnets by building', level: 3),
      const SettingsNote(
        'Devices in these subnets belong to the building when their names '
        'do not say.',
      ),
      if (_subnets.isEmpty) const SettingsNote('No subnets mapped.'),
      for (final (i, row) in _subnets.indexed)
        _linkRow(
          index: i,
          rows: _subnets,
          row: row,
          key: _s,
          textLabel: 'Subnet (CIDR)',
          textPart: 'cidr',
          what: 'subnet',
          errors: errors,
          buildings: buildings,
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          focusNode: _addSubnetButton,
          onPressed: buildings.isEmpty
              ? null
              : () => _addLink(_subnets, (r) => _s(r, 'cidr')),
          icon: const Icon(Icons.add),
          label: const Text('Add subnet'),
        ),
      ),
      if (buildings.isEmpty)
        const SettingsNote(
          'Add buildings in setup to map aliases and subnets.',
        ),
    ];
  }
}

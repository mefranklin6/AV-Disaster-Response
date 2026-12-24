import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/heading.dart';
import 'settings_form.dart';

/// The travel model and the dispatch solver, saved together.
typedef TravelAndDispatch = ({
  TravelSettings travel,
  DispatchSettings dispatch,
});

/// The choices for a building drop-down: ID and name with its code.
List<(String, String)> buildingChoices(AppConfig config) => [
  for (final b in config.buildings)
    (
      b.id,
      b.acronym == null || b.acronym!.isEmpty
          ? b.name
          : '${b.name} (${b.acronym})',
    ),
];

class _ServiceRow {
  _ServiceRow(this.id);
  final int id;
}

class _PairRow {
  _PairRow(this.id, {this.from, this.to, this.symmetric = true});
  final int id;
  String? from;
  String? to;
  bool symmetric;
}

/// "Travel and dispatch": walking speed, detour factor, minutes between
/// rooms, service minutes per device type, measured walking times between
/// buildings, and the planner's tuning.
class TravelSection extends SettingsFormSection {
  /// Creates the section.
  const TravelSection({super.key, required super.config});

  @override
  State<TravelSection> createState() => _TravelSectionState();
}

class _TravelSectionState
    extends SettingsFormState<TravelSection, TravelAndDispatch> {
  final List<_ServiceRow> _service = [];
  final List<_PairRow> _pairs = [];
  final _addServiceButton = FocusNode(debugLabel: 'Add device type');
  final _addPairButton = FocusNode(debugLabel: 'Add walking time');
  int _nextId = 0;

  @override
  void dispose() {
    _addServiceButton.dispose();
    _addPairButton.dispose();
    super.dispose();
  }

  /// Puts focus on [node] after the next frame, as the focused Remove
  /// button goes away with its row.
  void _focusAfterFrame(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.context != null) node.requestFocus();
    });
  }

  static const _travelFields = <(String, String, String?)>[
    ('walkingSpeedMps', 'Walking speed', 'metres per second'),
    ('detourFactor', 'Detour factor', 'times straight line'),
    ('perRoomMinutes', 'Between rooms in one building', 'minutes'),
    ('fallbackServiceMinutes', 'Service time, other device types', 'minutes'),
  ];

  static const _dispatchFields = <(String, String, String?, String)>[
    (
      'travelWeight',
      'Weight on walking time',
      null,
      'Higher values favour shorter walks over visiting urgent rooms first.',
    ),
    (
      'solverTimeBudgetMs',
      'Planning time limit',
      'milliseconds',
      'From 10 to 10000.',
    ),
    (
      'stickinessMinutes',
      'Cost of moving a room to another technician',
      'minutes',
      'Keeps plans steady when they are redone.',
    ),
    (
      'whileThereMaxExtraMinutes',
      'Most extra time for a nearby room',
      'minutes',
      'A "while you are there" room may add up to this much to a run.',
    ),
  ];

  @override
  String get title => 'Travel and dispatch';

  @override
  TravelAndDispatch get defaults =>
      (travel: const TravelSettings(), dispatch: const DispatchSettings());

  @override
  TravelAndDispatch savedFrom(AppConfig config) =>
      (travel: config.settings.travel, dispatch: config.settings.dispatch);

  String _typeKey(_ServiceRow r) => 'travel.serviceType.${r.id}';
  String _minutesKey(_ServiceRow r) => 'travel.serviceMinutes.${r.id}';
  String _pairKey(_PairRow r, String part) =>
      'travel.pairOverrides.${r.id}.$part';

  @override
  void load(TravelAndDispatch value) {
    final t = value.travel;
    final d = value.dispatch;
    fields
      ..set('travel.walkingSpeedMps', formatNumber(t.walkingSpeedMps))
      ..set('travel.detourFactor', formatNumber(t.detourFactor))
      ..set('travel.perRoomMinutes', formatNumber(t.perRoomMinutes))
      ..set(
        'travel.fallbackServiceMinutes',
        formatNumber(t.fallbackServiceMinutes),
      )
      ..set('dispatch.travelWeight', formatNumber(d.travelWeight))
      ..set('dispatch.solverTimeBudgetMs', '${d.solverTimeBudgetMs}')
      ..set('dispatch.stickinessMinutes', formatNumber(d.stickinessMinutes))
      ..set(
        'dispatch.whileThereMaxExtraMinutes',
        formatNumber(d.whileThereMaxExtraMinutes),
      );
    for (final r in _service) {
      fields
        ..remove(_typeKey(r))
        ..remove(_minutesKey(r));
    }
    for (final r in _pairs) {
      for (final part in ['minutes', 'from', 'to']) {
        fields.remove(_pairKey(r, part));
      }
    }
    _service.clear();
    _pairs.clear();
    for (final MapEntry(:key, :value) in t.defaultServiceMinutes.entries) {
      final row = _ServiceRow(_nextId++);
      _service.add(row);
      fields
        ..set(_typeKey(row), key)
        ..set(_minutesKey(row), formatNumber(value));
    }
    for (final o in t.pairOverrides) {
      final row = _PairRow(
        _nextId++,
        from: o.fromBuildingId,
        to: o.toBuildingId,
        symmetric: o.symmetric,
      );
      _pairs.add(row);
      fields.set(_pairKey(row, 'minutes'), formatNumber(o.minutes));
    }
  }

  @override
  DraftResult<TravelAndDispatch> read() {
    final r = FieldReader(fields);
    final service = <String, double>{};
    final seen = <String>{};
    for (final row in _service) {
      final type = fields.text(_typeKey(row)).trim();
      final minutes = r.decimal(_minutesKey(row));
      if (type.isEmpty) {
        r.errors[_typeKey(row)] = 'Enter a device type.';
      } else if (!seen.add(type.toLowerCase())) {
        r.errors[_typeKey(row)] = 'This device type is listed twice.';
      } else {
        service[type] = minutes;
      }
    }
    final pairs = <TravelOverride>[];
    for (final row in _pairs) {
      final minutes = r.decimal(_pairKey(row, 'minutes'));
      if (row.from == null) {
        r.errors[_pairKey(row, 'from')] = 'Choose a building.';
      }
      if (row.to == null) {
        r.errors[_pairKey(row, 'to')] = 'Choose a building.';
      } else if (row.to == row.from) {
        r.errors[_pairKey(row, 'to')] = 'Choose two different buildings.';
      }
      pairs.add(
        TravelOverride(
          fromBuildingId: row.from ?? '',
          toBuildingId: row.to ?? '',
          minutes: minutes,
          symmetric: row.symmetric,
        ),
      );
    }
    final travel = TravelSettings(
      walkingSpeedMps: r.decimal('travel.walkingSpeedMps'),
      detourFactor: r.decimal('travel.detourFactor'),
      perRoomMinutes: r.decimal('travel.perRoomMinutes'),
      fallbackServiceMinutes: r.decimal('travel.fallbackServiceMinutes'),
      defaultServiceMinutes: Map.unmodifiable(service),
      pairOverrides: List.unmodifiable(pairs),
    );
    final dispatch = DispatchSettings(
      travelWeight: r.decimal('dispatch.travelWeight'),
      solverTimeBudgetMs: r.whole('dispatch.solverTimeBudgetMs'),
      stickinessMinutes: r.decimal('dispatch.stickinessMinutes'),
      whileThereMaxExtraMinutes: r.decimal(
        'dispatch.whileThereMaxExtraMinutes',
      ),
    );
    return r.result((travel: travel, dispatch: dispatch));
  }

  @override
  List<ValidationIssue> check(TravelAndDispatch value) => [
    for (final i in value.travel.validate()) i.under('travel'),
    for (final i in value.dispatch.validate()) i.under('dispatch'),
  ];

  @override
  AppConfig apply(AppConfig config, TravelAndDispatch value) => config.copyWith(
    settings: config.settings.copyWith(
      travel: value.travel,
      dispatch: value.dispatch,
    ),
  );

  @override
  String? fieldFor(String path) {
    const service = 'travel.defaultServiceMinutes.';
    if (path.startsWith(service)) {
      final type = path.substring(service.length).toLowerCase();
      for (final row in _service) {
        if (fields.text(_typeKey(row)).trim().toLowerCase() == type) {
          return _minutesKey(row);
        }
      }
      return null;
    }
    final pair = RegExp(r'^travel\.pairOverrides\.(\d+)\.(\w+)$');
    if (pair.firstMatch(path) case final m?) {
      final i = int.parse(m.group(1)!);
      if (i >= _pairs.length) return null;
      final part = switch (m.group(2)) {
        'fromBuildingId' => 'from',
        'toBuildingId' => 'to',
        _ => 'minutes',
      };
      return _pairKey(_pairs[i], part);
    }
    return super.fieldFor(path);
  }

  void _addService() {
    setState(() {
      final row = _ServiceRow(_nextId++);
      _service.add(row);
      fields
        ..set(_typeKey(row), '')
        ..set(_minutesKey(row), '5');
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) fields.focusNode(_typeKey(_service.last)).requestFocus();
    });
  }

  void _removeService(_ServiceRow row) {
    setState(() {
      _service.remove(row);
      fields
        ..remove(_typeKey(row))
        ..remove(_minutesKey(row));
    });
    _focusAfterFrame(_addServiceButton);
  }

  void _addPair() {
    setState(() {
      final row = _PairRow(_nextId++);
      _pairs.add(row);
      fields.set(_pairKey(row, 'minutes'), '5');
    });
  }

  void _removePair(_PairRow row) {
    setState(() {
      _pairs.remove(row);
      for (final part in ['minutes', 'from', 'to']) {
        fields.remove(_pairKey(row, part));
      }
    });
    _focusAfterFrame(_addPairButton);
  }

  String _buildingName(String? id) {
    if (id == null) return 'no building';
    return widget.config.buildingById(id)?.name ?? id;
  }

  @override
  List<Widget> buildFields(BuildContext context, Map<String, String> errors) {
    final buildings = buildingChoices(widget.config);
    return [
      const SettingsNote(
        'The plan estimates walking time from the straight-line distance '
        'between building entrances, unless a measured time is set below.',
      ),
      FieldWrap(
        children: [
          for (final (key, label, unit) in _travelFields)
            SettingsTextField(
              label: label,
              controller: fields.controller('travel.$key'),
              focusNode: fields.focusNode('travel.$key'),
              suffix: unit,
              error: errors['travel.$key'],
            ),
        ],
      ),
      const SizedBox(height: 20),
      const Heading('Service time per device type', level: 3),
      const SettingsNote(
        'Minutes to check one device of each type. Types are matched '
        'without regard to case.',
      ),
      if (_service.isEmpty) const SettingsNote('No device types listed.'),
      for (final (i, row) in _service.indexed)
        Padding(
          key: ValueKey('service-${row.id}'),
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              SettingsTextField(
                label: 'Device type',
                semanticLabel: 'Device type, row ${i + 1}',
                numeric: false,
                controller: fields.controller(_typeKey(row)),
                focusNode: fields.focusNode(_typeKey(row)),
                error: errors[_typeKey(row)],
              ),
              SettingsTextField(
                label: 'Minutes',
                semanticLabel: 'Minutes, row ${i + 1}',
                width: 160,
                controller: fields.controller(_minutesKey(row)),
                focusNode: fields.focusNode(_minutesKey(row)),
                error: errors[_minutesKey(row)],
              ),
              OutlinedButton.icon(
                onPressed: () => _removeService(row),
                icon: const Icon(Icons.delete_outline),
                label: Text(
                  'Remove',
                  semanticsLabel: 'Remove device type row ${i + 1}',
                ),
              ),
            ],
          ),
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          focusNode: _addServiceButton,
          onPressed: _addService,
          icon: const Icon(Icons.add),
          label: const Text('Add device type'),
        ),
      ),
      const SizedBox(height: 20),
      const Heading('Measured walking times', level: 3),
      const SettingsNote(
        'Replaces the estimate between two buildings, such as across a '
        'road with one crossing.',
      ),
      if (buildings.length < 2)
        const SettingsNote('Add at least two buildings in setup first.'),
      if (_pairs.isEmpty) const SettingsNote('No measured walking times.'),
      for (final (i, row) in _pairs.indexed)
        Padding(
          key: ValueKey('pair-${row.id}'),
          padding: const EdgeInsets.only(bottom: 12),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              SettingsDropdown<String>(
                label: 'Building A',
                semanticLabel: 'Building A, walking time ${i + 1}',
                focusNode: fields.focusNode(_pairKey(row, 'from')),
                value: row.from,
                items: buildings,
                error: errors[_pairKey(row, 'from')],
                onChanged: (v) => setState(() => row.from = v),
              ),
              SettingsDropdown<String>(
                label: 'Building B',
                semanticLabel: 'Building B, walking time ${i + 1}',
                focusNode: fields.focusNode(_pairKey(row, 'to')),
                value: row.to,
                items: buildings,
                error: errors[_pairKey(row, 'to')],
                onChanged: (v) => setState(() => row.to = v),
              ),
              SettingsTextField(
                label: 'Minutes',
                semanticLabel: 'Minutes, walking time ${i + 1}',
                width: 160,
                controller: fields.controller(_pairKey(row, 'minutes')),
                focusNode: fields.focusNode(_pairKey(row, 'minutes')),
                error: errors[_pairKey(row, 'minutes')],
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 280),
                child: CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('Both directions'),
                  value: row.symmetric,
                  onChanged: (v) => setState(() => row.symmetric = v ?? true),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _removePair(row),
                icon: const Icon(Icons.delete_outline),
                label: Text(
                  'Remove',
                  semanticsLabel:
                      'Remove walking time ${_buildingName(row.from)} to '
                      '${_buildingName(row.to)}',
                ),
              ),
            ],
          ),
        ),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: OutlinedButton.icon(
          focusNode: _addPairButton,
          onPressed: buildings.length < 2 ? null : _addPair,
          icon: const Icon(Icons.add),
          label: const Text('Add walking time'),
        ),
      ),
      const SizedBox(height: 20),
      const Heading('Dispatch planner', level: 3),
      const SizedBox(height: 8),
      FieldWrap(
        children: [
          for (final (key, label, unit, help) in _dispatchFields)
            SettingsTextField(
              label: label,
              controller: fields.controller('dispatch.$key'),
              focusNode: fields.focusNode('dispatch.$key'),
              suffix: unit,
              helper: help,
              error: errors['dispatch.$key'],
            ),
        ],
      ),
    ];
  }
}

import 'package:adr_core/adr_core.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../../state/incident_command_state.dart';
import '../../widgets/heading.dart';
import 'incident_logic.dart';
import 'incident_widgets.dart';

/// The most technicians the count field accepts.
const int maxTechnicians = 50;

/// How many technicians are on duty, their labels, start places and
/// availability, and the Plan / Replan button.
class TechniciansSection extends StatefulWidget {
  /// Creates the section. [onStartChanged] is called when the commander
  /// changes a technician's start place.
  const TechniciansSection({super.key, this.onStartChanged});

  /// Called after a start place changes.
  final VoidCallback? onStartChanged;

  @override
  State<TechniciansSection> createState() => _TechniciansSectionState();
}

class _TechniciansSectionState extends State<TechniciansSection>
    with SectionActions {
  final TextEditingController _count = TextEditingController();
  final FocusNode _countFocus = FocusNode(debugLabel: 'Technician count');
  String? _countError;

  @override
  void initState() {
    super.initState();
    _countFocus.addListener(() {
      if (!_countFocus.hasFocus) _commitCount();
    });
  }

  @override
  void dispose() {
    _count.dispose();
    _countFocus.dispose();
    super.dispose();
  }

  IncidentCommandState get _state => context.read<IncidentCommandState>();

  int get _current => _state.current?.technicians.length ?? 0;

  /// One fewer from the buttons or the Down arrow: nothing below zero.
  void _fewer(int shown) {
    if (shown > 0) _setCount(shown - 1);
  }

  Future<void> _setCount(int n) async {
    if (n < 0 || n > maxTechnicians) {
      setState(
        () => _countError = 'Enter a whole number from 0 to $maxTechnicians.',
      );
      return;
    }
    setState(() => _countError = null);
    if (n == _current) return;
    final state = _state;
    // Fewer: remove from the end of the shown order. (setTechnicianCount
    // keeps the first entries of the incident's own list, which is in the
    // order technicians joined, not the shown order.)
    Future<void> shrink() async {
      final shown = orderedTechnicians(state.current?.technicians ?? []);
      for (final t in shown.skip(n).toList().reversed) {
        await state.removeTechnician(t.id);
      }
    }

    final ok = await act(
      n > _current ? () => state.setTechnicianCount(n) : shrink,
    );
    if (ok && mounted) _count.text = '$n';
  }

  void _commitCount() {
    if (!mounted) return;
    final n = int.tryParse(_count.text.trim());
    if (n == null) {
      setState(
        () => _countError = 'Enter a whole number from 0 to $maxTechnicians.',
      );
      return;
    }
    _setCount(n);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<IncidentCommandState>();
    final config = context.watch<AppConfigState?>()?.config;
    final incident = state.current!;
    final techs = orderedTechnicians(incident.technicians);
    if (!_countFocus.hasFocus && _countError == null) {
      final text = '${techs.length}';
      if (_count.text != text) _count.text = text;
    }
    final available = techs.where((t) => t.available).length;
    final needVisit = state
        .jobs()
        .where(
          (j) =>
              j.state != RoomWorkState.done && j.state != RoomWorkState.blocked,
        )
        .length;
    final hasPlan = state.plans != null;
    return IncidentCard(
      title: 'Technicians',
      children: [
        const Text(
          'Labels appear in run sheets and exports. Use roles or numbers, '
          'or first names only if your policy allows.',
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) => Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton.icon(
                onPressed: () => _fewer(techs.length),
                icon: const Icon(Icons.remove),
                label: const Text('One fewer'),
              ),
              SizedBox(
                width: fieldWidth(context, constraints.maxWidth, 220),
                child: CallbackShortcuts(
                  bindings: {
                    const SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                        _setCount(techs.length + 1),
                    const SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                        _fewer(techs.length),
                  },
                  child: TextField(
                    controller: _count,
                    focusNode: _countFocus,
                    keyboardType: TextInputType.number,
                    inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                    decoration: InputDecoration(
                      labelText: 'Technicians on duty',
                      helperText: 'Up and Down arrows change it',
                      helperMaxLines: 3,
                      errorText: _countError,
                      errorMaxLines: 3,
                    ),
                    onSubmitted: (_) => _commitCount(),
                  ),
                ),
              ),
              OutlinedButton.icon(
                onPressed: () => _setCount(techs.length + 1),
                icon: const Icon(Icons.add),
                label: const Text('One more'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        if (techs.isEmpty)
          const Text('No technicians yet. Add at least one to make a plan.')
        else
          LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              final base = 300 * textScaleOf(context);
              final n = ((width + 12) / (base + 12)).floor().clamp(1, 4);
              final cardWidth = (width - 12 * (n - 1)) / n;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  for (final t in techs)
                    SizedBox(
                      width: cardWidth,
                      child: FocusTraversalGroup(
                        child: _TechnicianCard(
                          key: ValueKey(t.id),
                          technician: t,
                          config: config,
                          onSave: (next, {bool startChanged = false}) async {
                            final ok = await act(
                              () => state.upsertTechnician(next),
                            );
                            if (ok && startChanged) {
                              widget.onStartChanged?.call();
                            }
                            return ok;
                          },
                          onRemove: () =>
                              act(() => state.removeTechnician(t.id)),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        const SizedBox(height: 12),
        Text(
          '${PlainText.count(available, 'technician')} available, '
          '${PlainText.count(needVisit, 'room')} to visit.',
        ),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: FilledButton.icon(
            onPressed: () {
              if (!state.busy) act(state.replan);
            },
            icon: const Icon(Icons.route_outlined),
            label: Text(hasPlan ? 'Replan' : 'Plan'),
          ),
        ),
        if (actionError case final error?) InlineError(error),
      ],
    );
  }
}

typedef _SaveTechnician = Future<bool> Function(
  Technician next, {
  bool startChanged,
});

class _TechnicianCard extends StatefulWidget {
  const _TechnicianCard({
    super.key,
    required this.technician,
    required this.config,
    required this.onSave,
    required this.onRemove,
  });

  final Technician technician;
  final AppConfig? config;
  final _SaveTechnician onSave;
  final VoidCallback onRemove;

  @override
  State<_TechnicianCard> createState() => _TechnicianCardState();
}

class _TechnicianCardState extends State<_TechnicianCard> {
  late final TextEditingController _label = TextEditingController(
    text: widget.technician.label,
  );
  final FocusNode _labelFocus = FocusNode(debugLabel: 'Technician label');

  // No changing key on the start field: a new field would drop keyboard
  // focus after a choice. It follows the saved start through its initial
  // value, and is reset when saving fails.
  final GlobalKey<FormFieldState<String>> _startField = GlobalKey();
  String? _labelError;

  @override
  void initState() {
    super.initState();
    _labelFocus.addListener(() {
      if (!_labelFocus.hasFocus) _commitLabel();
    });
  }

  @override
  void didUpdateWidget(_TechnicianCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_labelFocus.hasFocus &&
        _labelError == null &&
        _label.text != widget.technician.label) {
      _label.text = widget.technician.label;
    }
  }

  @override
  void dispose() {
    _label.dispose();
    _labelFocus.dispose();
    super.dispose();
  }

  void _commitLabel() {
    if (!mounted) return;
    final text = PlainText.clean(_label.text, singleLine: true);
    if (text.isEmpty) {
      setState(() => _labelError = 'Enter a label, such as Tech 1.');
      return;
    }
    if (text.length > 40) {
      setState(() => _labelError = 'Use 40 characters or fewer.');
      return;
    }
    setState(() => _labelError = null);
    if (text == widget.technician.label) return;
    widget.onSave(widget.technician.copyWith(label: text));
  }

  static const String _defaultKey = 'default';

  String _startKey(Technician t, AppConfig? config) {
    final start = t.start;
    switch (start) {
      case StartAtPlace(:final placeId):
        return 'place:$placeId';
      case StartAtPoint(:final point):
        for (final b in config?.buildings ?? const <Building>[]) {
          if (b.travelPoint == point) return 'building:${b.id}';
        }
        return 'point';
      case null:
        return _defaultKey;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.technician;
    final config = widget.config;
    final names = config == null ? null : PlaceNames(config);
    final shops = config?.campus?.shopLocations ?? const <NamedPlace>[];
    final buildings = [
      for (final b in config?.buildings ?? const <Building>[])
        if (b.travelPoint != null) b,
    ]..sort((a, b) => a.name.compareTo(b.name));
    final key = _startKey(t, config);
    final items = <DropdownMenuItem<String>>[
      if (shops.isEmpty)
        const DropdownMenuItem(
          value: _defaultKey,
          child: Text('Campus default'),
        ),
      for (final s in shops)
        DropdownMenuItem(value: 'place:${s.id}', child: Text(s.label)),
      for (final b in buildings)
        DropdownMenuItem(value: 'building:${b.id}', child: Text(b.name)),
      if (key == 'point')
        const DropdownMenuItem(value: 'point', child: Text('A map point')),
    ];
    final selected = items.any((i) => i.value == key)
        ? key
        : (shops.isEmpty ? _defaultKey : 'place:${shops.first.id}');
    final here = t.currentBuildingId;
    return OutlinedBox(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Heading(t.label, level: 3),
          const SizedBox(height: 8),
          TextField(
            controller: _label,
            focusNode: _labelFocus,
            maxLength: 40,
            decoration: InputDecoration(
              labelText: 'Label',
              errorText: _labelError,
              errorMaxLines: 3,
              counterText: '',
            ),
            onSubmitted: (_) => _commitLabel(),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            key: _startField,
            initialValue: selected,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Starts from'),
            items: items,
            onChanged: (value) async {
              if (value == null || value == selected) return;
              Technician next;
              if (value.startsWith('place:')) {
                next = t.copyWith(
                  start: TechnicianStart.place(value.substring(6)),
                  clearPosition: true,
                );
              } else if (value.startsWith('building:')) {
                final b = config?.buildingById(value.substring(9));
                final point = b?.travelPoint;
                if (point == null) return;
                next = t.copyWith(
                  start: TechnicianStart.point(point),
                  clearPosition: true,
                );
              } else {
                next = t.copyWith(clearStart: true, clearPosition: true);
              }
              final ok = await widget.onSave(next, startChanged: true);
              if (!ok && mounted) _startField.currentState?.reset();
            },
          ),
          if (here != null) ...[
            const SizedBox(height: 8),
            Text('Last seen in ${names?.building(here) ?? here}.'),
          ],
          const SizedBox(height: 4),
          SwitchListTile(
            value: t.available,
            contentPadding: EdgeInsets.zero,
            // The name says whose switch it is; it starts with the
            // visible word (WCAG 2.5.3).
            title: Text('Available', semanticsLabel: 'Available, ${t.label}'),
            onChanged: (v) => widget.onSave(t.copyWith(available: v)),
          ),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton.icon(
              onPressed: widget.onRemove,
              icon: const Icon(Icons.person_remove_outlined),
              label: Text('Remove ${t.label}'),
            ),
          ),
        ],
      ),
    );
  }
}

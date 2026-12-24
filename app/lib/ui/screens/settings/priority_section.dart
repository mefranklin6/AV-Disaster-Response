import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/status_chip.dart';
import '../../widgets/heading.dart';
import 'settings_form.dart';

/// "Schedule priority": the two thresholds, what an unknown schedule
/// counts as, headcount, and the planner weight of each level. The P1 to
/// P5 rules are written out and follow the values as they are typed.
class PrioritySection extends SettingsFormSection {
  /// Creates the section.
  const PrioritySection({super.key, required super.config});

  @override
  State<PrioritySection> createState() => _PrioritySectionState();
}

class _PrioritySectionState
    extends SettingsFormState<PrioritySection, PrioritySettings> {
  int _unknown = 5;
  bool _headcount = false;

  @override
  String get title => 'Schedule priority';

  @override
  PrioritySettings get defaults => const PrioritySettings();

  @override
  PrioritySettings savedFrom(AppConfig config) => config.settings.priority;

  @override
  void load(PrioritySettings value) {
    _unknown = value.unknownSchedulePriority.clamp(1, 5);
    _headcount = value.useHeadcount;
    fields
      ..set(
        'priority.inSessionRemainingMinutes',
        '${value.inSessionRemainingMinutes}',
      )
      ..set('priority.startsWithinMinutes', '${value.startsWithinMinutes}');
    for (var level = 1; level <= 5; level++) {
      final w = value.plannerWeights[level];
      fields.set(
        'priority.plannerWeights.$level',
        w == null ? '' : formatNumber(w),
      );
    }
  }

  @override
  DraftResult<PrioritySettings> read() {
    final r = FieldReader(fields);
    return r.result(
      PrioritySettings(
        inSessionRemainingMinutes: r.whole(
          'priority.inSessionRemainingMinutes',
        ),
        startsWithinMinutes: r.whole('priority.startsWithinMinutes'),
        unknownSchedulePriority: _unknown,
        useHeadcount: _headcount,
        plannerWeights: {
          for (var level = 1; level <= 5; level++)
            level: r.decimal('priority.plannerWeights.$level'),
        },
      ),
    );
  }

  @override
  List<ValidationIssue> check(PrioritySettings value) => [
    for (final i in value.validate()) i.under('priority'),
  ];

  @override
  AppConfig apply(AppConfig config, PrioritySettings value) =>
      config.copyWith(settings: config.settings.copyWith(priority: value));

  static List<String> rules(int remaining, int within) => [
    'In session, with more than $remaining minutes left.',
    'In session, with $remaining minutes or less left.',
    'Next class starts within $within minutes.',
    'Next class is later today.',
    'Nothing left today.',
  ];

  @override
  List<Widget> buildFields(BuildContext context, Map<String, String> errors) {
    final remaining =
        parseWhole(fields.text('priority.inSessionRemainingMinutes')) ??
        loaded.inSessionRemainingMinutes;
    final within =
        parseWhole(fields.text('priority.startsWithinMinutes')) ??
        loaded.startsWithinMinutes;
    final textTheme = Theme.of(context).textTheme;
    return [
      const SettingsNote(
        'Each room gets a priority from its class schedule for today. P1 is '
        'the most urgent.',
      ),
      for (final (i, rule) in rules(remaining, within).indexed)
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip.priority(Priority.of(i + 1)),
              Text(rule, style: textTheme.bodyMedium),
            ],
          ),
        ),
      Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(
          'Rooms with no readable schedule count as P$_unknown.',
          style: textTheme.bodyMedium,
        ),
      ),
      const SizedBox(height: 12),
      FieldWrap(
        children: [
          SettingsTextField(
            label: 'In session: minutes left for P1',
            controller: fields.controller('priority.inSessionRemainingMinutes'),
            focusNode: fields.focusNode('priority.inSessionRemainingMinutes'),
            suffix: 'minutes',
            error: errors['priority.inSessionRemainingMinutes'],
          ),
          SettingsTextField(
            label: 'Starts within, for P3',
            controller: fields.controller('priority.startsWithinMinutes'),
            focusNode: fields.focusNode('priority.startsWithinMinutes'),
            suffix: 'minutes',
            error: errors['priority.startsWithinMinutes'],
          ),
          SettingsDropdown<int>(
            label: 'Unknown schedule counts as',
            value: _unknown,
            items: [for (var l = 1; l <= 5; l++) (l, 'P$l (priority $l)')],
            onChanged: (v) => setState(() => _unknown = v ?? _unknown),
            error: errors['priority.unknownSchedulePriority'],
          ),
        ],
      ),
      const SizedBox(height: 8),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Use headcount'),
        subtitle: const Text(
          'Rooms with more people booked get more weight in the plan. '
          'Headcount only ever raises a room\'s weight.',
        ),
        value: _headcount,
        onChanged: (v) => setState(() => _headcount = v),
      ),
      const SizedBox(height: 12),
      const Heading('Planner weight per priority', level: 3),
      const SettingsNote(
        'How much the dispatch plan favours each level. Higher numbers are '
        'visited sooner.',
      ),
      FieldWrap(
        children: [
          for (var level = 1; level <= 5; level++)
            SettingsTextField(
              label: 'P$level weight',
              semanticLabel: 'Priority $level weight',
              width: 160,
              controller: fields.controller('priority.plannerWeights.$level'),
              focusNode: fields.focusNode('priority.plannerWeights.$level'),
              error: errors['priority.plannerWeights.$level'],
            ),
        ],
      ),
      if (errors['priority.plannerWeights'] case final e?) ...[
        const SizedBox(height: 8),
        SettingsMessage(e, isError: true),
      ],
    ];
  }

  @override
  String? fieldFor(String path) =>
      path == 'priority.plannerWeights' ? null : super.fieldFor(path);
}

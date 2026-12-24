import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/status_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/heading.dart';
import 'settings_form.dart';

/// Writes [seconds] as words, such as "2 minutes" or "1 hour 30 minutes".
String describeSeconds(int seconds) {
  if (seconds < 60) return seconds == 1 ? '1 second' : '$seconds seconds';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  String part(int n, String unit) => n == 1 ? '1 $unit' : '$n ${unit}s';
  return [
    if (h > 0) part(h, 'hour'),
    if (m > 0) part(m, 'minute'),
    if (s > 0) part(s, 'second'),
  ].join(' ');
}

/// "Polling": how often each kind of source is read, normally and during
/// an incident. Every interval is at least five seconds.
class PollingSection extends SettingsFormSection {
  /// Creates the section.
  const PollingSection({super.key, required super.config});

  @override
  State<PollingSection> createState() => _PollingSectionState();
}

class _PollingSectionState
    extends SettingsFormState<PollingSection, PollingSettings> {
  @override
  String get title => 'Polling';

  @override
  PollingSettings get defaults => const PollingSettings();

  @override
  PollingSettings savedFrom(AppConfig config) => config.settings.polling;

  /// The kinds shown: every known kind, then any others already saved.
  List<SourceKind> get _kinds => [
    ...SourceKind.values,
    for (final k in {
      ...loaded.normalIntervals.keys,
      ...loaded.incidentIntervals.keys,
    })
      if (!SourceKind.values.contains(k)) k,
  ];

  @override
  void load(PollingSettings value) {
    for (final kind in _kindsOf(value)) {
      fields
        ..set(
          'polling.normalSeconds.${kind.name}',
          '${value.intervalFor(kind).inSeconds}',
        )
        ..set(
          'polling.incidentSeconds.${kind.name}',
          '${value.intervalFor(kind, incident: true).inSeconds}',
        );
    }
    fields
      ..set(
        'polling.fallbackNormalSeconds',
        '${value.fallbackNormalInterval.inSeconds}',
      )
      ..set(
        'polling.fallbackIncidentSeconds',
        '${value.fallbackIncidentInterval.inSeconds}',
      )
      ..set('polling.staleAfterMissedPolls', '${value.staleAfterMissedPolls}');
  }

  List<SourceKind> _kindsOf(PollingSettings value) => [
    ...SourceKind.values,
    for (final k in {
      ...value.normalIntervals.keys,
      ...value.incidentIntervals.keys,
    })
      if (!SourceKind.values.contains(k)) k,
  ];

  @override
  DraftResult<PollingSettings> read() {
    final r = FieldReader(fields);
    final normal = <SourceKind, Duration>{};
    final incident = <SourceKind, Duration>{};
    for (final kind in _kinds) {
      normal[kind] = Duration(
        seconds: r.whole('polling.normalSeconds.${kind.name}'),
      );
      incident[kind] = Duration(
        seconds: r.whole('polling.incidentSeconds.${kind.name}'),
      );
    }
    // Every known kind is saved explicitly; [same] compares by interval.
    return r.result(
      PollingSettings(
        normalIntervals: Map.unmodifiable(normal),
        incidentIntervals: Map.unmodifiable(incident),
        fallbackNormalInterval: Duration(
          seconds: r.whole('polling.fallbackNormalSeconds'),
        ),
        fallbackIncidentInterval: Duration(
          seconds: r.whole('polling.fallbackIncidentSeconds'),
        ),
        staleAfterMissedPolls: r.whole('polling.staleAfterMissedPolls'),
      ),
    );
  }

  /// Equal when every kind polls at the same interval, whether the saved
  /// value lists it or falls back to the default.
  @override
  bool same(PollingSettings a, PollingSettings b) {
    for (final kind in _kinds) {
      if (a.intervalFor(kind) != b.intervalFor(kind)) return false;
      if (a.intervalFor(kind, incident: true) !=
          b.intervalFor(kind, incident: true)) {
        return false;
      }
    }
    return a.fallbackNormalInterval == b.fallbackNormalInterval &&
        a.fallbackIncidentInterval == b.fallbackIncidentInterval &&
        a.staleAfterMissedPolls == b.staleAfterMissedPolls;
  }

  @override
  List<ValidationIssue> check(PollingSettings value) => [
    for (final i in value.validate()) i.under('polling'),
  ];

  @override
  AppConfig apply(AppConfig config, PollingSettings value) =>
      config.copyWith(settings: config.settings.copyWith(polling: value));

  Widget _field(
    String key,
    String label,
    String spoken,
    Map<String, String> errors,
  ) {
    final seconds = parseWhole(fields.text(key));
    return SettingsTextField(
      label: label,
      semanticLabel: spoken,
      width: 240,
      controller: fields.controller(key),
      focusNode: fields.focusNode(key),
      suffix: 'seconds',
      helper: seconds != null && seconds > 0 ? describeSeconds(seconds) : null,
      error: errors[key],
    );
  }

  @override
  List<Widget> buildAfter(BuildContext context) => const [MonitoringControl()];

  @override
  List<Widget> buildFields(BuildContext context, Map<String, String> errors) {
    return [
      const SettingsNote(
        'How often each kind of source is read. During an incident the '
        'app reads faster. The shortest interval is 5 seconds.',
      ),
      for (final kind in _kinds) ...[
        Heading(kind.label, level: 3),
        const SizedBox(height: 8),
        FieldWrap(
          children: [
            _field(
              'polling.normalSeconds.${kind.name}',
              'Normally',
              '${kind.label}, normally, seconds',
              errors,
            ),
            _field(
              'polling.incidentSeconds.${kind.name}',
              'During an incident',
              '${kind.label}, during an incident, seconds',
              errors,
            ),
          ],
        ),
        const SizedBox(height: 16),
      ],
      const Heading('Other sources and stale data', level: 3),
      const SizedBox(height: 8),
      FieldWrap(
        children: [
          _field(
            'polling.fallbackNormalSeconds',
            'Other kinds, normally',
            'Other kinds, normally, seconds',
            errors,
          ),
          _field(
            'polling.fallbackIncidentSeconds',
            'Other kinds, during an incident',
            'Other kinds, during an incident, seconds',
            errors,
          ),
          SettingsTextField(
            label: 'Missed polls before data is stale',
            width: 240,
            controller: fields.controller('polling.staleAfterMissedPolls'),
            focusNode: fields.focusNode('polling.staleAfterMissedPolls'),
            suffix: 'polls',
            helper: 'Devices then show as Unknown.',
            error: errors['polling.staleAfterMissedPolls'],
          ),
        ],
      ),
    ];
  }
}

/// Pauses and resumes monitoring from the window, as the tray menu does:
/// while paused, no source is polled. The button keeps focus and the new
/// state is spoken. Nothing shows without a [StatusState].
class MonitoringControl extends StatelessWidget {
  /// Creates the control.
  const MonitoringControl({super.key});

  @override
  Widget build(BuildContext context) {
    final status = context.watch<StatusState?>();
    if (status == null) return const SizedBox.shrink();
    final paused = status.monitoringPaused;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 24),
        const Heading('Monitoring', level: 3),
        const SizedBox(height: 8),
        Text(
          paused
              ? 'Monitoring is paused: no source is read until you resume it.'
              : 'Monitoring is on: sources are read at the intervals above.',
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () {
            if (paused) {
              status.resumeMonitoring();
              Announcer.announceNow(context, 'Monitoring resumed.');
            } else {
              status.pauseMonitoring();
              Announcer.announceNow(context, 'Monitoring paused.');
            }
          },
          icon: Icon(paused ? Icons.play_arrow : Icons.pause),
          label: Text(paused ? 'Resume monitoring' : 'Pause monitoring'),
        ),
      ],
    );
  }
}

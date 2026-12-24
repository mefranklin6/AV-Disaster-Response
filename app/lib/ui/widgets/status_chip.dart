// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/contrast.dart';

/// How a state is drawn. The colour only supports the icon and the word
/// (WCAG 1.4.1).
enum Tone {
  /// Working as expected.
  good,

  /// No reading, not started, or turned off.
  neutral,

  /// In hand, such as assigned work.
  info,

  /// Needs a look, such as partial data or a suspected incident.
  attention,

  /// Down or failing.
  alert,
}

/// The fill and foreground colours of [tone] in [cs].
///
/// The foreground is used for the icon, the word and the border, so the
/// border reaches the same contrast as the text.
(Color background, Color foreground) toneColors(ColorScheme cs, Tone tone) =>
    switch (tone) {
      Tone.good => (cs.primaryContainer, cs.onPrimaryContainer),
      Tone.neutral => (cs.surfaceContainerHighest, cs.onSurface),
      Tone.info => (cs.secondaryContainer, cs.onSecondaryContainer),
      Tone.attention => (cs.tertiaryContainer, cs.onTertiaryContainer),
      Tone.alert => (cs.errorContainer, cs.onErrorContainer),
    };

/// The border colour for a chip, marker or banner of [tone] in [cs].
///
/// Normally the foreground colour. In the high-contrast themes some
/// foregrounds equal the page background (white text on a dark fill on a
/// white page), so the border falls back to [ColorScheme.onSurface] there.
/// Either way the border reaches 3:1 against every surface it sits on
/// (WCAG 1.4.11).
Color toneBorder(ColorScheme cs, Tone tone) {
  final (_, fg) = toneColors(cs, tone);
  final surfaces = [
    cs.surface,
    cs.surfaceContainerLow,
    cs.surfaceContainer,
    cs.surfaceContainerHigh,
  ];
  final ok = surfaces.every((s) => contrastRatio(fg, s) >= 3);
  return ok ? fg : cs.onSurface;
}

/// What a [StatusChip] shows: an icon, a word and a tone.
@immutable
class StatusSpec {
  /// Creates a spec. [semanticLabel] replaces [label] for screen readers
  /// when the visible word is an abbreviation, such as "P1".
  const StatusSpec(this.label, this.icon, this.tone, {this.semanticLabel});

  /// The visible word.
  final String label;

  /// The icon shown before the word.
  final IconData icon;

  /// The colour family.
  final Tone tone;

  /// The spoken name, when it differs from [label].
  final String? semanticLabel;

  @override
  bool operator ==(Object other) =>
      other is StatusSpec &&
      other.label == label &&
      other.icon == icon &&
      other.tone == tone &&
      other.semanticLabel == semanticLabel;

  @override
  int get hashCode => Object.hash(label, icon, tone, semanticLabel);
}

/// The word, icon and tone for every [DeviceState].
StatusSpec deviceStateSpec(DeviceState state) => switch (state) {
  DeviceState.online => const StatusSpec(
    'Online',
    Icons.check_circle_outline,
    Tone.good,
  ),
  DeviceState.offline => const StatusSpec(
    'Offline',
    Icons.cancel_outlined,
    Tone.alert,
  ),
  DeviceState.degraded => const StatusSpec(
    'Degraded',
    Icons.warning_amber,
    Tone.attention,
  ),
  DeviceState.unknown => const StatusSpec(
    'Unknown',
    Icons.help_outline,
    Tone.neutral,
  ),
  DeviceState.conflict => const StatusSpec(
    'Sources disagree',
    Icons.compare_arrows,
    Tone.attention,
  ),
};

/// The word, icon and tone for every [SourceStatus].
StatusSpec sourceStatusSpec(SourceStatus status) => switch (status) {
  SourceStatus.neverRun => const StatusSpec(
    'Not checked yet',
    Icons.schedule,
    Tone.neutral,
  ),
  SourceStatus.ok => const StatusSpec(
    'OK',
    Icons.check_circle_outline,
    Tone.good,
  ),
  SourceStatus.degraded => const StatusSpec(
    'Partial data',
    Icons.warning_amber,
    Tone.attention,
  ),
  SourceStatus.unreachable => const StatusSpec(
    'Unreachable',
    Icons.cloud_off,
    Tone.alert,
  ),
  SourceStatus.authFailed => const StatusSpec(
    'Sign-in failed',
    Icons.lock_outline,
    Tone.alert,
  ),
  SourceStatus.misconfigured => const StatusSpec(
    'Invalid settings',
    Icons.settings_outlined,
    Tone.alert,
  ),
  SourceStatus.disabled => const StatusSpec(
    'Turned off',
    Icons.toggle_off_outlined,
    Tone.neutral,
  ),
};

/// The word, icon and tone for a [Priority], P1 to P5 or unknown.
StatusSpec prioritySpec(Priority priority) => switch (priority.level) {
  1 => const StatusSpec(
    'P1',
    Icons.looks_one_outlined,
    Tone.alert,
    semanticLabel: 'Priority 1',
  ),
  2 => const StatusSpec(
    'P2',
    Icons.looks_two_outlined,
    Tone.attention,
    semanticLabel: 'Priority 2',
  ),
  3 => const StatusSpec(
    'P3',
    Icons.looks_3_outlined,
    Tone.info,
    semanticLabel: 'Priority 3',
  ),
  4 => const StatusSpec(
    'P4',
    Icons.looks_4_outlined,
    Tone.neutral,
    semanticLabel: 'Priority 4',
  ),
  5 => const StatusSpec(
    'P5',
    Icons.looks_5_outlined,
    Tone.neutral,
    semanticLabel: 'Priority 5',
  ),
  _ => const StatusSpec('Priority unknown', Icons.help_outline, Tone.neutral),
};

/// The word, icon and tone for every [IncidentState].
StatusSpec incidentStateSpec(IncidentState state) => switch (state) {
  IncidentState.suspected => const StatusSpec(
    'Suspected',
    Icons.report_outlined,
    Tone.attention,
  ),
  IncidentState.active => const StatusSpec(
    'Active',
    Icons.crisis_alert,
    Tone.alert,
  ),
  IncidentState.recovering => const StatusSpec(
    'Recovering',
    Icons.trending_up,
    Tone.info,
  ),
  IncidentState.closed => const StatusSpec(
    'Closed',
    Icons.check_circle_outline,
    Tone.neutral,
  ),
};

/// The word, icon and tone for every [RoomWorkState].
StatusSpec roomWorkSpec(RoomWorkState state) => switch (state) {
  RoomWorkState.pending => const StatusSpec(
    'Not assigned',
    Icons.radio_button_unchecked,
    Tone.neutral,
  ),
  RoomWorkState.assigned => const StatusSpec(
    'Assigned',
    Icons.assignment_ind_outlined,
    Tone.info,
  ),
  RoomWorkState.inProgress => const StatusSpec(
    'In progress',
    Icons.construction,
    Tone.attention,
  ),
  RoomWorkState.done => const StatusSpec('Done', Icons.task_alt, Tone.good),
  RoomWorkState.blocked => const StatusSpec('Blocked', Icons.block, Tone.alert),
};

/// A state shown as an icon, a word and a solid border, never colour alone
/// (WCAG 1.4.1, 1.4.11).
///
/// Use the named constructors for the domain states so every screen uses
/// the same words (WCAG 3.2.4).
class StatusChip extends StatelessWidget {
  /// Creates a chip from its parts.
  const StatusChip({
    super.key,
    required this.label,
    required this.icon,
    required this.tone,
    this.semanticLabel,
  });

  /// Creates a chip from a [StatusSpec].
  StatusChip.spec(StatusSpec spec, {super.key})
    : label = spec.label,
      icon = spec.icon,
      tone = spec.tone,
      semanticLabel = spec.semanticLabel;

  /// A device's fused state.
  StatusChip.device(DeviceState state, {Key? key})
    : this.spec(deviceStateSpec(state), key: key);

  /// A data source's health.
  StatusChip.source(SourceStatus status, {Key? key})
    : this.spec(sourceStatusSpec(status), key: key);

  /// A room's priority.
  StatusChip.priority(Priority priority, {Key? key})
    : this.spec(prioritySpec(priority), key: key);

  /// An incident's state.
  StatusChip.incident(IncidentState state, {Key? key})
    : this.spec(incidentStateSpec(state), key: key);

  /// A room's work state during an incident.
  StatusChip.roomWork(RoomWorkState state, {Key? key})
    : this.spec(roomWorkSpec(state), key: key);

  /// The visible word.
  final String label;

  /// The icon before the word. It is hidden from screen readers.
  final IconData icon;

  /// The colour family.
  final Tone tone;

  /// The spoken name, when it differs from [label].
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (bg, fg) = toneColors(cs, tone);
    final chip = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: toneBorder(cs, tone), width: 1.5),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              style: TextStyle(color: fg, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    final spoken = semanticLabel;
    if (spoken == null) return chip;
    return Semantics(
      container: true,
      label: spoken,
      excludeSemantics: true,
      child: chip,
    );
  }
}

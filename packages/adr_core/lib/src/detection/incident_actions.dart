import '../model/device.dart';
import '../model/incident.dart';
import 'detection_result.dart';
import 'fact_text.dart';

/// Opens incidents and moves them through their life cycle, writing a
/// timeline entry for every state change.
///
/// Every function is pure: the caller supplies the incident ID and the
/// time. Timeline text states facts and never holds personal data.
abstract final class IncidentActions {
  /// Every non-retired device in [devices] whose fused status is offline.
  /// Devices with no status are unknown, never offline.
  static Set<String> currentOfflineDeviceIds(
    Iterable<Device> devices,
    Map<String, FusedStatus> statuses,
  ) => {
    for (final device in devices)
      if (!device.retired && statuses[device.id]?.state == DeviceState.offline)
        device.id,
  };

  /// The display name of [state], such as `Active`.
  static String stateLabel(IncidentState state) => switch (state) {
    IncidentState.suspected => 'Suspected',
    IncidentState.active => 'Active',
    IncidentState.recovering => 'Recovering',
    IncidentState.closed => 'Closed',
  };

  /// An incident the commander declares by hand: state active, with a
  /// [ManualTrigger], covering [offlineDeviceIds] (see
  /// [currentOfflineDeviceIds]).
  static Incident declare({
    required String id,
    required DateTime now,
    required Set<String> offlineDeviceIds,
    List<PatternHint> patternHints = const [],
    IncidentKind kind = IncidentKind.unspecified,
  }) => Incident(
    id: id,
    state: IncidentState.active,
    kind: kind,
    openedAt: now,
    trigger: const ManualTrigger(),
    patternHints: patternHints,
    affectedDeviceIds: offlineDeviceIds,
    timeline: [
      TimelineEntry(
        at: now,
        kind: TimelineKind.stateChange,
        text:
            'Incident declared by the commander as Active; '
            '${countOf(offlineDeviceIds.length, 'device')} offline.',
      ),
    ],
  );

  /// A suspected incident opened from a detection [result] with at least
  /// one firing rule. Its trigger is an [AutoTrigger] for the first firing
  /// rule. The timeline gets one detection entry per firing rule, then the
  /// state change.
  ///
  /// Throws [ArgumentError] when no rule is firing.
  static Incident suspect({
    required String id,
    required DateTime now,
    required DetectionResult result,
  }) {
    final firing = result.firingRules;
    if (firing.isEmpty) {
      throw ArgumentError.value(
        result,
        'result',
        'has no firing rule to open an incident from',
      );
    }
    final ruleId = firing.first.ruleId;
    return Incident(
      id: id,
      state: IncidentState.suspected,
      kind: result.suggestedKind,
      openedAt: now,
      trigger: AutoTrigger(ruleId),
      patternHints: result.hints,
      affectedDeviceIds: result.affectedDeviceIds,
      timeline: [
        for (final rule in firing)
          TimelineEntry(at: now, kind: TimelineKind.detection, text: rule.text),
        TimelineEntry(
          at: now,
          kind: TimelineKind.stateChange,
          text:
              'Incident opened as Suspected by the rule '
              '"${DetectionRuleIds.label(ruleId)}"; '
              '${countOf(result.affectedDeviceIds.length, 'device')} offline.',
        ),
      ],
    );
  }

  /// Moves [incident] to [next], recording the change in the timeline.
  ///
  /// Closing sets `closedAt` to [now]. [detail] is an optional factual
  /// sentence appended to the entry (no personal data). Moving to the
  /// current state returns [incident] unchanged. Throws [StateError] when
  /// [IncidentState.canMoveTo] forbids the move.
  static Incident moveTo(
    Incident incident,
    IncidentState next, {
    required DateTime now,
    String? detail,
  }) {
    if (incident.state == next) return incident;
    if (!incident.state.canMoveTo(next)) {
      throw StateError(
        'An incident cannot move from ${stateLabel(incident.state)} to '
        '${stateLabel(next)}.',
      );
    }
    final base =
        'State changed from ${stateLabel(incident.state)} to '
        '${stateLabel(next)}';
    final text = detail == null || detail.trim().isEmpty
        ? '$base.'
        : '$base: ${detail.trim()}';
    return incident
        .copyWith(
          state: next,
          closedAt: next == IncidentState.closed ? now : null,
        )
        .withTimelineEntry(
          TimelineEntry(at: now, kind: TimelineKind.stateChange, text: text),
        );
  }

  /// Adds newly affected devices and the latest hints from a detection
  /// [result] to an open [incident], writing a detection entry when new
  /// devices joined.
  ///
  /// Only a result with a firing rule changes the incident: its hints then
  /// replace the incident's. A result with no firing rule (which carries at
  /// most source-down hints) and a closed incident are left as they are,
  /// so a quiet poll cannot wipe the patterns found earlier.
  static Incident absorbDetection(
    Incident incident,
    DetectionResult result, {
    required DateTime now,
  }) {
    if (!incident.isOpen || !result.isFiring) return incident;
    final added = result.affectedDeviceIds.difference(
      incident.affectedDeviceIds,
    );
    var updated = incident.copyWith(
      affectedDeviceIds: {...incident.affectedDeviceIds, ...added},
      patternHints: result.hints,
    );
    if (added.isNotEmpty) {
      updated = updated.withTimelineEntry(
        TimelineEntry(
          at: now,
          kind: TimelineKind.detection,
          text:
              '${countOf(added.length, 'more device')} '
              '${added.length == 1 ? 'is' : 'are'} offline; '
              '${countOf(updated.affectedDeviceIds.length, 'device')} '
              'affected in total.',
        ),
      );
    }
    return updated;
  }
}

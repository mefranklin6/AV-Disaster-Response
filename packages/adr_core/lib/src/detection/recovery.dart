import 'package:meta/meta.dart';

import '../model/device.dart';
import '../model/incident.dart';
import '../model/settings/detection_settings.dart';
import 'fact_text.dart';

/// How far an open incident's affected devices have come back.
@immutable
final class RecoveryReport {
  /// Creates a report.
  RecoveryReport({
    required this.incidentId,
    required this.evaluatedAt,
    Set<String> recoveredDeviceIds = const {},
    Set<String> offlineDeviceIds = const {},
    Set<String> unknownDeviceIds = const {},
    this.lastRecoveryAt,
    required this.readyToClose,
    this.suggestedState,
    required this.text,
  }) : recoveredDeviceIds = Set.unmodifiable(recoveredDeviceIds),
       offlineDeviceIds = Set.unmodifiable(offlineDeviceIds),
       unknownDeviceIds = Set.unmodifiable(unknownDeviceIds);

  /// The incident assessed.
  final String incidentId;

  /// When it was assessed.
  final DateTime evaluatedAt;

  /// Affected devices that respond again (online or degraded).
  final Set<String> recoveredDeviceIds;

  /// Affected devices still offline.
  final Set<String> offlineDeviceIds;

  /// Affected devices whose state cannot be read (unknown, conflicting or
  /// missing). They count as not yet recovered.
  final Set<String> unknownDeviceIds;

  /// When the most recent recovered device came back, from its fused
  /// status.
  final DateTime? lastRecoveryAt;

  /// Whether every counted device is back, none is offline or unknown, and
  /// the most recent one came back at least `recoveryQuietMinutes` ago, so
  /// closing can be offered.
  final bool readyToClose;

  /// The state the app suggests moving to, or `null` to stay put. The
  /// commander decides.
  final IncidentState? suggestedState;

  /// One factual sentence, such as "18 of 20 affected devices are back
  /// online; 2 are offline." When some of the devices that respond are
  /// degraded it reads "18 of 20 affected devices respond again (17 online,
  /// 1 degraded); 2 are offline."
  final String text;

  /// How many affected devices were counted (retired devices excluded).
  int get total =>
      recoveredDeviceIds.length +
      offlineDeviceIds.length +
      unknownDeviceIds.length;

  /// The recovered share, 0 to 1; 0 when nothing was counted.
  double get recoveredShare =>
      total == 0 ? 0 : recoveredDeviceIds.length / total;

  @override
  String toString() =>
      'RecoveryReport($incidentId, ${recoveredDeviceIds.length}/$total back, '
      'suggest: ${suggestedState?.name})';
}

/// Tracks an open incident's affected devices as they come back, and
/// suggests state changes.
///
/// Suggestions:
/// 1. Active to Recovering when most counted devices (strictly more than
///    [recoveringShare]) respond again.
/// 2. Recovering back to Active when that is no longer true.
/// 3. Closed when every counted device responds, none is offline or
///    unknown, and the most recent one came back at least
///    `recoveryQuietMinutes` ago. A suspected incident whose devices all
///    came back is offered for closing the same way.
final class RecoveryMonitor {
  /// Creates a monitor.
  const RecoveryMonitor({
    this.settings = const DetectionSettings(),
    this.recoveringShare = 0.5,
  });

  /// Supplies `recoveryQuietMinutes`.
  final DetectionSettings settings;

  /// "Most are back" means a recovered share strictly above this.
  final double recoveringShare;

  /// Assesses [incident] against [statuses] (fused, keyed by device ID) at
  /// [now]. Devices in [devices] marked retired are left out of the counts;
  /// devices not in [devices] are still counted.
  RecoveryReport assess(
    Incident incident,
    Map<String, FusedStatus> statuses, {
    required DateTime now,
    Iterable<Device> devices = const [],
  }) {
    final retired = {
      for (final d in devices)
        if (d.retired) d.id,
    };
    final recovered = <String>{};
    var degraded = 0;
    final offline = <String>{};
    final unknown = <String>{};
    DateTime? lastRecovery;
    for (final id in incident.affectedDeviceIds) {
      if (retired.contains(id)) continue;
      final status = statuses[id];
      switch (status?.state) {
        case DeviceState.online || DeviceState.degraded:
          recovered.add(id);
          if (status!.state == DeviceState.degraded) degraded++;
          final since = status.since;
          if (lastRecovery == null || since.isAfter(lastRecovery)) {
            lastRecovery = since;
          }
        case DeviceState.offline:
          offline.add(id);
        default:
          unknown.add(id);
      }
    }
    final total = recovered.length + offline.length + unknown.length;
    final allBack = total > 0 && recovered.length == total;
    final quietFor = Duration(minutes: settings.recoveryQuietMinutes);
    final quiet =
        allBack &&
        lastRecovery != null &&
        !now.difference(lastRecovery).isNegative &&
        now.difference(lastRecovery) >= quietFor;
    final most = total > 0 && recovered.length > recoveringShare * total;

    IncidentState? suggest;
    final state = incident.state;
    if (state != IncidentState.closed) {
      if (quiet && state.canMoveTo(IncidentState.closed)) {
        suggest = IncidentState.closed;
      } else if (state == IncidentState.active && most) {
        suggest = IncidentState.recovering;
      } else if (state == IncidentState.recovering && !most) {
        suggest = IncidentState.active;
      }
    }

    final String backText;
    if (degraded == 0) {
      backText =
          '${recovered.length} of ${countOf(total, 'affected device')} '
          '${recovered.length == 1 ? 'is' : 'are'} back online';
    } else {
      backText =
          '${recovered.length} of ${countOf(total, 'affected device')} '
          '${recovered.length == 1 ? 'responds' : 'respond'} again '
          '(${recovered.length - degraded} online, $degraded degraded)';
    }
    final parts = <String>[
      backText,
      if (offline.isNotEmpty)
        '${offline.length} ${offline.length == 1 ? 'is' : 'are'} offline',
      if (unknown.isNotEmpty)
        '${unknown.length} ${unknown.length == 1 ? 'is' : 'are'} Unknown',
    ];
    var text = total == 0
        ? 'No affected devices are being tracked for this incident.'
        : '${parts.join('; ')}.';
    if (allBack && lastRecovery != null) {
      text +=
          ' The last one came back at ${clockText(lastRecovery, now)}'
          '${quiet ? '' : '; the quiet period is '
                    '${countOf(settings.recoveryQuietMinutes, 'minute')}'}.';
    }

    return RecoveryReport(
      incidentId: incident.id,
      evaluatedAt: now,
      recoveredDeviceIds: recovered,
      offlineDeviceIds: offline,
      unknownDeviceIds: unknown,
      lastRecoveryAt: lastRecovery,
      readyToClose: quiet,
      suggestedState: suggest,
      text: text,
    );
  }
}

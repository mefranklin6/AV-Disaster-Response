import '../model/device.dart';
import '../model/incident.dart';
import '../model/settings/detection_settings.dart';
import 'detection_result.dart';
import 'fact_text.dart';
import 'offline_tracker.dart';
import 'pattern_hints.dart';

/// Background incident detection: debounced threshold rules over fused
/// device states.
///
/// Call [evaluate] once per poll, in time order, with the time of the poll.
/// Pass every fused map between evaluations to [observe] as well, so a
/// device seen online between two evaluations counts as having been
/// online. The detector keeps two kinds of state between polls: the
/// [tracker] (when each device went offline) and how many consecutive
/// polls each rule has held. It reads no clock of its own.
///
/// Rules, each debounced by [DetectionSettings.confirmPolls]:
/// 1. [DetectionRuleIds.newOffline]: at least `minNewOffline` devices that
///    were online went offline within `newOfflineWindowMinutes`.
/// 2. [DetectionRuleIds.buildingShare]: a building with at least
///    `buildingMinDevices` non-retired devices has at least
///    `buildingOfflinePercent`% of them offline. Unknown devices count in
///    the total, so a source outage can only lower the share.
/// 3. [DetectionRuleIds.buildingCount]: offline devices span at least
///    `minBuildings` buildings.
///
/// Retired devices are ignored. Unknown is never offline, so a source that
/// is down shows up as a source-down hint and never fires a rule by itself.
///
/// Devices that have been offline ever since the tracker first knew them
/// (`OfflineTracker.offlineSinceFirstKnown`), such as devices already down
/// when monitoring started, have not been seen to fail. Rules 2 and 3
/// leave them out like retired devices, from the offline count and the
/// building totals, so starting the app never suggests an incident from
/// devices that were already offline. They are still listed in
/// `DetectionResult.offlineDeviceIds`. Rule 1 only ever counts devices
/// that were online before.
final class IncidentDetector {
  /// Creates a detector.
  IncidentDetector({
    this._settings = const DetectionSettings(),
    this.hintSettings = const PatternHintSettings(),
    OfflineTracker? tracker,
  }) : tracker = tracker ?? OfflineTracker();

  DetectionSettings _settings;

  /// Thresholds for subnet and model hints.
  final PatternHintSettings hintSettings;

  /// When each device went offline, fed by [evaluate].
  final OfflineTracker tracker;

  final Map<String, int> _streaks = {};

  /// Rules that have fired (or been suppressed by an open incident) and
  /// whose condition has held ever since. A rule leaves this set on the
  /// first poll its condition no longer holds.
  final Set<String> _latched = {};

  /// The thresholds in use.
  DetectionSettings get settings => _settings;

  /// Replaces the thresholds. Debounce counts restart, so a rule must hold
  /// for `confirmPolls` polls under the new settings before it fires.
  set settings(DetectionSettings value) {
    if (value == _settings) return;
    _settings = value;
    _streaks.clear();
  }

  /// Forgets debounce counts, the suggestion latches and the tracker.
  void reset() {
    _streaks.clear();
    _latched.clear();
    tracker.clear();
  }

  /// Records a fused status map taken at [now] without evaluating the
  /// rules. Feed every map the app computes, in time order, so the
  /// [tracker] knows which devices were online before they went offline.
  void observe(Map<String, FusedStatus> statuses, DateTime now) =>
      tracker.record(statuses, now);

  /// Evaluates one poll taken at [now].
  ///
  /// Set [incidentOpen] when an incident (of any state but closed) is open;
  /// the result then never suggests a new one.
  ///
  /// A new incident is suggested on a poll where some rule fires that was
  /// not already latched. Each rule latches when it fires and unlatches on
  /// the first poll its condition stops holding, so one rule that keeps
  /// firing (for example because a few devices are always offline) cannot
  /// hide a different rule that starts firing later.
  DetectionResult evaluate(
    DetectionInput input, {
    required DateTime now,
    bool incidentOpen = false,
  }) {
    tracker.record(input.statuses, now);
    final finder = PatternHintFinder(
      detection: _settings,
      settings: hintSettings,
    );
    final offline = {
      for (final device in input.devices.values)
        if (!device.retired && input.stateOf(device.id) == DeviceState.offline)
          device.id,
    };

    if (!_settings.enabled) {
      _streaks.clear();
      _latched.clear();
      final down = finder.sourceDown(input, now);
      return DetectionResult(
        evaluatedAt: now,
        hints: down,
        suggestedKind: down.isEmpty
            ? IncidentKind.unspecified
            : IncidentKind.dataSource,
        offlineDeviceIds: offline,
      );
    }

    // Devices offline since they were first seen have not been seen to
    // fail: rules 2 and 3 leave them out, as they do retired devices. Only
    // devices offline in this map count: the tracker still remembers, for a
    // while, devices that have since been retired or removed.
    final already = tracker.offlineSinceFirstKnown().intersection(offline);
    final ruleInput = already.isEmpty
        ? input
        : DetectionInput(
            devices: [
              for (final device in input.devices.values)
                if (!already.contains(device.id)) device,
            ],
            statuses: input.statuses,
            buildings: input.buildings.values,
            rooms: input.rooms.values,
            sources: input.sources.values,
            sourceHealth: input.sourceHealth,
          );
    final seenFailing = offline.difference(already);

    final raw = [
      _newOffline(input, offline, now),
      _buildingShare(ruleInput, finder, already.length),
      _buildingCount(ruleInput, seenFailing, already.length),
    ];
    final rules = <RuleEvaluation>[];
    for (final r in raw) {
      final streak = r.holds ? (_streaks[r.ruleId] ?? 0) + 1 : 0;
      _streaks[r.ruleId] = streak;
      rules.add(
        RuleEvaluation(
          ruleId: r.ruleId,
          holds: r.holds,
          consecutivePolls: streak,
          firing: r.holds && streak >= _settings.confirmPolls,
          facts: r.facts,
          text: r.text,
          deviceIds: r.deviceIds,
        ),
      );
    }

    final firing = rules.where((r) => r.firing).toList();
    final affected = {for (final r in firing) ...r.deviceIds};
    final hints = firing.isEmpty
        ? finder.sourceDown(input, now)
        : finder.find(input, affected, now);

    for (final r in rules) {
      if (!r.holds) _latched.remove(r.ruleId);
    }
    final newlyFiring = [
      for (final r in firing)
        if (!_latched.contains(r.ruleId)) r,
    ];
    final suggest = newlyFiring.isNotEmpty && !incidentOpen;
    _latched.addAll(firing.map((r) => r.ruleId));

    return DetectionResult(
      evaluatedAt: now,
      rules: rules,
      hints: hints,
      suggestedKind: firing.isEmpty && hints.isNotEmpty
          ? IncidentKind.dataSource
          : IncidentKind.unspecified,
      affectedDeviceIds: affected,
      offlineDeviceIds: offline,
      isNewIncidentSuggested: suggest,
    );
  }

  _Raw _newOffline(DetectionInput input, Set<String> offline, DateTime now) {
    final window = _settings.newOfflineWindowMinutes;
    final from = now.subtract(Duration(minutes: window));
    final ids = tracker.newlyOfflineSince(from).intersection(offline);
    return _Raw(
      ruleId: DetectionRuleIds.newOffline,
      holds: ids.length >= _settings.minNewOffline,
      facts: {
        'newOffline': ids.length,
        'threshold': _settings.minNewOffline,
        'windowMinutes': window,
      },
      text:
          '${countOf(ids.length, 'device')} that ${ids.length == 1 ? 'was' : 'were'} '
          'online went offline in the last ${countOf(window, 'minute')} '
          '(threshold ${_settings.minNewOffline}).',
      deviceIds: ids,
    );
  }

  _Raw _buildingShare(
    DetectionInput input,
    PatternHintFinder finder,
    int alreadyOffline,
  ) {
    final over =
        PatternHintFinder.countBuildings(input)
            .where(finder.overBuildingThreshold)
            .toList()
          ..sort((a, b) {
            final byOffline = b.offline.compareTo(a.offline);
            return byOffline != 0
                ? byOffline
                : a.buildingId.compareTo(b.buildingId);
          });
    final overIds = {for (final c in over) c.buildingId};
    final ids = {
      for (final device in input.devices.values)
        if (!device.retired &&
            input.stateOf(device.id) == DeviceState.offline &&
            overIds.contains(input.buildingOf(device)))
          device.id,
    };
    final percent = percentText(_settings.buildingOfflinePercent);
    final listed = [
      for (final c in over)
        '${input.buildingName(c.buildingId)} (${c.offline} of ${c.total})',
    ];
    return _Raw(
      ruleId: DetectionRuleIds.buildingShare,
      holds: over.isNotEmpty,
      facts: {
        'buildings': [
          for (final c in over)
            {
              'buildingId': c.buildingId,
              'offline': c.offline,
              'total': c.total,
            },
        ],
        'thresholdPercent': _settings.buildingOfflinePercent,
        'minDevices': _settings.buildingMinDevices,
        'alreadyOfflineLeftOut': alreadyOffline,
      },
      text: over.isEmpty
          ? 'No building has $percent or more of its devices offline.'
          : '${countOf(over.length, 'building')} '
                '${over.length == 1 ? 'has' : 'have'} $percent or more of '
                '${over.length == 1 ? 'its' : 'their'} devices offline: '
                '${joinNames(listed, max: hintSettings.maxNamesListed)}.',
      deviceIds: ids,
    );
  }

  _Raw _buildingCount(
    DetectionInput input,
    Set<String> offline,
    int alreadyOffline,
  ) {
    final buildings = <String>{};
    final ids = <String>{};
    for (final id in offline) {
      final building = input.buildingOf(input.devices[id]!);
      if (building == null) continue;
      buildings.add(building);
      ids.add(id);
    }
    final sorted = buildings.toList()..sort();
    return _Raw(
      ruleId: DetectionRuleIds.buildingCount,
      holds: buildings.length >= _settings.minBuildings,
      facts: {
        'buildingCount': buildings.length,
        'threshold': _settings.minBuildings,
        'buildingIds': sorted,
        'alreadyOfflineLeftOut': alreadyOffline,
      },
      text:
          'Offline devices are in ${countOf(buildings.length, 'building')} '
          '(threshold ${_settings.minBuildings}).',
      deviceIds: ids,
    );
  }
}

/// A rule's outcome before debouncing.
final class _Raw {
  const _Raw({
    required this.ruleId,
    required this.holds,
    required this.facts,
    required this.text,
    required this.deviceIds,
  });

  final String ruleId;
  final bool holds;
  final Map<String, Object?> facts;
  final String text;
  final Set<String> deviceIds;
}

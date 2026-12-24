import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';

import '../data/local_store.dart';
import '../services/change_feed.dart';
import '../services/config_service.dart';
import '../services/incident_service.dart';
import '../services/monitor_service.dart';
import '../services/schedule_service.dart';
import '../ui/shell/shell_models.dart';

/// A device placed by hand in [buildingId] and, when not null, [roomId];
/// for [StatusState.applyReviewDecisions].
typedef RoomPlacement = ({Device device, String buildingId, String? roomId});

/// What one enabled ping source says about the network baseline it
/// watches, for the status board's baseline line.
///
/// [hosts] counts the baseline hosts the source pings (not retired and not
/// covered by another source). Before the source has reported them they
/// come from the saved baseline and all count as [unknown]. While the
/// source is failing (not usable) every host counts as [unknown], never
/// as [notAnswering].
@immutable
final class PingBaselineCheck {
  /// Creates the fact.
  const PingBaselineCheck({
    required this.sourceId,
    required this.label,
    required this.baselineLabel,
    required this.status,
    this.lastSuccess,
    this.hosts = 0,
    this.notAnswering = 0,
    this.unknown = 0,
  });

  /// The ping source's ID.
  final String sourceId;

  /// The ping source's name, such as "Ping (Fall term)".
  final String label;

  /// The name of the baseline it watches, or `null` when that baseline is
  /// not saved (the source then reports itself misconfigured).
  final String? baselineLabel;

  /// The source's health, [SourceStatus.neverRun] before its first poll.
  final SourceStatus status;

  /// When the source last returned usable data, or `null`.
  final DateTime? lastSuccess;

  /// Baseline hosts the source pings.
  final int hosts;

  /// Hosts the source reports Offline: no reply to enough pings in a row.
  final int notAnswering;

  /// Hosts with no current ping result.
  final int unknown;

  /// Hosts that answered.
  int get answering => hosts - notAnswering - unknown;

  @override
  bool operator ==(Object other) =>
      other is PingBaselineCheck &&
      other.sourceId == sourceId &&
      other.label == label &&
      other.baselineLabel == baselineLabel &&
      other.status == status &&
      other.lastSuccess == lastSuccess &&
      other.hosts == hosts &&
      other.notAnswering == notAnswering &&
      other.unknown == unknown;

  @override
  int get hashCode => Object.hash(
    sourceId,
    label,
    baselineLabel,
    status,
    lastSuccess,
    hosts,
    notAnswering,
    unknown,
  );

  @override
  String toString() =>
      'PingBaselineCheck($sourceId, ${status.name}, $notAnswering of '
      '$hosts not answering, $unknown unknown)';
}

/// The status board: devices, fused states, counts per building, source
/// health, the review queue and how fresh the data is.
///
/// ## Two kinds of pause
///
/// * [pause] and [resume] are the WCAG 2.2.2 "Pause updates" control of
///   the status bar. They freeze what this state shows; polling, incident
///   detection and desktop notifications carry on. Updates that arrive
///   while paused are kept and shown on [resume]. `AppServices` freezes
///   `ScheduleState` along with it. The incident screen stays live,
///   because it changes mainly through the commander's own actions.
/// * [pauseMonitoring] and [resumeMonitoring] stop and restart polling
///   (the tray's Pause monitoring).
///
/// Either one makes [freshness] read [FreshnessState.paused].
///
/// ## Freshness
///
/// * [FreshnessState.notConfigured]: no enabled device source.
/// * [FreshnessState.reconnecting]: a source's last poll failed. Its
///   devices show the last known data and read Unknown, never Offline.
/// * [FreshnessState.connecting]: no source has returned data since the
///   app started (the status bar reads "Connecting…" and "No data yet").
/// * [FreshnessState.live]: otherwise.
class StatusState extends ChangeNotifier implements ShellStatusModel {
  /// Creates the state. Call [start] once the services have started.
  StatusState({
    required this._monitor,
    required this._config,
    required this._store,
    this._incidents,
    this._schedule,
    this._changes,
    Clock? clock,
  }) : _clock = clock ?? const Clock();

  final MonitorService _monitor;
  final ConfigService _config;
  final LocalStore _store;
  final IncidentService? _incidents;
  final ScheduleService? _schedule;
  final ChangeFeed? _changes;
  final Clock _clock;

  final List<StreamSubscription<Object?>> _subs = [];
  MonitorSnapshot? _shown;
  MonitorSnapshot? _pending;
  ScheduleSnapshot? _scheduleShown;
  OpenIncidentSummary? _incidentShown;
  bool _paused = false;
  bool _disposed = false;
  Set<String> _dismissed = const {};

  static const String _reviewPrefs = 'review';

  /// Starts following the services.
  Future<void> start() async {
    final prefs = await _store.loadPreferences(_reviewPrefs);
    final dismissed = prefs?['dismissed'];
    if (dismissed is List) {
      _dismissed = {for (final d in dismissed) d.toString()};
    }
    _shown = _monitor.latest;
    _scheduleShown = _schedule?.latest;
    _incidentShown = _summarizeIncident();
    _subs
      ..add(_monitor.snapshots.listen(_onSnapshot))
      ..add(_config.changes.listen((_) => _notifyUnlessPaused()));
    final schedule = _schedule;
    if (schedule != null) {
      _subs.add(
        schedule.snapshots.listen((s) {
          _scheduleShown = s;
          if (!_paused) _notify();
        }),
      );
    }
    final incidents = _incidents;
    if (incidents != null) {
      _subs.add(
        incidents.snapshots.listen((_) {
          if (_paused) return;
          _incidentShown = _summarizeIncident();
          _notify();
        }),
      );
    }
    _notify();
  }

  void _onSnapshot(MonitorSnapshot snapshot) {
    if (_paused) {
      _pending = snapshot;
      return;
    }
    _shown = snapshot;
    _incidentShown = _summarizeIncident();
    _notify();
  }

  // ------------------------------------------------------------ the board

  /// The snapshot on screen, or `null` before the first one.
  MonitorSnapshot? get snapshot => _shown;

  /// Every canonical device, retired ones included.
  List<Device> get devices => _shown?.devices ?? const [];

  /// Devices that are not retired.
  Iterable<Device> get activeDevices => devices.where((d) => !d.retired);

  /// The device with [id], or `null`.
  Device? deviceById(String id) {
    for (final d in devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  /// Fused statuses keyed by device ID.
  Map<String, FusedStatus> get statuses => _shown?.statuses ?? const {};

  /// The state of device [id]: Unknown when nothing is known.
  DeviceState stateOf(String id) => statuses[id]?.state ?? DeviceState.unknown;

  /// Devices in [buildingId] (or with no building when null).
  List<Device> devicesIn(String? buildingId, {String? roomId}) => [
    for (final d in activeDevices)
      if (d.buildingId == buildingId && (roomId == null || d.roomId == roomId))
        d,
  ];

  /// Counts by state overall, per building and per source.
  FusionSummary get summary =>
      FusionSummary.of(devices: devices, statuses: statuses);

  /// Counts per building ID.
  Map<String, StateCounts> get countsByBuilding => summary.byBuilding;

  /// Counts for [buildingId]; empty when it has no devices.
  StateCounts countsFor(String buildingId) =>
      summary.byBuilding[buildingId] ?? const StateCounts.empty();

  /// Health of each device source, keyed by source ID.
  Map<String, SourceHealth> get sourceHealth => _shown?.health ?? const {};

  /// Health of each schedule source, keyed by source ID.
  Map<String, SourceHealth> get scheduleHealth =>
      _scheduleShown?.health ?? const {};

  /// Health of every enabled source, device and schedule.
  Map<String, SourceHealth> get allSourceHealth => {
    ...sourceHealth,
    ...scheduleHealth,
  };

  /// Sources with a poll running.
  Set<String> get polling => _shown?.polling ?? const {};

  // ----------------------------------------------------- network baseline

  /// How many network baselines are saved.
  int get savedBaselineCount => _config.current.baselines.length;

  /// One entry per enabled ping source: the baseline it watches and how
  /// many of its hosts are not answering, from the devices on screen.
  ///
  /// A ping source watches the baseline its `baselineId` option names, or
  /// the first saved baseline when it names none, as the source registry
  /// does. Counts use the ping source's own reading of each host, so a
  /// host another source also reports is still compared with the
  /// baseline by ping.
  List<PingBaselineCheck> get pingBaselineChecks {
    final config = _config.current;
    final health = sourceHealth;
    return [
      for (final s in config.sources)
        if (s.enabled && s.kind == SourceKind.ping)
          _pingCheck(s, config, health[s.id]),
    ];
  }

  PingBaselineCheck _pingCheck(
    SourceConfig source,
    AppConfig config,
    SourceHealth? health,
  ) {
    final option = source.options[PingSourceSettings.baselineIdOption];
    final baselineId = option is String
        ? option
        : config.baselines.firstOrNull?.id;
    final baseline = config.baselines
        .where((b) => b.id == baselineId)
        .firstOrNull;
    final status = health?.status ?? SourceStatus.neverRun;
    // A failing source's last readings are stale: its hosts read Unknown.
    final stale = !status.isUsable;
    var hosts = 0;
    var notAnswering = 0;
    var unknown = 0;
    // Whether any device on screen, retired or not, came from this source:
    // once it has reported, its hosts are the ones it sent, even when the
    // commander has retired every one of them.
    var reported = false;
    for (final d in devices) {
      final n = d.identities.where((i) => i.sourceId == source.id).length;
      if (n == 0) continue;
      reported = true;
      if (d.retired) continue;
      hosts += n;
      final reading = statuses[d.id]?.perSource[source.id]?.state;
      if (stale || reading == null || reading == ObservedState.unknown) {
        unknown += n;
      } else if (reading == ObservedState.offline) {
        notAnswering += n;
      }
    }
    if (!reported && baseline != null) {
      hosts = unknown = monitoredEntries(baseline).length;
    }
    return PingBaselineCheck(
      sourceId: source.id,
      label: source.label,
      baselineLabel: baseline == null ? null : baseline.label ?? baseline.id,
      status: status,
      lastSuccess: health?.lastSuccess,
      hosts: hosts,
      notAnswering: notAnswering,
      unknown: unknown,
    );
  }

  // -------------------------------------------------------- review queue

  /// Possible duplicates and MAC conflicts not dismissed.
  List<DedupeReviewItem> get dedupeReview => [
    for (final item in _shown?.dedupeReview ?? const <DedupeReviewItem>[])
      if (!_dismissed.contains(item.id)) item,
  ];

  /// Device and schedule-location match problems not dismissed.
  List<MatchReviewItem> get matchReview => [
    for (final item in [
      ...?_shown?.matchReview,
      ...?_scheduleShown?.reviewItems,
    ])
      if (!_dismissed.contains(reviewIdOf(item))) item,
  ];

  /// Rooms that devices or the schedule name but the configuration lacks.
  List<RoomProposal> get roomProposals => RoomProposals.merge([
    ...?_shown?.proposals,
    ...?_scheduleShown?.proposals,
  ], existing: _config.current.rooms);

  /// Items waiting in the review queue.
  int get reviewCount => dedupeReview.length + matchReview.length;

  /// A stable ID for [item], for [dismissReview].
  static String reviewIdOf(MatchReviewItem item) =>
      'match:${item.subject.name}:${item.reason.name}:${item.subjectId}';

  /// Merges the identities with [identityKeys] into one device.
  Future<void> linkIdentities(Iterable<String> identityKeys) =>
      applyReviewDecisions(links: [identityKeys]);

  /// Keeps the identities with [identityKeys] apart.
  Future<void> splitIdentities(Iterable<String> identityKeys) =>
      applyReviewDecisions(splits: [identityKeys]);

  /// Places [device] in [buildingId] and, when given, [roomId]. The choice
  /// overrides automatic matching until cleared.
  Future<void> assignRoom(
    Device device, {
    required String buildingId,
    String? roomId,
  }) => applyReviewDecisions(
    rooms: [(device: device, buildingId: buildingId, roomId: roomId)],
  );

  /// Records many review decisions at once, with one save and one re-merge
  /// of the devices, however many items there are.
  ///
  /// It performs the following:
  /// 1. Each set in [links] merges those identities into one device.
  /// 2. Each set in [splits] keeps those identities apart.
  /// 3. Each entry in [rooms] places its device by hand, overriding
  ///    automatic matching until cleared.
  ///
  /// A link or split replaces any earlier link or split of exactly the same
  /// identities; within one call a split of a set wins over a link of it.
  /// A room placement replaces earlier placements of the same device, so
  /// the last entry for a device wins. Does nothing when every list is
  /// empty.
  Future<void> applyReviewDecisions({
    Iterable<Iterable<String>> links = const [],
    Iterable<Iterable<String>> splits = const [],
    Iterable<RoomPlacement> rooms = const [],
  }) async {
    final linkSets = [for (final l in links) l.toSet()];
    final splitSets = [for (final s in splits) s.toSet()];
    final placements = rooms.toList();
    if (linkSets.isEmpty && splitSets.isEmpty && placements.isEmpty) return;

    final d = _monitor.decisions;
    var linkList = d.links.toList();
    var splitList = d.splits.toList();
    void decide(Set<String> keys, {required bool link}) {
      linkList = [
        for (final l in linkList)
          if (!_sameSet(l.identityKeys, keys)) l,
      ];
      splitList = [
        for (final s in splitList)
          if (!_sameSet(s.identityKeys, keys)) s,
      ];
      if (link) {
        linkList.add(ManualLink(keys));
      } else {
        splitList.add(ManualSplit(keys));
      }
    }

    for (final keys in linkSets) {
      decide(keys, link: true);
    }
    for (final keys in splitSets) {
      decide(keys, link: false);
    }

    var roomList = d.rooms.toList();
    final now = _clock.now();
    for (final p in placements) {
      roomList = [
        for (final r in roomList)
          if (!r.appliesTo(p.device)) r,
        RoomAssignment(
          identityKeys: [for (final i in p.device.identities) i.key],
          buildingId: p.buildingId,
          roomId: p.roomId,
          decidedAt: now,
        ),
      ];
    }

    await _monitor.setDecisions(
      d.copyWith(links: linkList, splits: splitList, rooms: roomList),
    );
  }

  /// Returns [device] to automatic room matching.
  Future<void> clearRoomAssignment(Device device) {
    final d = _monitor.decisions;
    return _monitor.setDecisions(
      d.copyWith(
        rooms: [
          for (final r in d.rooms)
            if (!r.appliesTo(device)) r,
        ],
      ),
    );
  }

  /// Hides a review item until it is raised with a different ID. Pass a
  /// `DedupeReviewItem.id` or [reviewIdOf].
  Future<void> dismissReview(String id) => dismissReviews([id]);

  /// Hides every review item in [ids], with one save. Does nothing when
  /// every ID is already hidden.
  Future<void> dismissReviews(Iterable<String> ids) async {
    final next = {..._dismissed, ...ids};
    if (next.length == _dismissed.length) return;
    _dismissed = next;
    _notify();
    await _store.savePreferences(_reviewPrefs, {
      'dismissed': _dismissed.toList()..sort(),
    });
  }

  /// Retires [deviceId] (hidden from counts and detection) or restores it.
  Future<void> setRetired(String deviceId, bool retired) =>
      _monitor.setDeviceFlags(deviceId, retired: retired);

  /// Marks [deviceId] critical, which raises its room's priority.
  Future<void> setCritical(String deviceId, bool critical) =>
      _monitor.setDeviceFlags(deviceId, critical: critical);

  /// Renames [deviceId].
  Future<void> renameDevice(String deviceId, String name) =>
      _monitor.renameDevice(deviceId, name);

  /// Polls every source, or [sourceId], now.
  Future<void> refresh([String? sourceId]) => _monitor.pollNow(sourceId);

  // ----------------------------------------------------------- freshness

  bool get _hasDeviceSources =>
      _config.current.sources.any((s) => s.enabled && s.kind.providesDevices);

  @override
  FreshnessState get freshness {
    if (_paused || _monitor.monitoringPaused) return FreshnessState.paused;
    if (!_hasDeviceSources) return FreshnessState.notConfigured;
    final failing = sourceHealth.values.any(
      (h) =>
          !h.status.isUsable &&
          h.status != SourceStatus.neverRun &&
          h.status != SourceStatus.disabled,
    );
    if (failing) return FreshnessState.reconnecting;
    if (lastUpdated == null) return FreshnessState.connecting;
    return FreshnessState.live;
  }

  @override
  DateTime? get lastUpdated => _shown?.lastUpdated;

  /// Whether the display is frozen (WCAG 2.2.2).
  @override
  bool get paused => _paused;

  /// Whether newer data is waiting behind the pause.
  bool get hasPendingUpdate => _pending != null;

  @override
  void pause() {
    if (_paused) return;
    _paused = true;
    _notify();
  }

  @override
  void resume() {
    if (!_paused) return;
    _paused = false;
    final pending = _pending;
    _pending = null;
    if (pending != null) _shown = pending;
    _incidentShown = _summarizeIncident();
    final schedule = _schedule?.latest;
    if (schedule != null) _scheduleShown = schedule;
    _notify();
  }

  /// Whether polling is stopped (tray: Pause monitoring).
  bool get monitoringPaused => _monitor.monitoringPaused;

  /// Stops polling.
  void pauseMonitoring() {
    _monitor.pauseMonitoring();
    _notify();
  }

  /// Restarts polling; every source is polled now.
  void resumeMonitoring() {
    _monitor.resumeMonitoring();
    _notify();
  }

  /// Batched sentences such as "6 devices went offline." for screen
  /// reader announcements. The UI's announcer stays quiet while [paused].
  Stream<ChangeSummary> get changeSummaries =>
      _changes?.summaries ?? const Stream.empty();

  @override
  OpenIncidentSummary? get openIncident => _incidentShown;

  OpenIncidentSummary? _summarizeIncident() {
    final incident = _incidents?.current;
    if (incident == null || !incident.isOpen) return null;
    var since = incident.openedAt;
    for (final entry in incident.timeline) {
      if (entry.kind == TimelineKind.stateChange && entry.at.isAfter(since)) {
        since = entry.at;
      }
    }
    final rooms = <String>{...incident.roomWork.keys};
    for (final device in _shown?.devices ?? const <Device>[]) {
      final room = device.roomId;
      if (room != null && incident.affectedDeviceIds.contains(device.id)) {
        rooms.add(room);
      }
    }
    return OpenIncidentSummary(
      state: incident.state,
      since: since,
      roomsAffected: rooms.length,
    );
  }

  static bool _sameSet(Set<String> a, Set<String> b) =>
      a.length == b.length && a.containsAll(b);

  void _notifyUnlessPaused() {
    if (!_paused) _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    super.dispose();
  }
}

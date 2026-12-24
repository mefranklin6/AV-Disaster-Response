import 'package:adr_core/adr_core.dart';
import 'package:flutter/foundation.dart';

/// The app's local data, behind one interface so services can be tested
/// with [MemoryLocalStore] and run on the encrypted database
/// (`EncryptedLocalStore`) in the app.
///
/// Everything is stored as the adr_core JSON of each record. Nothing here
/// ever holds a secret (adr_core strips them from configs) or a person's
/// name (schedule entries have no person fields).
abstract interface class LocalStore {
  /// The saved configuration, or `null` before the first save.
  ///
  /// Throws [FormatException] when the stored configuration was written by
  /// a newer app version.
  Future<AppConfig?> loadConfig();

  /// Saves [config], replacing the previous one.
  Future<void> saveConfig(AppConfig config);

  /// Every canonical device.
  Future<List<Device>> loadDevices();

  /// Adds or replaces [upsert] and removes the devices with IDs in [delete].
  Future<void> saveDevices({
    Iterable<Device> upsert = const [],
    Iterable<String> delete = const [],
  });

  /// The latest observation per identity key.
  Future<List<Observation>> loadObservations();

  /// Stores [observations], keeping the newest per identity key.
  Future<void> saveObservations(Iterable<Observation> observations);

  /// The latest fused status per device.
  Future<Map<String, FusedStatus>> loadStatuses();

  /// Adds or replaces [upsert] and removes the statuses of [delete].
  Future<void> saveStatuses({
    Iterable<FusedStatus> upsert = const [],
    Iterable<String> delete = const [],
  });

  /// The last health record of each source, keyed by source ID.
  Future<Map<String, SourceHealth>> loadSourceHealth();

  /// Stores [health], replacing the source's previous record.
  Future<void> saveSourceHealth(SourceHealth health);

  /// Removes the health record of [sourceId].
  Future<void> deleteSourceHealth(String sourceId);

  /// Every saved version of the baseline with [baselineId], oldest first.
  Future<List<NetworkBaseline>> loadBaselineVersions(String baselineId);

  /// Saves [baseline] as one version; saving the same ID and version again
  /// replaces it.
  Future<void> saveBaselineVersion(NetworkBaseline baseline);

  /// Removes every version of [baselineId].
  Future<void> deleteBaseline(String baselineId);

  /// The schedule entries stored for the local calendar day of [day].
  Future<List<ScheduleEntry>> loadScheduleEntries(DateTime day);

  /// Replaces the entries [sourceId] supplied for the local day of [day].
  Future<void> replaceScheduleEntries(
    DateTime day,
    String sourceId,
    List<ScheduleEntry> entries,
  );

  /// The commander's review-queue decisions.
  Future<ReviewDecisions> loadDecisions();

  /// Replaces the stored decisions with [decisions].
  Future<void> saveDecisions(ReviewDecisions decisions);

  /// Every stored incident, newest first.
  Future<List<Incident>> loadIncidents();

  /// Adds or replaces [incident].
  Future<void> saveIncident(Incident incident);

  /// The current and previous plans of an incident, or `null`.
  Future<IncidentPlans?> loadPlans(String incidentId);

  /// Stores [plan] as the incident's current plan; the old current plan
  /// becomes the previous one.
  Future<void> savePlan(String incidentId, Plan plan);

  /// Removes the incident with [incidentId] and its plans. Does nothing
  /// when there is no such incident.
  ///
  /// The store does not check whether the incident is open: callers
  /// (`IncidentService.deleteIncident`) refuse that.
  Future<void> deleteIncident(String incidentId);

  /// The saved message templates, or `null` when none were ever saved (use
  /// `MessageTemplate.defaults`).
  Future<List<MessageTemplate>?> loadTemplates();

  /// Replaces the message templates.
  Future<void> saveTemplates(List<MessageTemplate> templates);

  /// The preference group saved under [key], or `null` when none was saved.
  ///
  /// Preferences are small flat JSON maps such as display or tray options.
  /// They never hold secrets.
  Future<Map<String, Object?>?> loadPreferences(String key);

  /// Replaces the preference group saved under [key].
  Future<void> savePreferences(String key, Map<String, Object?> values);

  /// Deletes data older than [retention] allows, at [now].
  Future<PruneReport> prune(RetentionSettings retention, DateTime now);

  /// Releases the store.
  Future<void> close();
}

/// The commander's decision that some identities sit in one room.
///
/// Stored by identity keys rather than device ID, so it survives a re-merge
/// that changes a device's ID.
@immutable
final class RoomAssignment {
  /// Creates an assignment. [roomId] may be `null` to assign only a
  /// building.
  RoomAssignment({
    required Iterable<String> identityKeys,
    this.roomId,
    required this.buildingId,
    required this.decidedAt,
  }) : identityKeys = Set.unmodifiable(identityKeys);

  /// Decodes an assignment written by [toJson].
  factory RoomAssignment.fromJson(Object? json) {
    final map = json! as Map<String, Object?>;
    return RoomAssignment(
      identityKeys: [for (final k in map['identityKeys']! as List) k as String],
      roomId: map['roomId'] as String?,
      buildingId: map['buildingId']! as String,
      decidedAt: DateTime.parse(map['decidedAt']! as String),
    );
  }

  /// The identities of the device.
  final Set<String> identityKeys;

  /// The room, or `null` for a building-only assignment.
  final String? roomId;

  /// The building.
  final String buildingId;

  /// When the commander decided.
  final DateTime decidedAt;

  /// Whether this assignment applies to [device] (shares an identity).
  bool appliesTo(Device device) =>
      device.identities.any((i) => identityKeys.contains(i.key));

  /// Encodes this assignment as JSON.
  Map<String, Object?> toJson() => {
    'identityKeys': identityKeys.toList()..sort(),
    'roomId': ?roomId,
    'buildingId': buildingId,
    'decidedAt': decidedAt.toUtc().toIso8601String(),
  };
}

/// Every review-queue decision the commander made: merges, splits and room
/// assignments.
@immutable
final class ReviewDecisions {
  /// Creates a set of decisions.
  ReviewDecisions({
    Iterable<ManualLink> links = const [],
    Iterable<ManualSplit> splits = const [],
    Iterable<RoomAssignment> rooms = const [],
  }) : links = List.unmodifiable(links),
       splits = List.unmodifiable(splits),
       rooms = List.unmodifiable(rooms);

  /// No decisions.
  static final ReviewDecisions empty = ReviewDecisions();

  /// Identities the commander merged.
  final List<ManualLink> links;

  /// Identities the commander kept apart.
  final List<ManualSplit> splits;

  /// Devices the commander placed by hand.
  final List<RoomAssignment> rooms;

  /// Returns a copy with the given lists replaced.
  ReviewDecisions copyWith({
    Iterable<ManualLink>? links,
    Iterable<ManualSplit>? splits,
    Iterable<RoomAssignment>? rooms,
  }) => ReviewDecisions(
    links: links ?? this.links,
    splits: splits ?? this.splits,
    rooms: rooms ?? this.rooms,
  );

  /// The newest room assignment that applies to [device], or `null`.
  RoomAssignment? roomFor(Device device) {
    RoomAssignment? best;
    for (final r in rooms) {
      if (!r.appliesTo(device)) continue;
      if (best == null || r.decidedAt.isAfter(best.decidedAt)) best = r;
    }
    return best;
  }
}

/// The current plan of an incident and the one it replaced.
@immutable
final class IncidentPlans {
  /// Creates the pair.
  const IncidentPlans({required this.current, this.previous});

  /// The plan in use.
  final Plan current;

  /// The plan before it, kept for stickiness and comparison.
  final Plan? previous;
}

/// How many records one [LocalStore.prune] removed.
@immutable
final class PruneReport {
  /// Creates a report.
  const PruneReport({
    this.incidents = 0,
    this.observations = 0,
    this.scheduleEntries = 0,
  });

  /// Closed incidents (with their plans) removed.
  final int incidents;

  /// Observations removed.
  final int observations;

  /// Schedule entries removed.
  final int scheduleEntries;

  /// Whether nothing was removed.
  bool get isEmpty =>
      incidents == 0 && observations == 0 && scheduleEntries == 0;

  @override
  String toString() =>
      'PruneReport(incidents: $incidents, observations: $observations, '
      'schedule entries: $scheduleEntries)';
}

/// The retention cut-offs shared by every [LocalStore].
@immutable
final class RetentionCutoffs {
  /// Computes the cut-offs for [retention] at [now].
  RetentionCutoffs(RetentionSettings retention, DateTime now)
    : closedIncidentsBefore = now.subtract(
        Duration(days: retention.incidentDays),
      ),
      observationsBefore = now.subtract(
        Duration(days: retention.observationDays),
      ),
      scheduleDaysBefore = localDayKey(
        DateTime(now.year, now.month, now.day - retention.scheduleDays + 1),
      );

  /// Closed incidents closed before this are removed. Open incidents are
  /// never removed.
  final DateTime closedIncidentsBefore;

  /// Observations made before this are removed.
  final DateTime observationsBefore;

  /// Schedule entries for local days whose key sorts before this are
  /// removed: with `scheduleDays` 2, today and yesterday are kept.
  final String scheduleDaysBefore;
}

/// The `yyyy-MM-dd` key of the local calendar day containing [moment].
String localDayKey(DateTime moment) {
  final local = moment.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-'
      '${two(local.day)}';
}

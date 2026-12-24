import 'package:meta/meta.dart';

import '../model/campus.dart';
import '../model/codec.dart';
import '../model/device.dart';
import '../model/incident.dart';
import '../model/room.dart';
import '../model/source.dart';

/// The IDs of the detection rules. They match the [DetectionSettings]
/// fields that set each threshold, and are stored in [AutoTrigger.ruleId].
abstract final class DetectionRuleIds {
  /// At least `minNewOffline` devices that were online went offline within
  /// `newOfflineWindowMinutes`.
  static const String newOffline = 'minNewOffline';

  /// A building with at least `buildingMinDevices` tracked devices has at
  /// least `buildingOfflinePercent`% of them offline.
  static const String buildingShare = 'buildingOfflinePercent';

  /// Offline devices span at least `minBuildings` buildings.
  static const String buildingCount = 'minBuildings';

  /// Every rule, in evaluation order.
  static const List<String> all = [newOffline, buildingShare, buildingCount];

  /// A short name for [ruleId], for timelines and settings screens.
  static String label(String ruleId) => switch (ruleId) {
    newOffline => 'Devices newly offline',
    buildingShare => 'Share of a building offline',
    buildingCount => 'Buildings with offline devices',
    _ => ruleId,
  };
}

/// Everything detection looks at in one poll.
@immutable
final class DetectionInput {
  /// Creates an input.
  ///
  /// [statuses] is the fused status of each device, keyed by device ID.
  /// [rooms] is only needed for devices whose building is known through
  /// their room. [sources] supplies labels for source-down hints.
  DetectionInput({
    required Iterable<Device> devices,
    required Map<String, FusedStatus> statuses,
    Iterable<Building> buildings = const [],
    Iterable<Room> rooms = const [],
    Iterable<SourceConfig> sources = const [],
    Iterable<SourceHealth> sourceHealth = const [],
  }) : devices = Map.unmodifiable({for (final d in devices) d.id: d}),
       statuses = Map.unmodifiable(statuses),
       buildings = Map.unmodifiable({for (final b in buildings) b.id: b}),
       rooms = Map.unmodifiable({for (final r in rooms) r.id: r}),
       sources = Map.unmodifiable({for (final s in sources) s.id: s}),
       sourceHealth = List.unmodifiable(sourceHealth);

  /// Devices keyed by ID.
  final Map<String, Device> devices;

  /// Fused statuses keyed by device ID.
  final Map<String, FusedStatus> statuses;

  /// Buildings keyed by ID.
  final Map<String, Building> buildings;

  /// Rooms keyed by ID.
  final Map<String, Room> rooms;

  /// Source configurations keyed by ID.
  final Map<String, SourceConfig> sources;

  /// The latest health of each source.
  final List<SourceHealth> sourceHealth;

  /// The building [device] is in: its own building, else its room's.
  String? buildingOf(Device device) =>
      device.buildingId ?? rooms[device.roomId]?.buildingId;

  /// The name to show for [buildingId].
  String buildingName(String buildingId) =>
      buildings[buildingId]?.name ?? buildingId;

  /// The fused state of [deviceId]; a device with no status is unknown.
  DeviceState stateOf(String deviceId) =>
      statuses[deviceId]?.state ?? DeviceState.unknown;
}

/// The outcome of one detection rule in one poll.
@immutable
final class RuleEvaluation {
  /// Creates an evaluation.
  RuleEvaluation({
    required this.ruleId,
    required this.holds,
    required this.consecutivePolls,
    required this.firing,
    Map<String, Object?> facts = const {},
    required this.text,
    Set<String> deviceIds = const {},
  }) : facts = freezeJsonMap(facts),
       deviceIds = Set.unmodifiable(deviceIds);

  /// One of [DetectionRuleIds].
  final String ruleId;

  /// Whether the rule's condition holds in this poll.
  final bool holds;

  /// How many consecutive polls, ending with this one, the condition has
  /// held. Zero when it does not hold.
  final int consecutivePolls;

  /// Whether the rule has held for `confirmPolls` consecutive polls.
  final bool firing;

  /// The numbers behind [text], JSON-safe.
  final Map<String, Object?> facts;

  /// One factual sentence describing what the rule saw.
  final String text;

  /// The offline devices the rule counted.
  final Set<String> deviceIds;

  @override
  String toString() =>
      'RuleEvaluation($ruleId, holds: $holds, firing: $firing, '
      'polls: $consecutivePolls)';
}

/// What one detection poll found.
@immutable
final class DetectionResult {
  /// Creates a result.
  DetectionResult({
    required this.evaluatedAt,
    List<RuleEvaluation> rules = const [],
    List<PatternHint> hints = const [],
    this.suggestedKind = IncidentKind.unspecified,
    Set<String> affectedDeviceIds = const {},
    Set<String> offlineDeviceIds = const {},
    this.isNewIncidentSuggested = false,
  }) : rules = List.unmodifiable(rules),
       hints = List.unmodifiable(hints),
       affectedDeviceIds = Set.unmodifiable(affectedDeviceIds),
       offlineDeviceIds = Set.unmodifiable(offlineDeviceIds);

  /// When the poll was evaluated.
  final DateTime evaluatedAt;

  /// Every rule's evaluation, in [DetectionRuleIds.all] order. Empty when
  /// detection is turned off.
  final List<RuleEvaluation> rules;

  /// Factual patterns. Source-down hints are always included; the others
  /// only when a rule is firing.
  final List<PatternHint> hints;

  /// The label the app offers for a new incident.
  ///
  /// The app does not infer a cause, so this is
  /// [IncidentKind.unspecified] whenever a rule fires. It is
  /// [IncidentKind.dataSource] only when no rule fires and a source is down:
  /// that is a fact about the source, not a device incident.
  final IncidentKind suggestedKind;

  /// The offline devices counted by the firing rules.
  final Set<String> affectedDeviceIds;

  /// Every non-retired device that is offline in this poll.
  final Set<String> offlineDeviceIds;

  /// Whether the app should suggest opening a new (suspected) incident.
  ///
  /// True on a poll where a rule starts firing while no incident is open.
  /// Each rule suggests once per episode: it is latched when it fires
  /// (even while an incident is open) and unlatched on the first poll its
  /// condition no longer holds, so dismissing a suggestion does not bring
  /// it straight back. A different rule starting to fire suggests again.
  final bool isNewIncidentSuggested;

  /// The rules that are firing.
  List<RuleEvaluation> get firingRules => [
    for (final rule in rules)
      if (rule.firing) rule,
  ];

  /// Whether any rule is firing.
  bool get isFiring => rules.any((rule) => rule.firing);

  @override
  String toString() =>
      'DetectionResult(firing: ${[for (final r in firingRules) r.ruleId]}, '
      'affected: ${affectedDeviceIds.length}, hints: ${hints.length})';
}

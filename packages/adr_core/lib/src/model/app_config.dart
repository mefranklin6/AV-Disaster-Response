import 'package:meta/meta.dart';

import 'campus.dart';
import 'codec.dart';
import 'net_address.dart';
import 'network.dart';
import 'room.dart';
import 'settings/app_settings.dart';
import 'source.dart';
import 'technician.dart';
import 'validation.dart';

/// Everything that describes one campus install: the unit of config export
/// and import, such as handing a setup to a backup commander.
///
/// An export never contains secrets. [SourceConfig] holds secure storage
/// references only and strips secret-looking options, and [toJson] strips
/// them again. The receiving commander enters the passwords on their own PC.
@immutable
final class AppConfig {
  /// Creates a configuration.
  AppConfig({
    this.campus,
    List<Building> buildings = const [],
    List<Room> rooms = const [],
    List<SourceConfig> sources = const [],
    this.settings = const AppSettings(),
    List<Technician> technicians = const [],
    List<SubnetSpec> subnets = const [],
    List<NetworkBaseline> baselines = const [],
  }) : buildings = List.unmodifiable(buildings),
       rooms = List.unmodifiable(rooms),
       sources = List.unmodifiable(sources),
       technicians = List.unmodifiable(technicians),
       subnets = List.unmodifiable(subnets),
       baselines = List.unmodifiable(baselines);

  /// Decodes a configuration written by [toJson].
  ///
  /// Throws [FormatException] when the file is not an AV-Disaster-Response
  /// configuration or was written by a newer schema version.
  factory AppConfig.fromJson(Object? json) {
    final map = asJsonMap(json, 'config');
    final format = readOptString(map, 'format');
    if (format != formatId) {
      throw const FormatException(
        'This file is not an AV-Disaster-Response configuration.',
      );
    }
    final version = readInt(map, 'schemaVersion');
    if (version < 1 || version > currentSchemaVersion) {
      throw FormatException(
        'This configuration uses schema version $version; this app reads '
        'versions 1 to $currentSchemaVersion. Update the app to import it.',
      );
    }
    final campus = map['campus'];
    final settings = map['settings'];
    return AppConfig(
      campus: campus == null ? null : Campus.fromJson(campus),
      buildings: readList(map, 'buildings', Building.fromJson),
      rooms: readList(map, 'rooms', Room.fromJson),
      sources: readList(map, 'sources', SourceConfig.fromJson),
      settings: settings == null
          ? const AppSettings()
          : AppSettings.fromJson(settings),
      technicians: readList(map, 'technicians', Technician.fromJson),
      subnets: readList(map, 'subnets', SubnetSpec.fromJson),
      baselines: readList(map, 'baselines', NetworkBaseline.fromJson),
    );
  }

  /// Marks a JSON file as an AV-Disaster-Response configuration.
  static const String formatId = 'av-disaster-response/config';

  /// The schema version this build writes. Increase it when a change would
  /// make older builds misread a file, and teach [AppConfig.fromJson] to
  /// read the older shape.
  static const int currentSchemaVersion = 1;

  /// The campus, or `null` before the setup wizard has run.
  final Campus? campus;

  /// Buildings.
  final List<Building> buildings;

  /// Rooms.
  final List<Room> rooms;

  /// Data sources, without secrets.
  final List<SourceConfig> sources;

  /// User settings.
  final AppSettings settings;

  /// The default technician roster.
  final List<Technician> technicians;

  /// Subnets to sweep.
  final List<SubnetSpec> subnets;

  /// Saved network baselines (latest version of each).
  final List<NetworkBaseline> baselines;

  /// Whether the setup wizard has set a campus.
  bool get isConfigured => campus != null;

  /// The building with [id], or `null`.
  Building? buildingById(String id) {
    for (final building in buildings) {
      if (building.id == id) return building;
    }
    return null;
  }

  /// The room with [id], or `null`.
  Room? roomById(String id) {
    for (final room in rooms) {
      if (room.id == id) return room;
    }
    return null;
  }

  /// The source with [id], or `null`.
  SourceConfig? sourceById(String id) {
    for (final source in sources) {
      if (source.id == id) return source;
    }
    return null;
  }

  /// Checks settings, unique non-empty IDs, references between records
  /// (rooms, subnets, aliases, travel overrides and technicians to
  /// buildings; technician starts to campus places) and source addresses.
  /// An empty list means the configuration is usable.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[
      ...settings.validate().map((i) => i.under('settings')),
    ];

    void unique(String field, Iterable<String> ids) {
      final seen = <String>{};
      var i = 0;
      for (final id in ids) {
        if (id.trim().isEmpty) {
          issues.add(ValidationIssue('$field.$i.id', 'Must not be empty.'));
        } else {
          issues.check(seen.add(id), '$field.$i.id', 'Duplicate ID "$id".');
        }
        i++;
      }
    }

    unique('buildings', buildings.map((b) => b.id));
    unique('rooms', rooms.map((r) => r.id));
    unique('sources', sources.map((s) => s.id));
    unique('technicians', technicians.map((t) => t.id));
    unique('baselines', baselines.map((b) => b.id));
    if (campus case final campus?) {
      unique('campus.shopLocations', campus.shopLocations.map((p) => p.id));
    }

    final buildingIds = {for (final b in buildings) b.id};
    void knownBuilding(String? id, String path) {
      if (id == null) return;
      issues.check(buildingIds.contains(id), path, 'No building has this ID.');
    }

    for (var i = 0; i < subnets.length; i++) {
      knownBuilding(subnets[i].buildingId, 'subnets.$i.buildingId');
    }
    final matching = settings.matching;
    for (var i = 0; i < matching.aliases.length; i++) {
      knownBuilding(
        matching.aliases[i].buildingId,
        'settings.matching.aliases.$i.buildingId',
      );
    }
    for (var i = 0; i < matching.subnetBuildings.length; i++) {
      knownBuilding(
        matching.subnetBuildings[i].buildingId,
        'settings.matching.subnetBuildings.$i.buildingId',
      );
    }
    final overrides = settings.travel.pairOverrides;
    for (var i = 0; i < overrides.length; i++) {
      knownBuilding(
        overrides[i].fromBuildingId,
        'settings.travel.pairOverrides.$i.fromBuildingId',
      );
      knownBuilding(
        overrides[i].toBuildingId,
        'settings.travel.pairOverrides.$i.toBuildingId',
      );
    }
    for (var i = 0; i < rooms.length; i++) {
      final room = rooms[i];
      issues
        ..check(
          buildingIds.contains(room.buildingId),
          'rooms.$i.buildingId',
          'No building has this ID.',
        )
        ..check(
          room.weight.isFinite && room.weight > 0,
          'rooms.$i.weight',
          'Must be more than zero.',
        )
        ..check(
          room.pinnedPriority == null ||
              (room.pinnedPriority! >= 1 && room.pinnedPriority! <= 5),
          'rooms.$i.pinnedPriority',
          'Must be a level from 1 to 5.',
        );
    }

    for (var i = 0; i < sources.length; i++) {
      final url = sources[i].baseUrl;
      if (url == null) continue;
      issues
        ..check(
          url.scheme == 'https' || (url.scheme == 'http' && _isLoopback(url)),
          'sources.$i.baseUrl',
          'Use an https:// address.',
        )
        ..check(
          url.host.isNotEmpty,
          'sources.$i.baseUrl',
          'Include the server name, such as https://server.tallowmere.example.',
        );
    }

    for (var i = 0; i < technicians.length; i++) {
      knownBuilding(
        technicians[i].currentBuildingId,
        'technicians.$i.currentBuildingId',
      );
      final start = technicians[i].start;
      if (start is StartAtPlace) {
        issues.check(
          campus?.placeById(start.placeId) != null,
          'technicians.$i.start',
          'No campus place has this ID.',
        );
      }
    }

    for (var i = 0; i < subnets.length; i++) {
      issues.addAllUnder('subnets.$i', subnets[i].validate());
    }
    return issues;
  }

  static bool _isLoopback(Uri url) {
    final host = url.host.toLowerCase();
    if (host == 'localhost' || host == '::1') return true;
    return Ipv4Cidr.tryParse('127.0.0.0/8')!.contains(host);
  }

  /// Returns a copy with the given fields replaced.
  AppConfig copyWith({
    Campus? campus,
    List<Building>? buildings,
    List<Room>? rooms,
    List<SourceConfig>? sources,
    AppSettings? settings,
    List<Technician>? technicians,
    List<SubnetSpec>? subnets,
    List<NetworkBaseline>? baselines,
  }) => AppConfig(
    campus: campus ?? this.campus,
    buildings: buildings ?? this.buildings,
    rooms: rooms ?? this.rooms,
    sources: sources ?? this.sources,
    settings: settings ?? this.settings,
    technicians: technicians ?? this.technicians,
    subnets: subnets ?? this.subnets,
    baselines: baselines ?? this.baselines,
  );

  /// Encodes this configuration for export. Never includes secrets.
  ///
  /// Set [includeBaselines] to false for a smaller file without network
  /// baselines.
  JsonMap toJson({bool includeBaselines = true}) => {
    'format': formatId,
    'schemaVersion': currentSchemaVersion,
    'campus': ?campus?.toJson(),
    'buildings': [for (final b in buildings) b.toJson()],
    'rooms': [for (final r in rooms) r.toJson()],
    'sources': [for (final s in sources) s.toJson()],
    'settings': settings.toJson(),
    'technicians': [for (final t in technicians) t.toJson()],
    'subnets': [for (final s in subnets) s.toJson()],
    if (includeBaselines) 'baselines': [for (final b in baselines) b.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is AppConfig &&
      other.campus == campus &&
      deepEquality.equals(other.buildings, buildings) &&
      deepEquality.equals(other.rooms, rooms) &&
      deepEquality.equals(other.sources, sources) &&
      other.settings == settings &&
      deepEquality.equals(other.technicians, technicians) &&
      deepEquality.equals(other.subnets, subnets) &&
      deepEquality.equals(other.baselines, baselines);

  @override
  int get hashCode => Object.hash(
    campus,
    deepEquality.hash(buildings),
    deepEquality.hash(rooms),
    deepEquality.hash(sources),
    settings,
    deepEquality.hash(technicians),
    deepEquality.hash(subnets),
    deepEquality.hash(baselines),
  );

  @override
  String toString() =>
      'AppConfig(${campus?.name ?? 'not set up'}, ${buildings.length} '
      'buildings, ${rooms.length} rooms, ${sources.length} sources)';
}

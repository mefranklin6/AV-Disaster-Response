import 'dart:collection';

import 'package:meta/meta.dart';

import '../codec.dart';
import '../net_address.dart';
import '../validation.dart';

/// The kind of text a [MatchPattern] applies to.
enum MatchTarget {
  /// A room or location name from a device source, such as GVE's room name.
  roomName,

  /// A device hostname, such as `SCI-124-PROJ1`.
  hostname,

  /// A schedule location, such as "Science Hall 124".
  location,
}

/// A regular expression that pulls a building code and room number out of
/// a name.
@immutable
final class MatchPattern {
  /// Creates a pattern.
  const MatchPattern({
    required this.id,
    required this.regex,
    required this.target,
    this.label,
    this.buildingGroup = 1,
    this.roomGroup = 2,
    this.enabled = true,
  });

  /// Decodes a pattern written by [toJson].
  factory MatchPattern.fromJson(Object? json) {
    final map = asJsonMap(json, 'pattern');
    return MatchPattern(
      id: readString(map, 'id'),
      regex: readString(map, 'regex'),
      target: readEnum(map, 'target', MatchTarget.values),
      label: readOptString(map, 'label'),
      buildingGroup: readIntOr(map, 'buildingGroup', 1),
      roomGroup: readIntOr(map, 'roomGroup', 2),
      enabled: readBoolOr(map, 'enabled', true),
    );
  }

  /// Stable identifier, shown in the review queue as the rule that matched.
  final String id;

  /// The expression, matched against upper-cased text.
  final String regex;

  /// What text it applies to.
  final MatchTarget target;

  /// Optional description for the pattern editor.
  final String? label;

  /// Capture group holding the building code.
  final int buildingGroup;

  /// Capture group holding the room number.
  final int roomGroup;

  /// Whether the pipeline uses this pattern.
  final bool enabled;

  /// Compiles [regex], or returns `null` when it is invalid.
  RegExp? compile() {
    try {
      return RegExp(regex);
    } on FormatException {
      return null;
    }
  }

  /// The number of capture groups in [regex], or `null` when it is invalid.
  int? get groupCount {
    try {
      // The empty alternative always matches, so a match exists to count
      // groups on.
      return RegExp('(?:$regex)|').firstMatch('')?.groupCount;
    } on FormatException {
      return null;
    }
  }

  /// Checks the expression compiles and the groups make sense.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[];
    issues.check(id.trim().isNotEmpty, 'id', 'Must not be empty.');
    issues.check(compile() != null, 'regex', 'Not a valid regular expression.');
    issues.check(buildingGroup >= 1, 'buildingGroup', 'Must be at least 1.');
    issues.check(roomGroup >= 1, 'roomGroup', 'Must be at least 1.');
    final groups = groupCount;
    if (groups != null) {
      issues.check(
        buildingGroup <= groups,
        'buildingGroup',
        'The expression has only $groups capture groups.',
      );
      issues.check(
        roomGroup <= groups,
        'roomGroup',
        'The expression has only $groups capture groups.',
      );
    }
    issues.check(
      buildingGroup != roomGroup,
      'roomGroup',
      'Must differ from buildingGroup.',
    );
    return issues;
  }

  /// Returns a copy with the given fields replaced.
  MatchPattern copyWith({
    String? regex,
    MatchTarget? target,
    String? label,
    int? buildingGroup,
    int? roomGroup,
    bool? enabled,
  }) => MatchPattern(
    id: id,
    regex: regex ?? this.regex,
    target: target ?? this.target,
    label: label ?? this.label,
    buildingGroup: buildingGroup ?? this.buildingGroup,
    roomGroup: roomGroup ?? this.roomGroup,
    enabled: enabled ?? this.enabled,
  );

  /// Encodes this pattern as JSON.
  JsonMap toJson() => {
    'id': id,
    'regex': regex,
    'target': target.name,
    'label': ?label,
    'buildingGroup': buildingGroup,
    'roomGroup': roomGroup,
    'enabled': enabled,
  };

  @override
  bool operator ==(Object other) =>
      other is MatchPattern &&
      other.id == id &&
      other.regex == regex &&
      other.target == target &&
      other.label == label &&
      other.buildingGroup == buildingGroup &&
      other.roomGroup == roomGroup &&
      other.enabled == enabled;

  @override
  int get hashCode =>
      Object.hash(id, regex, target, label, buildingGroup, roomGroup, enabled);

  @override
  String toString() => 'MatchPattern($id, ${target.name})';
}

/// An extra spelling that maps to a building, such as the name one source
/// uses ("Sci Hall") for a building whose acronym is `SCI`.
///
/// These add to `Building.acronym` and `Building.aliases`. To add many at
/// once, import a CSV into the buildings themselves with `BuildingAliasCsv`
/// (Settings > Room matching).
@immutable
final class AliasEntry {
  /// Creates an alias entry.
  const AliasEntry({required this.alias, required this.buildingId});

  /// Decodes an entry written by [toJson].
  factory AliasEntry.fromJson(Object? json) {
    final map = asJsonMap(json, 'alias');
    return AliasEntry(
      alias: readString(map, 'alias'),
      buildingId: readString(map, 'buildingId'),
    );
  }

  /// The spelling, compared after normalization.
  final String alias;

  /// The building it means.
  final String buildingId;

  /// Encodes this entry as JSON.
  JsonMap toJson() => {'alias': alias, 'buildingId': buildingId};

  @override
  bool operator ==(Object other) =>
      other is AliasEntry &&
      other.alias == alias &&
      other.buildingId == buildingId;

  @override
  int get hashCode => Object.hash(alias, buildingId);
}

/// Maps every address in a subnet to a building, a fallback when names do
/// not match.
@immutable
final class SubnetBuilding {
  /// Creates a mapping.
  const SubnetBuilding({required this.cidr, required this.buildingId});

  /// Decodes a mapping written by [toJson].
  factory SubnetBuilding.fromJson(Object? json) {
    final map = asJsonMap(json, 'subnetBuilding');
    return SubnetBuilding(
      cidr: readString(map, 'cidr'),
      buildingId: readString(map, 'buildingId'),
    );
  }

  /// The subnet in CIDR notation.
  final String cidr;

  /// The building.
  final String buildingId;

  /// Encodes this mapping as JSON.
  JsonMap toJson() => {'cidr': cidr, 'buildingId': buildingId};

  @override
  bool operator ==(Object other) =>
      other is SubnetBuilding &&
      other.cidr == cidr &&
      other.buildingId == buildingId;

  @override
  int get hashCode => Object.hash(cidr, buildingId);
}

/// Configuration for the room and building matching pipeline.
@immutable
final class MatchingSettings {
  /// Creates matching settings. The lists are exposed read-only; the caller
  /// must not change the ones it passes in afterwards.
  const MatchingSettings({
    this._patterns = defaultPatterns,
    this._aliases = const [],
    this._subnetBuildings = const [],
  });

  /// Decodes settings written by [toJson]; missing fields take defaults.
  /// Patterns whose target this version does not know are skipped.
  factory MatchingSettings.fromJson(Object? json) {
    final map = asJsonMap(json, 'matching');
    final patterns = <MatchPattern>[];
    for (final raw in readList(map, 'patterns', (item) => item)) {
      final target = asJsonMap(raw, 'patterns')['target'];
      if (target is String &&
          !MatchTarget.values.any((t) => t.name == target)) {
        continue;
      }
      patterns.add(MatchPattern.fromJson(raw));
    }
    return MatchingSettings(
      patterns: map['patterns'] != null
          ? List.unmodifiable(patterns)
          : defaultPatterns,
      aliases: List.unmodifiable(readList(map, 'aliases', AliasEntry.fromJson)),
      subnetBuildings: List.unmodifiable(
        readList(map, 'subnetBuildings', SubnetBuilding.fromJson),
      ),
    );
  }

  /// The patterns a fresh install starts with. Group 1 is the building,
  /// group 2 the room.
  ///
  /// Patterns run on the matching pipeline's pattern form of the text
  /// (`MatchText.forPatterns`): upper-case, trimmed, whitespace collapsed,
  /// and for room names and locations underscores turned into spaces.
  /// Hyphens and periods are kept, so the separator between a building and
  /// a basement room (`SCI B05`) stays visible. The building text is then
  /// compared without spaces or punctuation, and room numbers without
  /// leading zeros.
  ///
  /// [nameThenNumber] reads a building code or name (letters, spaces, `&`,
  /// `'`, `.` and `-`, no digits), an optional separator (which may include
  /// a comma), an optional `ROOM` or `RM` and `#`, then the room number at
  /// the end of the text: `SCI 124`, `SCI-124`, `SCI124`, `Science-124`,
  /// `Science Hall 124`, `Science Hall - 124`, `SCI 0124`,
  /// `Science Hall Room 124A`, `Science Hall, Room 124`, and `SCI B05`. A room number may start with a letter (basement `B05`) only
  /// after a separator, since `SCIB05` cannot be split by a pattern; the
  /// pipeline retries that case itself.
  ///
  /// [codeNumberDevice] reads a letter code, an optional `-` or `_`, a room
  /// number, then `-`, `_`, `.` or the end: hostnames such as
  /// `SCI-124-PROJ1`, `sci124-proj1`, `SCI124-PROJ-1` and
  /// `sci-124-cp1.av.example.edu`. It is also a default for room names,
  /// since some systems name rooms after their control processor.
  static const List<MatchPattern> defaultPatterns = [
    MatchPattern(
      id: 'default-room-name',
      label: 'Building code or name, then room number',
      regex: nameThenNumber,
      target: MatchTarget.roomName,
    ),
    MatchPattern(
      id: 'default-room-name-host',
      label: 'Hostname-style room name, such as SCI-124-CP1',
      regex: codeNumberDevice,
      target: MatchTarget.roomName,
    ),
    MatchPattern(
      id: 'default-hostname',
      label: 'Building code, room number, device suffix',
      regex: codeNumberDevice,
      target: MatchTarget.hostname,
    ),
    MatchPattern(
      id: 'default-location',
      label: 'Building code or name, then room number',
      regex: nameThenNumber,
      target: MatchTarget.location,
    ),
  ];

  /// Default expression for room names and schedule locations; see
  /// [defaultPatterns].
  static const String nameThenNumber =
      r"^([A-Z&'][A-Z&'. -]*?)[ ._,-]*(?:\b(?:ROOM|RM)\b\.?[ ._-]*)?#?"
      r'((?<=[ ._#,-])0*[A-Z]\d+[A-Z]?|\d+[A-Z]?)$';

  /// Default expression for hostnames; see [defaultPatterns].
  static const String codeNumberDevice =
      r'^([A-Z]+)[-_]?((?<=[-_])0*[A-Z]\d+[A-Z]?|\d+[A-Z]?)(?=[-_.]|$)';

  final List<MatchPattern> _patterns;
  final List<AliasEntry> _aliases;
  final List<SubnetBuilding> _subnetBuildings;

  /// Patterns tried in order; the first match wins. Read-only.
  List<MatchPattern> get patterns => UnmodifiableListView(_patterns);

  /// Extra building spellings. Read-only.
  List<AliasEntry> get aliases => UnmodifiableListView(_aliases);

  /// Subnet-to-building fallbacks. Read-only.
  List<SubnetBuilding> get subnetBuildings =>
      UnmodifiableListView(_subnetBuildings);

  /// The enabled patterns for [target], in order.
  Iterable<MatchPattern> patternsFor(MatchTarget target) =>
      patterns.where((p) => p.enabled && p.target == target);

  /// Checks every pattern compiles, IDs are unique and subnets parse.
  List<ValidationIssue> validate() {
    final issues = <ValidationIssue>[];
    final ids = <String>{};
    for (var i = 0; i < patterns.length; i++) {
      issues.addAllUnder('patterns.$i', patterns[i].validate());
      issues.check(
        ids.add(patterns[i].id),
        'patterns.$i.id',
        'Duplicate pattern ID.',
      );
    }
    for (var i = 0; i < aliases.length; i++) {
      issues.check(
        aliases[i].alias.trim().isNotEmpty,
        'aliases.$i.alias',
        'Must not be empty.',
      );
    }
    for (var i = 0; i < subnetBuildings.length; i++) {
      issues.check(
        Ipv4Cidr.tryParse(subnetBuildings[i].cidr) != null,
        'subnetBuildings.$i.cidr',
        'Not a valid IPv4 CIDR.',
      );
    }
    return issues;
  }

  /// Returns a copy with the given fields replaced.
  MatchingSettings copyWith({
    List<MatchPattern>? patterns,
    List<AliasEntry>? aliases,
    List<SubnetBuilding>? subnetBuildings,
  }) => MatchingSettings(
    patterns: patterns == null ? this.patterns : List.unmodifiable(patterns),
    aliases: aliases == null ? this.aliases : List.unmodifiable(aliases),
    subnetBuildings: subnetBuildings == null
        ? this.subnetBuildings
        : List.unmodifiable(subnetBuildings),
  );

  /// Encodes these settings as JSON.
  JsonMap toJson() => {
    'patterns': [for (final p in patterns) p.toJson()],
    'aliases': [for (final a in aliases) a.toJson()],
    'subnetBuildings': [for (final s in subnetBuildings) s.toJson()],
  };

  @override
  bool operator ==(Object other) =>
      other is MatchingSettings &&
      deepEquality.equals(other.patterns, patterns) &&
      deepEquality.equals(other.aliases, aliases) &&
      deepEquality.equals(other.subnetBuildings, subnetBuildings);

  @override
  int get hashCode => Object.hash(
    deepEquality.hash(patterns),
    deepEquality.hash(aliases),
    deepEquality.hash(subnetBuildings),
  );
}

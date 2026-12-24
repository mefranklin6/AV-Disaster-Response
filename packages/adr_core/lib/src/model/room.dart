import 'package:meta/meta.dart';

import 'codec.dart';

/// A room inside a building, the unit the commander prioritizes and
/// dispatches technicians to.
@immutable
final class Room {
  /// Creates a room.
  Room({
    required this.id,
    required this.buildingId,
    required this.number,
    this.displayName,
    List<String> aliases = const [],
    this.weight = 1.0,
    this.pinnedPriority,
    this.hasSwitchedPdu = false,
    this.notes,
  }) : aliases = List.unmodifiable(aliases);

  /// Decodes a room written by [toJson].
  factory Room.fromJson(Object? json) {
    final map = asJsonMap(json, 'room');
    return Room(
      id: readString(map, 'id'),
      buildingId: readString(map, 'buildingId'),
      number: readString(map, 'number'),
      displayName: readOptString(map, 'displayName'),
      aliases: readStringList(map, 'aliases'),
      weight: readDoubleOr(map, 'weight', 1.0),
      pinnedPriority: readOptInt(map, 'pinnedPriority'),
      hasSwitchedPdu: readBoolOr(map, 'hasSwitchedPdu', false),
      notes: readOptString(map, 'notes'),
    );
  }

  /// Stable identifier.
  final String id;

  /// The building this room is in.
  final String buildingId;

  /// Room number as written on the door, such as `124A`.
  final String number;

  /// Optional friendly name, such as "Lecture Hall A".
  final String? displayName;

  /// Other spellings that sources use for this room.
  final List<String> aliases;

  /// Multiplier on the room's priority weight, for large halls or testing
  /// rooms. 1.0 is normal.
  final double weight;

  /// A priority level (1 to 5) the commander has pinned, overriding the
  /// schedule.
  final int? pinnedPriority;

  /// Whether the room has a switched PDU that the commander can power-cycle
  /// by hand. The app never switches outlets.
  final bool hasSwitchedPdu;

  /// Free-text notes for technicians. Must not hold personal data.
  final String? notes;

  /// [number] parsed for sorting.
  RoomNumber get roomNumber => RoomNumber.parse(number);

  /// [displayName] when set, else [number].
  String get label => displayName ?? number;

  /// Orders rooms by building, then low-to-high room number.
  static int compareByNumber(Room a, Room b) {
    final byBuilding = a.buildingId.compareTo(b.buildingId);
    return byBuilding != 0 ? byBuilding : a.roomNumber.compareTo(b.roomNumber);
  }

  /// Returns a copy with the given fields replaced. The `clear` flags set
  /// the matching optional field to `null`.
  Room copyWith({
    String? id,
    String? buildingId,
    String? number,
    String? displayName,
    bool clearDisplayName = false,
    List<String>? aliases,
    double? weight,
    int? pinnedPriority,
    bool clearPinnedPriority = false,
    bool? hasSwitchedPdu,
    String? notes,
    bool clearNotes = false,
  }) => Room(
    id: id ?? this.id,
    buildingId: buildingId ?? this.buildingId,
    number: number ?? this.number,
    displayName: clearDisplayName ? null : displayName ?? this.displayName,
    aliases: aliases ?? this.aliases,
    weight: weight ?? this.weight,
    pinnedPriority: clearPinnedPriority
        ? null
        : pinnedPriority ?? this.pinnedPriority,
    hasSwitchedPdu: hasSwitchedPdu ?? this.hasSwitchedPdu,
    notes: clearNotes ? null : notes ?? this.notes,
  );

  /// Encodes this room as JSON.
  JsonMap toJson() => {
    'id': id,
    'buildingId': buildingId,
    'number': number,
    'displayName': ?displayName,
    'aliases': [...aliases],
    'weight': weight,
    'pinnedPriority': ?pinnedPriority,
    'hasSwitchedPdu': hasSwitchedPdu,
    'notes': ?notes,
  };

  @override
  bool operator ==(Object other) =>
      other is Room &&
      other.id == id &&
      other.buildingId == buildingId &&
      other.number == number &&
      other.displayName == displayName &&
      deepEquality.equals(other.aliases, aliases) &&
      other.weight == weight &&
      other.pinnedPriority == pinnedPriority &&
      other.hasSwitchedPdu == hasSwitchedPdu &&
      other.notes == notes;

  @override
  int get hashCode => Object.hash(
    id,
    buildingId,
    number,
    displayName,
    deepEquality.hash(aliases),
    weight,
    pinnedPriority,
    hasSwitchedPdu,
    notes,
  );

  @override
  String toString() => 'Room($id, $buildingId $number)';
}

/// A room number parsed into a key that sorts the way people walk a
/// building: numerically, then by suffix.
///
/// The text is split into letter and digit runs, ignoring `-`, `.`, `/`, `_`
/// and spaces. Runs compare pairwise: digits numerically, letters
/// alphabetically, and a letter run before a digit run. So `B12` (basement)
/// and `G05` (ground) sort before `101`, and `124` < `124A` < `124B` < `125`.
/// Text with no digits, or with other characters, is unparseable and sorts
/// after every parseable number, in string order.
@immutable
final class RoomNumber implements Comparable<RoomNumber> {
  RoomNumber._(this.raw, this._normalized, this._runs);

  /// Parses [raw]. Never throws; see [isParsed].
  factory RoomNumber.parse(String raw) {
    final normalized = raw.trim().toUpperCase();
    if (normalized.isEmpty || !_allowed.hasMatch(normalized)) {
      return RoomNumber._(raw, normalized, null);
    }
    final runs = <Object>[];
    var hasDigits = false;
    for (final match in _run.allMatches(normalized)) {
      final text = match[0]!;
      if (_digit.hasMatch(text)) {
        if (text.length > 9) return RoomNumber._(raw, normalized, null);
        runs.add(int.parse(text));
        hasDigits = true;
      } else {
        runs.add(text);
      }
    }
    return RoomNumber._(raw, normalized, hasDigits ? runs : null);
  }

  static final RegExp _allowed = RegExp(r'^[A-Z0-9][A-Z0-9\-./_ ]*$');
  static final RegExp _run = RegExp(r'[A-Z]+|[0-9]+');
  static final RegExp _digit = RegExp(r'^[0-9]');

  /// The text as given.
  final String raw;

  final String _normalized;

  // Alternating String (letters) and int (digits) runs; null if unparseable.
  final List<Object>? _runs;

  /// Whether the text parsed into a numeric sort key.
  bool get isParsed => _runs != null;

  /// Leading letters, such as `B` in `B12`, or `null`.
  String? get prefix {
    final runs = _runs;
    return runs != null && runs.first is String ? runs.first as String : null;
  }

  /// The first number, such as 124 in `124A` or 1 in `1-120`, or `null`.
  int? get number => _runs?.whereType<int>().firstOrNull;

  /// Everything after the first number, joined, such as `A` in `124A` or
  /// `120` in `1-120`. Empty when there is nothing after it.
  String get suffix {
    final runs = _runs;
    if (runs == null) return '';
    final first = runs.indexWhere((run) => run is int);
    return runs.skip(first + 1).join();
  }

  @override
  int compareTo(RoomNumber other) {
    final a = _runs;
    final b = other._runs;
    if (a == null || b == null) {
      if (a != null) return -1;
      if (b != null) return 1;
      return _normalized.compareTo(other._normalized);
    }
    for (var i = 0; i < a.length && i < b.length; i++) {
      final x = a[i];
      final y = b[i];
      final int order;
      if (x is int && y is int) {
        order = x.compareTo(y);
      } else if (x is String && y is String) {
        order = x.compareTo(y);
      } else {
        order = x is String ? -1 : 1;
      }
      if (order != 0) return order;
    }
    if (a.length != b.length) return a.length.compareTo(b.length);
    return _normalized.compareTo(other._normalized);
  }

  /// Equal when the trimmed, upper-cased text is equal.
  @override
  bool operator ==(Object other) =>
      other is RoomNumber && other._normalized == _normalized;

  @override
  int get hashCode => _normalized.hashCode;

  @override
  String toString() => raw;
}

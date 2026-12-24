/// Internal JSON and equality helpers shared by the adr_core model classes.
///
/// This library is not exported from `package:adr_core/adr_core.dart`. Code
/// inside adr_core may import it directly when it adds its own serializable
/// types.
///
/// Error messages name the offending key and the JSON type found, never the
/// value, so a malformed file that holds a secret cannot leak it through an
/// exception message.
library;

import 'package:collection/collection.dart';

/// A decoded JSON object.
typedef JsonMap = Map<String, Object?>;

/// Deep equality for lists, sets and maps inside model classes.
const DeepCollectionEquality deepEquality = DeepCollectionEquality();

Never _bad(String key, String expected, Object? got) => throw FormatException(
  'Expected $expected for "$key", found ${_jsonTypeName(got)}.',
);

String _jsonTypeName(Object? value) => switch (value) {
  null => 'null',
  String() => 'a string',
  bool() => 'a boolean',
  num() => 'a number',
  List() => 'a list',
  Map() => 'an object',
  _ => 'an unsupported value',
};

/// Casts [value] to a JSON object or throws a [FormatException] that
/// mentions [context].
JsonMap asJsonMap(Object? value, [String context = 'value']) {
  if (value is Map<String, Object?>) return value;
  if (value is Map) {
    return value.map((k, v) => MapEntry(k.toString(), v));
  }
  _bad(context, 'an object', value);
}

/// Reads a required string.
String readString(JsonMap json, String key) {
  final value = json[key];
  if (value is String) return value;
  _bad(key, 'a string', value);
}

/// Reads an optional string; missing and `null` both give `null`.
String? readOptString(JsonMap json, String key) {
  final value = json[key];
  if (value == null || value is String) return value as String?;
  _bad(key, 'a string', value);
}

int? _toInt(Object? value) {
  if (value is int) return value;
  if (value is double && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt();
  }
  return null;
}

/// Reads a required whole number.
int readInt(JsonMap json, String key) {
  final value = json[key];
  return _toInt(value) ?? _bad(key, 'a whole number', value);
}

/// Reads an optional whole number.
int? readOptInt(JsonMap json, String key) {
  final value = json[key];
  if (value == null) return null;
  return _toInt(value) ?? _bad(key, 'a whole number', value);
}

/// Reads a whole number, or [fallback] when the key is missing or `null`.
int readIntOr(JsonMap json, String key, int fallback) =>
    readOptInt(json, key) ?? fallback;

/// Reads a required number as a double.
double readDouble(JsonMap json, String key) {
  final value = json[key];
  if (value is num) return value.toDouble();
  _bad(key, 'a number', value);
}

/// Reads an optional number as a double.
double? readOptDouble(JsonMap json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is num) return value.toDouble();
  _bad(key, 'a number', value);
}

/// Reads a number, or [fallback] when the key is missing or `null`.
double readDoubleOr(JsonMap json, String key, double fallback) =>
    readOptDouble(json, key) ?? fallback;

/// Reads a boolean, or [fallback] when the key is missing or `null`.
bool readBoolOr(JsonMap json, String key, bool fallback) {
  final value = json[key];
  if (value == null) return fallback;
  if (value is bool) return value;
  _bad(key, 'a boolean', value);
}

/// Encodes a timestamp as an ISO 8601 UTC string, such as
/// `2026-09-01T13:05:00.000Z`.
///
/// Time zone policy for every model:
/// 1. JSON always holds UTC with a `Z` suffix, so an exported file means the
///    same moment on any PC.
/// 2. Decoding gives a UTC [DateTime] ([DateTime.isUtc] is true).
/// 3. Model equality compares instants (see [sameMoment]), so a local and a
///    UTC value for the same moment are equal.
/// 4. Calendar questions such as "later today" must use local time: call
///    [DateTime.toLocal] first, because the UTC day can differ from the
///    campus day.
///
/// Sub-microsecond precision does not exist in Dart, so the round trip is
/// exact.
String encodeDate(DateTime value) => value.toUtc().toIso8601String();

DateTime _parseDate(String key, Object? value) {
  if (value is String) {
    final parsed = DateTime.tryParse(value);
    if (parsed != null) return parsed.toUtc();
  }
  _bad(key, 'an ISO 8601 timestamp', value);
}

/// Reads a required ISO 8601 timestamp as a UTC [DateTime].
///
/// Text without an offset, such as `2026-09-01T08:00:00`, is read as local
/// time on this PC before conversion; files written by [encodeDate] always
/// carry `Z`.
DateTime readDate(JsonMap json, String key) => _parseDate(key, json[key]);

/// Reads an optional ISO 8601 timestamp as a UTC [DateTime].
DateTime? readOptDate(JsonMap json, String key) {
  final value = json[key];
  return value == null ? null : _parseDate(key, value);
}

/// Reads an optional absolute URL.
///
/// A value that does not parse throws a [FormatException] that names [key]
/// but never repeats the text, which may hold a password in its user info.
Uri? readOptUri(JsonMap json, String key) {
  final value = json[key];
  if (value == null) return null;
  if (value is String) {
    final parsed = Uri.tryParse(value.trim());
    if (parsed != null) return parsed;
  }
  _bad(key, 'a URL', value);
}

/// Reads a required nested object.
JsonMap readMap(JsonMap json, String key) => asJsonMap(json[key], key);

/// Reads an optional nested object.
JsonMap? readOptMap(JsonMap json, String key) {
  final value = json[key];
  return value == null ? null : asJsonMap(value, key);
}

/// Reads a list, decoding each element with [decode]. A missing key or
/// `null` gives an empty list.
List<T> readList<T>(JsonMap json, String key, T Function(Object? item) decode) {
  final value = json[key];
  if (value == null) return <T>[];
  if (value is List) return [for (final item in value) decode(item)];
  _bad(key, 'a list', value);
}

/// Reads a list of strings. A missing key or `null` gives an empty list.
List<String> readStringList(JsonMap json, String key) => readList(
  json,
  key,
  (item) => item is String ? item : _bad(key, 'a list of strings', item),
);

/// Reads an object whose values are all strings. A missing key or `null`
/// gives an empty map.
Map<String, String> readStringMap(JsonMap json, String key) {
  final value = json[key];
  if (value == null) return <String, String>{};
  final map = asJsonMap(value, key);
  return {
    for (final MapEntry(:key, :value) in map.entries)
      key: value is String ? value : _bad(key, 'a string', value),
  };
}

/// Reads an enum by its [Enum.name], or [fallback] for a missing or
/// unrecognized value, so files written by newer versions still load.
E readEnumOr<E extends Enum>(
  JsonMap json,
  String key,
  List<E> values,
  E fallback,
) {
  final value = json[key];
  if (value is! String) return fallback;
  return values.asNameMap()[value] ?? fallback;
}

/// Reads an enum by its [Enum.name] and throws for a missing or unknown
/// value.
E readEnum<E extends Enum>(JsonMap json, String key, List<E> values) {
  final value = json[key];
  if (value is String) {
    final match = values.asNameMap()[value];
    if (match != null) return match;
  }
  _bad(key, 'one of ${values.map((v) => v.name).join(', ')}', value);
}

/// Whether two optional timestamps name the same instant, ignoring time
/// zone representation.
bool sameMoment(DateTime? a, DateTime? b) {
  if (a == null || b == null) return a == b;
  return a.isAtSameMomentAs(b);
}

/// A hash code consistent with [sameMoment].
int momentHash(DateTime? value) => value?.microsecondsSinceEpoch.hashCode ?? 0;

/// Returns an unmodifiable copy of a JSON-safe map, copying nested maps and
/// lists so the result is deeply immutable.
Map<String, Object?> freezeJsonMap(Map<String, Object?> source) =>
    Map.unmodifiable({
      for (final MapEntry(:key, :value) in source.entries)
        key: _freezeJsonValue(value),
    });

Object? _freezeJsonValue(Object? value) => switch (value) {
  Map() => freezeJsonMap(asJsonMap(value)),
  List() => List<Object?>.unmodifiable(value.map(_freezeJsonValue)),
  _ => value,
};

/// Returns a mutable deep copy of a JSON-safe map, for `toJson`.
Map<String, Object?> thawJsonMap(Map<String, Object?> source) => {
  for (final MapEntry(:key, :value) in source.entries)
    key: _thawJsonValue(value),
};

Object? _thawJsonValue(Object? value) => switch (value) {
  Map() => thawJsonMap(asJsonMap(value)),
  List() => [for (final item in value) _thawJsonValue(item)],
  _ => value,
};

import 'dart:io' show HttpDate;

import 'package:flutter/foundation.dart';

/// How long a downloaded tile may be reused, from its HTTP headers.
@immutable
class TileFreshness {
  /// Creates a freshness result.
  const TileFreshness({required this.store, required this.staleAt});

  /// Whether the tile may be written to the cache at all (`no-store` says
  /// no).
  final bool store;

  /// When the cached copy must be checked with the server again (UTC).
  final DateTime staleAt;

  /// Reads `Cache-Control` (`no-store`, `no-cache`, `max-age`), `Age`,
  /// `Expires` and `Date` from [headers] (lower-case names, as
  /// `package:http` gives them), relative to [now].
  ///
  /// Without any of them the tile is fresh for [fallback]. Stale tiles are
  /// still kept: they are checked with `If-None-Match` or
  /// `If-Modified-Since`, and shown when the tile server cannot be
  /// reached.
  factory TileFreshness.fromHeaders(
    Map<String, String> headers,
    DateTime now, {
    Duration fallback = const Duration(days: 7),
  }) {
    final utcNow = now.toUtc();
    final cacheControl = headers['cache-control']?.toLowerCase() ?? '';
    final directives = {
      for (final part in cacheControl.split(','))
        if (part.trim().isNotEmpty) part.trim(),
    };
    if (directives.contains('no-store')) {
      return TileFreshness(store: false, staleAt: utcNow);
    }
    if (directives.contains('no-cache')) {
      return TileFreshness(store: true, staleAt: utcNow);
    }
    int? maxAge;
    for (final d in directives) {
      final m = RegExp(r'^max-age\s*=\s*"?(\d+)"?$').firstMatch(d);
      if (m != null) maxAge = int.tryParse(m.group(1)!);
    }
    if (maxAge != null) {
      final age = int.tryParse(headers['age']?.trim() ?? '') ?? 0;
      final seconds = maxAge - age;
      return TileFreshness(
        store: true,
        staleAt: seconds > 0 ? utcNow.add(Duration(seconds: seconds)) : utcNow,
      );
    }
    final expires = _parseDate(headers['expires']);
    if (headers.containsKey('expires')) {
      if (expires == null) {
        // An invalid Expires means "already expired" (RFC 9111 5.3).
        return TileFreshness(store: true, staleAt: utcNow);
      }
      // Measure against the server's own clock when it sent one, so a
      // wrong PC clock does not stretch or shrink the lifetime.
      final serverNow = _parseDate(headers['date']) ?? utcNow;
      final lifetime = expires.difference(serverNow);
      return TileFreshness(
        store: true,
        staleAt: lifetime.isNegative ? utcNow : utcNow.add(lifetime),
      );
    }
    return TileFreshness(store: true, staleAt: utcNow.add(fallback));
  }

  static DateTime? _parseDate(String? value) {
    if (value == null) return null;
    try {
      return HttpDate.parse(value.trim());
    } on Object {
      return null;
    }
  }

  @override
  bool operator ==(Object other) =>
      other is TileFreshness &&
      other.store == store &&
      other.staleAt == staleAt;

  @override
  int get hashCode => Object.hash(store, staleAt);

  @override
  String toString() => 'TileFreshness(store: $store, staleAt: $staleAt)';
}

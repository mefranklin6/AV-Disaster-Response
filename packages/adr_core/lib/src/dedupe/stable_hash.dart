/// A small, stable, non-cryptographic hash for deterministic IDs.
///
/// Not exported: device and review IDs only need to be short, stable across
/// runs and platforms, and unlikely to collide within one campus. Callers
/// still resolve collisions explicitly.
library;

import 'dart:convert';

/// Returns 12 lower-case hex characters derived from [input].
///
/// Two 32-bit FNV-1a passes with different offset bases are combined, so
/// the arithmetic stays within 32 bits and gives the same answer on every
/// platform.
String shortHash(String input) {
  final bytes = utf8.encode(input);
  final a = _fnv1a32(bytes, 0x811C9DC5);
  final b = _fnv1a32(bytes, 0x050C5D1F);
  return a.toRadixString(16).padLeft(8, '0') +
      (b >> 16).toRadixString(16).padLeft(4, '0');
}

int _fnv1a32(List<int> bytes, int basis) {
  var hash = basis;
  for (final byte in bytes) {
    hash ^= byte;
    // 32-bit multiply by the FNV prime 16777619 (2^24 + 403), split so no
    // intermediate exceeds 2^53.
    hash = ((hash * 403) + ((hash & 0xFF) << 24)) & 0xFFFFFFFF;
  }
  return hash;
}

/// Every naming style of the mock campus, for every building and a spread
/// of room numbers, through the default patterns.
library;

import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

void main() {
  final matcher = campusMatcher();

  /// The confidence a GVE short name gets: exact aliases are high; the rest
  /// match part of a name (medium) or resemble one (low).
  MatchConfidence shortNameConfidence(Spec s) => switch (s.short) {
    'Kestrel' || 'Lecture' => MatchConfidence.medium,
    'PerfArts' => MatchConfidence.low,
    _ => MatchConfidence.high,
  };

  void check(
    Spec s,
    String number,
    String style,
    String text,
    MatchTarget target, {
    MatchConfidence expected = MatchConfidence.high,
    String? ip,
  }) {
    final r = matcher.match(text, target, ip: ip);
    final why = '$style "$text" -> $r\n${r.explanation}';
    expect(r.buildingId, idOf(s), reason: why);
    expect(r.roomId, '${idOf(s)}-${number.toLowerCase()}', reason: why);
    expect(r.roomNumber, number, reason: why);
    expect(r.confidence, expected, reason: why);
  }

  for (final s in specs) {
    group(s.name, () {
      test('GVE room names', () {
        for (final n in roomNumbers) {
          for (final MapEntry(key: style, value: text) in gveNames(
            s,
            n,
          ).entries) {
            check(
              s,
              n,
              style,
              text,
              MatchTarget.roomName,
              expected: style == 'shortNameDashNumber'
                  ? shortNameConfidence(s)
                  : MatchConfidence.high,
            );
          }
        }
      });

      test('hostnames', () {
        for (final n in roomNumbers) {
          for (final MapEntry(key: style, value: text) in hostnames(
            s,
            n,
          ).entries) {
            check(s, n, style, text, MatchTarget.hostname);
            check(
              s,
              n,
              '$style FQDN',
              '$text.av.example.edu',
              MatchTarget.hostname,
            );
          }
        }
      });

      test('schedule locations', () {
        for (final n in roomNumbers) {
          for (final MapEntry(key: style, value: text) in scheduleLocations(
            s,
            n,
          ).entries) {
            check(s, n, style, text, MatchTarget.location);
          }
        }
      });

      test('AV-System-Metrics client names', () {
        for (final n in roomNumbers) {
          for (final MapEntry(key: style, value: text) in avsmNames(
            s,
            n,
          ).entries) {
            check(s, n, style, text, MatchTarget.roomName);
          }
        }
      });
    });
  }

  test('the subnet lifts a resembling short name to medium', () {
    final i = specs.indexWhere((s) => s.code == 'PAC');
    check(
      specs[i],
      '124',
      'shortNameDashNumber',
      'PerfArts-124',
      MatchTarget.roomName,
      expected: MatchConfidence.medium,
      ip: ipIn(i),
    );
  });
}

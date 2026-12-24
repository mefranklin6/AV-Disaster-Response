import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/state/status_state.dart';
import 'package:av_disaster_response/ui/screens/status/status_text.dart';
import 'package:av_disaster_response/ui/widgets/time_text.dart';
import 'package:flutter_test/flutter_test.dart';

PingBaselineCheck check({
  String label = 'Ping (Fall term)',
  String? baselineLabel = 'Fall term',
  SourceStatus status = SourceStatus.ok,
  DateTime? lastSuccess,
  int hosts = 812,
  int notAnswering = 0,
  int unknown = 0,
}) => PingBaselineCheck(
  sourceId: label,
  label: label,
  baselineLabel: baselineLabel,
  status: status,
  lastSuccess: lastSuccess,
  hosts: hosts,
  notAnswering: notAnswering,
  unknown: unknown,
);

StateCounts counts(Map<DeviceState, int> by) => StateCounts.of([
  for (final MapEntry(:key, :value) in by.entries)
    for (var i = 0; i < value; i++) key,
]);

void main() {
  final now = DateTime(2026, 3, 9, 10, 30);
  const time = TimeText(use24Hour: true);

  test('the plan example reads as plain sentences', () {
    final sentences = totalsSentences(
      counts: counts({
        DeviceState.offline: 41,
        DeviceState.unknown: 12,
        DeviceState.online: 759,
      }),
      down: [
        DownSource(
          label: 'GVE',
          status: SourceStatus.unreachable,
          lastSuccess: DateTime(2026, 3, 9, 10, 2),
          unknownDevices: 12,
        ),
      ],
      now: now,
      time: time,
    );
    expect(sentences, [
      '41 of 812 tracked devices are offline.',
      '12 are unknown because GVE has not answered since 10:02.',
      '759 are online.',
    ]);
  });

  test('several failing sources are each named', () {
    final sentences = totalsSentences(
      counts: counts({DeviceState.unknown: 5, DeviceState.conflict: 1}),
      down: [
        DownSource(
          label: 'GVE',
          status: SourceStatus.authFailed,
          lastSuccess: null,
          unknownDevices: 3,
        ),
        DownSource(
          label: 'AVSM',
          status: SourceStatus.unreachable,
          lastSuccess: DateTime(2026, 3, 8, 22, 15),
          unknownDevices: 2,
        ),
      ],
      now: now,
      time: time,
    );
    expect(sentences, [
      'None of the 6 tracked devices are offline.',
      '5 are unknown.',
      'GVE did not accept the sign-in; 3 of its devices are unknown.',
      'AVSM has not answered since Mar 8 22:15; 2 of its devices are '
          'unknown.',
      '1 has sources that disagree.',
    ]);
  });

  test('no wording names a cause', () {
    final all = [
      ...totalsSentences(
        counts: counts({DeviceState.offline: 3, DeviceState.unknown: 2}),
        down: const [],
        now: now,
        time: time,
      ),
      reviewSentence(duplicates: 1, matches: 2),
    ].join(' ').toLowerCase();
    for (final cause in ['power', 'outage', 'failure', 'network down']) {
      expect(all, isNot(contains(cause)));
    }
  });

  test('only failed polls count as a source being down', () {
    expect(isSourceDown(SourceStatus.unreachable), isTrue);
    expect(isSourceDown(SourceStatus.authFailed), isTrue);
    expect(isSourceDown(SourceStatus.ok), isFalse);
    expect(isSourceDown(SourceStatus.disabled), isFalse);
  });

  test('only a failing device source makes devices read Unknown', () {
    expect(sourcesSummary(const []), 'No sources are set up.');
    expect(
      sourcesSummary(const [(kind: SourceKind.gve, status: SourceStatus.ok)]),
      '1 source. None is failing.',
    );
    expect(
      sourcesSummary(const [
        (kind: SourceKind.gve, status: SourceStatus.ok),
        (kind: SourceKind.astra, status: SourceStatus.unreachable),
      ]),
      '2 sources. 1 is failing.',
    );
    expect(
      sourcesSummary(const [
        (kind: SourceKind.gve, status: SourceStatus.authFailed),
        (kind: SourceKind.astra, status: SourceStatus.ok),
      ]),
      '2 sources. 1 is failing. Devices that only the failing device '
      'source reports show as Unknown, not Offline.',
    );
    expect(
      sourcesSummary(const [
        (kind: SourceKind.gve, status: SourceStatus.unreachable),
        (kind: SourceKind.netdisco, status: SourceStatus.misconfigured),
        (kind: SourceKind.astra, status: SourceStatus.disabled),
      ]),
      '3 sources. 2 are failing. Devices that only failing device sources '
      'report show as Unknown, not Offline.',
    );
  });

  test('shares and durations', () {
    expect(shareText(1, 300), 'under 1%');
    expect(shareText(3, 6), '50%');
    expect(shareText(0, 0), '0%');
    expect(durationText(const Duration(seconds: 20)), 'under a minute');
    expect(durationText(const Duration(minutes: 65)), '1 hour 5 minutes');
    expect(durationText(const Duration(days: 3)), '3 days');
    expect(
      reviewSentence(duplicates: 0, matches: 1),
      '1 room match waits for review.',
    );
  });

  group('network baseline line', () {
    BaselineLine line(List<PingBaselineCheck> checks, {int saved = 1}) =>
        baselineLine(
          savedBaselines: saved,
          checks: checks,
          now: now,
          time: time,
        );

    test('the plan example', () {
      expect(line([check(notAnswering: 41)]), (
        state: BaselineState.notAnswering,
        text: 'Network baseline: 41 of 812 baseline hosts are not answering.',
      ));
      expect(
        line([check(hosts: 5, notAnswering: 1)]).text,
        'Network baseline: 1 of 5 baseline hosts is not answering.',
      );
    });

    test('every host answering', () {
      expect(line([check()]), (
        state: BaselineState.answering,
        text: 'Network baseline: all 812 baseline hosts are answering.',
      ));
      expect(
        line([check(hosts: 1)]).text,
        'Network baseline: the 1 baseline host is answering.',
      );
      expect(line([check(hosts: 0)]), (
        state: BaselineState.answering,
        text:
            'Network baseline: no hosts to ping; every baseline host is '
            'retired or covered by another source.',
      ));
    });

    test('hosts without a ping result read unknown', () {
      expect(line([check(notAnswering: 2, unknown: 3)]), (
        state: BaselineState.notAnswering,
        text:
            'Network baseline: 2 of 812 baseline hosts are not answering. '
            '3 are unknown.',
      ));
      expect(line([check(unknown: 1)]), (
        state: BaselineState.unknown,
        text:
            'Network baseline: 0 of 812 baseline hosts are not answering. '
            '1 is unknown.',
      ));
    });

    test('no baseline saved, with or without ping monitoring', () {
      expect(line(const [], saved: 0), (
        state: BaselineState.noBaseline,
        text:
            'Network baseline: none saved, so no hosts are compared with '
            'one. Sweep the network and save a baseline on the Network page.',
      ));
      final gone = check(
        baselineLabel: null,
        status: SourceStatus.misconfigured,
        hosts: 0,
      );
      expect(line([gone], saved: 0).state, BaselineState.noBaseline);
      expect(line([gone]), (
        state: BaselineState.noBaseline,
        text:
            'Network baseline: none saved for ping monitoring, so no hosts '
            'are compared with one. Save a baseline on the Network page.',
      ));
    });

    test('ping monitoring off', () {
      expect(line(const []), (
        state: BaselineState.monitoringOff,
        text:
            'Network baseline: ping monitoring is off, so the hosts of the '
            'saved baseline are not checked. Turn it on from the Network '
            'page.',
      ));
      expect(
        line(const [], saved: 2).text,
        contains('the saved baselines are not checked'),
      );
    });

    test('a failing ping source gives Unknown, never Offline', () {
      expect(
        line([
          check(
            status: SourceStatus.unreachable,
            lastSuccess: DateTime(2026, 3, 9, 10, 2),
            unknown: 812,
          ),
        ]),
        (
          state: BaselineState.unknown,
          text:
              'Network baseline: Unknown. Ping (Fall term) has not answered '
              'since 10:02, so its 812 baseline hosts read Unknown, not '
              'Offline.',
        ),
      );
      expect(
        line([check(status: SourceStatus.degraded, hosts: 1, unknown: 1)]).text,
        'Network baseline: Unknown. Ping (Fall term) could not confirm this '
        "PC's own network connection, so its 1 baseline host reads Unknown, "
        'not Offline.',
      );
    });

    test('several ping sources: counts add up, a failing one is named', () {
      expect(
        line([
          check(label: 'Ping A', hosts: 10, notAnswering: 4),
          check(label: 'Ping B', hosts: 5, notAnswering: 1),
          check(
            label: 'Ping C',
            status: SourceStatus.authFailed,
            hosts: 7,
            unknown: 7,
          ),
          check(label: 'Ping D', status: SourceStatus.neverRun, hosts: 3),
        ], saved: 3),
        (
          state: BaselineState.notAnswering,
          text:
              'Network baseline: 5 of 15 baseline hosts are not answering. '
              'Ping C did not accept the sign-in, so its 7 baseline hosts '
              'read Unknown, not Offline. Ping D has not checked its 3 '
              'baseline hosts yet.',
        ),
      );
    });

    test('a source not checked yet keeps the others from All answering', () {
      expect(
        line([
          check(label: 'Ping A', hosts: 10),
          check(label: 'Ping B', status: SourceStatus.neverRun, hosts: 3),
        ], saved: 2),
        (
          state: BaselineState.unknown,
          text:
              'Network baseline: all 10 baseline hosts are answering. '
              'Ping B has not checked its 3 baseline hosts yet.',
        ),
      );
      // Still Not answering when a reporting source has hosts down.
      expect(
        line([
          check(label: 'Ping A', hosts: 10, notAnswering: 1),
          check(label: 'Ping B', status: SourceStatus.neverRun, hosts: 3),
        ], saved: 2).state,
        BaselineState.notAnswering,
      );
    });

    test('a source watching a deleted baseline is named', () {
      expect(
        line([
          check(label: 'Ping A', hosts: 10),
          check(
            label: 'Ping B',
            baselineLabel: null,
            status: SourceStatus.misconfigured,
            hosts: 0,
          ),
        ], saved: 1),
        (
          state: BaselineState.answering,
          text:
              'Network baseline: all 10 baseline hosts are answering. '
              'Ping B watches a baseline that is not saved, so it checks no '
              'hosts.',
        ),
      );
    });

    test('not checked yet', () {
      expect(line([check(status: SourceStatus.neverRun, hosts: 4)]), (
        state: BaselineState.notChecked,
        text:
            'Network baseline: not checked yet. Ping (Fall term) has not '
            'checked its 4 baseline hosts yet.',
      ));
    });

    test('names no cause', () {
      final all = [
        for (final status in SourceStatus.values)
          line([check(status: status, notAnswering: 3)]).text,
        line(const [], saved: 0).text,
        line(const []).text,
      ].join(' ').toLowerCase();
      for (final cause in ['power', 'outage', 'failure', 'network down']) {
        expect(all, isNot(contains(cause)));
      }
    });
  });
}

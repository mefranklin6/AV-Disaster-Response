import 'package:adr_core/adr_core.dart';
import 'package:intl/intl.dart';

import '../../../state/status_state.dart';
import '../../widgets/time_text.dart';

/// Plain, factual wording for the status board. Nothing here guesses a
/// cause: it states counts, times and what a source did or did not do.

/// Sources of these kinds are built from vendor documentation and tested
/// against the mock servers only.
const Set<String> untestedSourceKinds = {'netdisco', 'astra'};

/// The tag shown on sources that are built from vendor documentation and
/// tested against the mock servers only.
const String untestedSourceText =
    'Built from vendor docs; tested against mock servers only';

/// Whether [kind] is built from vendor documentation only.
bool isUntestedKind(SourceKind kind) => untestedSourceKinds.contains(kind.name);

/// Whether [status] means the source's last poll gave no usable data
/// (so its devices read Unknown). A source that has not run yet, or is
/// turned off, is not down.
bool isSourceDown(SourceStatus status) => switch (status) {
  SourceStatus.unreachable ||
  SourceStatus.authFailed ||
  SourceStatus.misconfigured => true,
  _ => false,
};

/// A device source whose last poll failed, and how many of the devices it
/// reports read Unknown.
class DownSource {
  /// Creates the fact.
  const DownSource({
    required this.label,
    required this.status,
    required this.lastSuccess,
    required this.unknownDevices,
  });

  /// The source's name, such as "GVE (main)".
  final String label;

  /// Why its data is not usable.
  final SourceStatus status;

  /// When it last returned usable data, or null.
  final DateTime? lastSuccess;

  /// Devices it reports that read Unknown.
  final int unknownDevices;
}

/// The time of [moment]: "10:02" today, "Mar 8 10:02" on another day.
String momentText(DateTime moment, DateTime now, TimeText time) {
  final local = moment.toLocal();
  final today = now.toLocal();
  final sameDay =
      local.year == today.year &&
      local.month == today.month &&
      local.day == today.day;
  if (sameDay) return time.clock(local);
  return '${DateFormat('MMM d').format(local)} ${time.clock(local)}';
}

/// How old data is: "under a minute", "1 minute", "3 hours 5 minutes",
/// "2 days".
String durationText(Duration age) {
  if (age.isNegative || age.inMinutes < 1) return 'under a minute';
  if (age.inHours < 1) return _count(age.inMinutes, 'minute');
  if (age.inDays < 2) {
    final minutes = age.inMinutes % 60;
    final hours = _count(age.inHours, 'hour');
    return minutes == 0 ? hours : '$hours ${_count(minutes, 'minute')}';
  }
  return _count(age.inDays, 'day');
}

/// What [source] did, as the end of a sentence that starts with its
/// name: "has not answered since 10:02".
String downReason(DownSource source, DateTime now, TimeText time) {
  final last = source.lastSuccess;
  final since = last == null ? null : momentText(last, now, time);
  return switch (source.status) {
    SourceStatus.authFailed => 'did not accept the sign-in',
    SourceStatus.misconfigured => 'has settings that could not be used',
    _ =>
      since == null
          ? 'has not returned data yet'
          : 'has not answered since $since',
  };
}

/// The totals as short sentences, such as "41 of 812 tracked devices are
/// offline." and "12 are unknown because GVE has not answered since
/// 10:02."
///
/// Devices of a source that is down are counted as unknown, never offline.
List<String> totalsSentences({
  required StateCounts counts,
  required List<DownSource> down,
  required DateTime now,
  required TimeText time,
}) {
  final total = counts.total;
  if (total == 0) return const ['No devices are tracked yet.'];
  final sentences = <String>[];
  final offline = counts.offline;
  sentences.add(
    offline == 0
        ? 'None of the ${_count(total, 'tracked device')} '
              '${total == 1 ? 'is' : 'are'} offline.'
        : '$offline of ${_count(total, 'tracked device')} '
              '${_be(offline)} offline.',
  );
  final unknown = counts.unknown;
  if (unknown > 0) {
    final explained = [
      for (final d in down)
        if (d.unknownDevices > 0) d,
    ];
    if (explained.length == 1 && explained.single.unknownDevices == unknown) {
      final d = explained.single;
      sentences.add(
        '$unknown ${_be(unknown)} unknown because ${d.label} '
        '${downReason(d, now, time)}.',
      );
    } else if (explained.isEmpty) {
      sentences.add(
        '$unknown ${_be(unknown)} unknown: no source has a current reading '
        'for ${unknown == 1 ? 'it' : 'them'}.',
      );
    } else {
      sentences.add('$unknown ${_be(unknown)} unknown.');
      for (final d in explained) {
        sentences.add(
          '${d.label} ${downReason(d, now, time)}; '
          '${d.unknownDevices} of its devices ${_be(d.unknownDevices)} '
          'unknown.',
        );
      }
    }
  }
  final degraded = counts.degraded;
  if (degraded > 0) sentences.add('$degraded ${_be(degraded)} degraded.');
  final conflict = counts.conflict;
  if (conflict > 0) {
    sentences.add(
      '$conflict ${conflict == 1 ? 'has' : 'have'} sources that disagree.',
    );
  }
  final online = counts.online;
  if (online > 0) sentences.add('$online ${_be(online)} online.');
  return sentences;
}

/// The line above the source cards, such as "3 sources. 1 is failing."
///
/// When a device source is failing it adds that the devices only failing
/// sources report read Unknown, not Offline. A failing schedule source
/// does not change any device's state, so it gets no such sentence.
String sourcesSummary(List<({SourceKind kind, SourceStatus status})> sources) {
  if (sources.isEmpty) return 'No sources are set up.';
  final total = sources.length;
  final failing = [
    for (final s in sources)
      if (isSourceDown(s.status)) s,
  ];
  final head = _count(total, 'source');
  if (failing.isEmpty) return '$head. None ${_be(total)} failing.';
  final down = failing.length;
  final devices = failing.where((s) => s.kind.providesDevices).length;
  return '$head. $down ${_be(down)} failing.'
      '${devices == 0 ? '' : ' Devices that only ${devices == 1 ? 'the failing device source reports' : 'failing device sources report'} show as Unknown, not Offline.'}';
}

/// "3 possible duplicates and 4 room matches wait for review."
String reviewSentence({required int duplicates, required int matches}) {
  final total = duplicates + matches;
  if (total == 0) return 'Nothing waits for review.';
  final parts = [
    if (duplicates > 0) _count(duplicates, 'possible duplicate device'),
    if (matches > 0) _count(matches, 'room match', 'room matches'),
  ];
  return '${parts.join(' and ')} ${total == 1 ? 'waits' : 'wait'} for '
      'review.';
}

/// What the network baseline line says, as one state.
enum BaselineState {
  /// No baseline is saved, or ping monitoring watches one that is gone.
  noBaseline,

  /// Baselines are saved but no ping source is turned on.
  monitoringOff,

  /// Ping monitoring is on but has not reported yet.
  notChecked,

  /// Some baseline hosts have no current ping result, for example because
  /// the ping source is failing. Never Offline.
  unknown,

  /// Every baseline host answered.
  answering,

  /// Some baseline hosts are not answering.
  notAnswering,
}

/// The baseline line: its state and its sentences.
typedef BaselineLine = ({BaselineState state, String text});

/// "Network baseline: 41 of 812 baseline hosts are not answering.", from
/// the enabled ping sources in [checks] and the number of saved baselines.
///
/// A ping source that is failing, or that could not confirm this PC's own
/// network connection, makes its hosts Unknown, never Offline.
BaselineLine baselineLine({
  required int savedBaselines,
  required List<PingBaselineCheck> checks,
  required DateTime now,
  required TimeText time,
}) {
  const head = 'Network baseline:';
  final watched = [
    for (final c in checks)
      if (c.baselineLabel != null) c,
  ];
  if (savedBaselines == 0 || (checks.isNotEmpty && watched.isEmpty)) {
    return (
      state: BaselineState.noBaseline,
      text: checks.isEmpty
          ? '$head none saved, so no hosts are compared with one. Sweep the '
                'network and save a baseline on the Network page.'
          : '$head none saved for ping monitoring, so no hosts are compared '
                'with one. Save a baseline on the Network page.',
    );
  }
  if (checks.isEmpty) {
    return (
      state: BaselineState.monitoringOff,
      text:
          '$head ping monitoring is off, so the hosts of the saved '
          '${savedBaselines == 1 ? 'baseline are' : 'baselines are'} not '
          'checked. Turn it on from the Network page.',
    );
  }

  final down = <PingBaselineCheck>[];
  final pending = <PingBaselineCheck>[];
  final reporting = <PingBaselineCheck>[];
  for (final c in watched) {
    if (isSourceDown(c.status) || c.status == SourceStatus.degraded) {
      down.add(c);
    } else if (c.status == SourceStatus.ok) {
      reporting.add(c);
    } else {
      pending.add(c);
    }
  }

  final sentences = <String>[];
  var hosts = 0;
  var notAnswering = 0;
  var unknown = 0;
  for (final c in reporting) {
    hosts += c.hosts;
    notAnswering += c.notAnswering;
    unknown += c.unknown;
  }
  if (reporting.isNotEmpty) {
    if (hosts == 0) {
      sentences.add(
        '$head no hosts to ping; every baseline host is retired or covered '
        'by another source.',
      );
    } else if (notAnswering == 0 && unknown == 0) {
      sentences.add(
        hosts == 1
            ? '$head the 1 baseline host is answering.'
            : '$head all $hosts baseline hosts are answering.',
      );
    } else {
      sentences.add(
        '$head $notAnswering of ${_count(hosts, 'baseline host')} '
        '${_be(notAnswering)} not answering.',
      );
      if (unknown > 0) {
        sentences.add('$unknown ${_be(unknown)} unknown.');
      }
    }
  } else if (down.isNotEmpty) {
    sentences.add('$head Unknown.');
  } else {
    sentences.add('$head not checked yet.');
  }
  for (final c in down) {
    final reason = c.status == SourceStatus.degraded
        ? 'could not confirm this PC\'s own network connection'
        : downReason(
            DownSource(
              label: c.label,
              status: c.status,
              lastSuccess: c.lastSuccess,
              unknownDevices: c.hosts,
            ),
            now,
            time,
          );
    sentences.add(
      '${c.label} $reason, so ${c.hosts == 1 ? 'its 1 baseline host reads' : 'its ${c.hosts} baseline hosts read'} '
      'Unknown, not Offline.',
    );
  }
  for (final c in pending) {
    sentences.add(
      '${c.label} has not checked its '
      '${_count(c.hosts, 'baseline host')} yet.',
    );
  }

  for (final c in checks) {
    if (c.baselineLabel == null) {
      sentences.add(
        '${c.label} watches a baseline that is not saved, so it checks no '
        'hosts.',
      );
    }
  }

  // A source that has not checked its hosts yet leaves them Unknown, so
  // the others answering does not make the whole baseline "All answering".
  final state = notAnswering > 0
      ? BaselineState.notAnswering
      : down.isNotEmpty ||
            unknown > 0 ||
            (pending.isNotEmpty && reporting.isNotEmpty)
      ? BaselineState.unknown
      : reporting.isNotEmpty
      ? BaselineState.answering
      : BaselineState.notChecked;
  return (state: state, text: sentences.join(' '));
}

/// A share as a whole percentage, such as "86%". Shares above 0 that
/// round to 0 read "under 1%".
String shareText(int part, int whole) {
  if (whole == 0 || part == 0) return '0%';
  final percent = part * 100 / whole;
  if (percent < 1) return 'under 1%';
  return '${percent.round()}%';
}

String _be(int n) => n == 1 ? 'is' : 'are';

String _count(int n, String singular, [String? pluralForm]) =>
    plural(n, singular, pluralForm);

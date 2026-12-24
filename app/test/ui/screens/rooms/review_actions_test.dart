// The state-backed review actions resolve a bulk selection in one step:
// one save and one re-merge for links and splits, one preferences save
// for dismissals.

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/state/status_state.dart';
import 'package:av_disaster_response/ui/screens/rooms/review_actions.dart';
import 'package:flutter_test/flutter_test.dart';

import 'rooms_harness.dart';

void main() {
  testRooms('linking every duplicate is one merge, in one step', (
    tester,
  ) async {
    final r = await pumpRooms(tester);
    final status = r.app.status;
    final items = status.dedupeReview;
    expect(items.length, greaterThan(1), reason: 'a real bulk selection');
    final devicesBefore = status.activeDevices.length;

    var merges = 0;
    final sub = r.app.monitor.snapshots.listen((_) => merges++);
    addTearDown(sub.cancel);
    final progress = <(int, int)>[];
    final actions = StateReviewActions(
      status: status,
      config: r.app.configState,
    );
    final run = actions.linkAll(
      items,
      onProgress: (done, total) => progress.add((done, total)),
    );
    await drain(tester);
    final outcome = await run;

    expect(merges, 1);
    expect(outcome.done, items.length);
    expect(outcome.failed, 0);
    expect(progress, [(0, items.length), (items.length, items.length)]);
    expect(r.app.monitor.decisions.links, hasLength(items.length));
    expect(status.dedupeReview, isEmpty);
    expect(status.activeDevices, hasLength(devicesBefore - items.length));
  });

  testRooms('keeping every duplicate apart is one merge', (tester) async {
    final r = await pumpRooms(tester);
    final status = r.app.status;
    final items = status.dedupeReview;
    var merges = 0;
    final sub = r.app.monitor.snapshots.listen((_) => merges++);
    addTearDown(sub.cancel);
    final run = StateReviewActions(
      status: status,
      config: r.app.configState,
    ).keepAllSeparate(items);
    await drain(tester);
    final outcome = await run;
    expect(merges, 1);
    expect(outcome.done, items.length);
    expect(r.app.monitor.decisions.splits, hasLength(items.length));
  });

  testRooms('dismissing a selection changes the board once', (tester) async {
    final r = await pumpRooms(tester);
    final status = r.app.status;
    final ids = [
      for (final i in status.dedupeReview) i.id,
      for (final m in status.matchReview) StatusState.reviewIdOf(m),
    ];
    expect(ids.length, greaterThan(1));
    var changes = 0;
    void count() => changes++;
    status.addListener(count);
    addTearDown(() => status.removeListener(count));
    final progress = <(int, int)>[];
    final run = StateReviewActions(
      status: status,
      config: r.app.configState,
    ).dismissAll(ids, onProgress: (d, t) => progress.add((d, t)));
    await drain(tester);
    final outcome = await run;
    expect(changes, 1);
    expect(outcome.done, ids.length);
    expect(progress, [(0, ids.length), (ids.length, ids.length)]);
    expect(status.reviewCount, 0);
  });

  testRooms('assigning suggested rooms places every device in one merge; a '
      'device no longer reported fails on its own', (tester) async {
    final r = await pumpRooms(tester);
    final status = r.app.status;
    final cfg = r.app.configState.config;
    final queued = [
      for (final i in status.matchReview)
        if (i.subject == ReviewSubject.device && suggestionFor(i, cfg) != null)
          i,
    ];
    expect(queued, isNotEmpty);
    final first = queued.first;
    // A second real device with the same suggestion, so one merge for two
    // placements shows the batching (one at a time would merge twice).
    final other = status.activeDevices.firstWhere(
      (d) => d.id != first.subjectId,
    );
    final devices = [
      ...queued,
      MatchReviewItem(
        subject: ReviewSubject.device,
        subjectId: other.id,
        label: other.displayName,
        reason: first.reason,
        explanation: first.explanation,
        candidates: first.candidates,
      ),
    ];
    final ghost = MatchReviewItem(
      subject: ReviewSubject.device,
      subjectId: 'no-such-device',
      label: 'Gone',
      reason: first.reason,
      explanation: first.explanation,
      candidates: first.candidates,
    );

    var merges = 0;
    final sub = r.app.monitor.snapshots.listen((_) => merges++);
    addTearDown(sub.cancel);
    final progress = <(int, int)>[];
    final total = devices.length + 1;
    final run = StateReviewActions(status: status, config: r.app.configState)
        .assignSuggested(
          [...devices, ghost],
          onProgress: (d, t) {
            progress.add((d, t));
          },
        );
    await drain(tester);
    final outcome = await run;

    expect(merges, 1, reason: 'one re-merge for every placement');
    expect(outcome.done, devices.length);
    expect(outcome.failed, 1);
    expect(outcome.skipped, 0);
    expect(progress, [(1, total), (total, total)]);
    expect(r.app.monitor.decisions.rooms, hasLength(devices.length));
  });

  testRooms('an empty selection does nothing', (tester) async {
    final r = await pumpRooms(tester);
    var merges = 0;
    final sub = r.app.monitor.snapshots.listen((_) => merges++);
    addTearDown(sub.cancel);
    final actions = StateReviewActions(
      status: r.app.status,
      config: r.app.configState,
    );
    final outcome = await actions.linkAll(const []);
    await drain(tester);
    expect(outcome.done, 0);
    expect(merges, 0);
  });
}

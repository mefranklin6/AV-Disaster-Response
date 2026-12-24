import 'package:adr_core/adr_core.dart';

import '../../../state/app_config_state.dart';
import '../../../state/status_state.dart';
import 'room_picker.dart';

/// A review action that could not be done, with a message written for the
/// commander. The message never holds secrets or names; it is safe to show.
class ReviewActionException implements Exception {
  /// Creates the exception.
  const ReviewActionException(this.message);

  /// The sentence shown next to the queue.
  final String message;

  @override
  String toString() => message;
}

/// Reports bulk progress: [done] of [total] items handled.
typedef BulkProgress = void Function(int done, int total);

/// What a bulk action did.
class BulkOutcome {
  /// Creates an outcome.
  const BulkOutcome({required this.done, this.skipped = 0, this.failed = 0});

  /// Items resolved.
  final int done;

  /// Items the action does not apply to.
  final int skipped;

  /// Items that failed.
  final int failed;
}

/// The ways the review queue resolves items.
///
/// The screen talks to this interface, not to the state classes, so a
/// batched state API can replace [StateReviewActions] without touching the
/// widgets.
abstract interface class ReviewActions {
  /// Places a device, or teaches the room a schedule location's text.
  Future<void> assign(MatchReviewItem item, RoomChoice choice);

  /// Merges the item's identities into one device.
  Future<void> link(DedupeReviewItem item);

  /// Keeps the item's identities apart.
  Future<void> keepSeparate(DedupeReviewItem item);

  /// Hides an item ([StatusState.reviewIdOf] or [DedupeReviewItem.id]).
  Future<void> dismiss(String reviewId);

  /// Assigns each item to its first suggestion that names a usable place.
  Future<BulkOutcome> assignSuggested(
    List<MatchReviewItem> items, {
    BulkProgress? onProgress,
  });

  /// Links every item.
  Future<BulkOutcome> linkAll(
    List<DedupeReviewItem> items, {
    BulkProgress? onProgress,
  });

  /// Keeps every item's identities apart.
  Future<BulkOutcome> keepAllSeparate(
    List<DedupeReviewItem> items, {
    BulkProgress? onProgress,
  });

  /// Dismisses every ID.
  Future<BulkOutcome> dismissAll(
    List<String> reviewIds, {
    BulkProgress? onProgress,
  });
}

/// The suggestion [assignSuggested] would use for [item], or null.
///
/// A device can go to a building without a room; a schedule location needs
/// a room, because its text becomes one of the room's aliases.
MatchCandidate? suggestionFor(MatchReviewItem item, AppConfig config) {
  for (final c in item.candidates) {
    if (config.buildingById(c.buildingId) == null) continue;
    final room = c.roomId;
    if (room != null && config.roomById(room) == null) continue;
    if (item.subject == ReviewSubject.scheduleLocation && room == null) {
      continue;
    }
    return c;
  }
  return null;
}

/// [ReviewActions] over [StatusState] and [AppConfigState].
///
/// Device decisions go through [StatusState.applyReviewDecisions]: a bulk
/// action over any number of items is one save and one re-merge, so it
/// completes in one step. Dismissals are one preferences save through
/// [StatusState.dismissReviews]. Schedule locations are resolved by adding
/// the location text to the room's aliases, all in one configuration save.
class StateReviewActions implements ReviewActions {
  /// Creates the actions.
  StateReviewActions({required this.status, required this.config});

  /// Devices and review decisions.
  final StatusState status;

  /// Rooms and their aliases.
  final AppConfigState config;

  @override
  Future<void> assign(MatchReviewItem item, RoomChoice choice) async {
    switch (item.subject) {
      case ReviewSubject.device:
        final device = status.deviceById(item.subjectId);
        if (device == null) {
          throw const ReviewActionException(
            'The device is no longer reported.',
          );
        }
        await status.assignRoom(
          device,
          buildingId: choice.buildingId,
          roomId: choice.roomId,
        );
      case ReviewSubject.scheduleLocation:
        final room = choice.roomId;
        if (room == null) {
          throw const ReviewActionException('Pick a room, not a building.');
        }
        await _addAliases({
          room: {item.subjectId},
        });
    }
  }

  Future<void> _addAliases(Map<String, Set<String>> byRoom) async {
    final issues = await config.edit(
      (c) => c.copyWith(
        rooms: [
          for (final r in c.rooms)
            if (byRoom[r.id] case final add?)
              r.copyWith(aliases: {...r.aliases, ...add}.toList())
            else
              r,
        ],
      ),
    );
    if (issues.isNotEmpty) {
      throw ReviewActionException(
        'The configuration was not saved. ${issues.first.message}',
      );
    }
  }

  @override
  Future<void> link(DedupeReviewItem item) =>
      status.linkIdentities(item.identityKeys);

  @override
  Future<void> keepSeparate(DedupeReviewItem item) =>
      status.splitIdentities(item.identityKeys);

  @override
  Future<void> dismiss(String reviewId) => status.dismissReview(reviewId);

  @override
  Future<BulkOutcome> assignSuggested(
    List<MatchReviewItem> items, {
    BulkProgress? onProgress,
  }) async {
    final cfg = config.config;
    final aliases = <String, Set<String>>{};
    final placements = <RoomPlacement>[];
    var skipped = 0;
    var gone = 0;
    for (final item in items) {
      final c = suggestionFor(item, cfg);
      if (c == null) {
        skipped++;
      } else if (item.subject == ReviewSubject.scheduleLocation) {
        (aliases[c.roomId!] ??= {}).add(item.subjectId);
      } else if (status.deviceById(item.subjectId) case final device?) {
        placements.add((
          device: device,
          buildingId: c.buildingId,
          roomId: c.roomId,
        ));
      } else {
        // No longer reported, so there is nothing to place.
        gone++;
      }
    }
    final aliasCount = aliases.values.fold(0, (n, s) => n + s.length);
    final total = aliasCount + placements.length + gone;
    var done = 0;
    var failed = gone;
    onProgress?.call(failed, total);
    if (aliases.isNotEmpty) {
      try {
        await _addAliases(aliases);
        done += aliasCount;
      } on Object {
        failed += aliasCount;
      }
      onProgress?.call(done + failed, total);
    }
    if (placements.isNotEmpty) {
      try {
        await status.applyReviewDecisions(rooms: placements);
        done += placements.length;
      } on Object {
        failed += placements.length;
      }
      onProgress?.call(done + failed, total);
    }
    return BulkOutcome(done: done, skipped: skipped, failed: failed);
  }

  /// Runs [action] once over all [count] items: they succeed or fail
  /// together, and progress goes from none to all in one step.
  Future<BulkOutcome> _batch(
    int count,
    Future<void> Function() action,
    BulkProgress? onProgress,
  ) async {
    if (count == 0) return const BulkOutcome(done: 0);
    onProgress?.call(0, count);
    BulkOutcome outcome;
    try {
      await action();
      outcome = BulkOutcome(done: count);
    } on Object {
      outcome = BulkOutcome(done: 0, failed: count);
    }
    onProgress?.call(count, count);
    return outcome;
  }

  @override
  Future<BulkOutcome> linkAll(
    List<DedupeReviewItem> items, {
    BulkProgress? onProgress,
  }) => _batch(
    items.length,
    () => status.applyReviewDecisions(
      links: [for (final i in items) i.identityKeys],
    ),
    onProgress,
  );

  @override
  Future<BulkOutcome> keepAllSeparate(
    List<DedupeReviewItem> items, {
    BulkProgress? onProgress,
  }) => _batch(
    items.length,
    () => status.applyReviewDecisions(
      splits: [for (final i in items) i.identityKeys],
    ),
    onProgress,
  );

  @override
  Future<BulkOutcome> dismissAll(
    List<String> reviewIds, {
    BulkProgress? onProgress,
  }) => _batch(
    reviewIds.length,
    () => status.dismissReviews(reviewIds),
    onProgress,
  );
}

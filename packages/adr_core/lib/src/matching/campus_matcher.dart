import 'package:meta/meta.dart';

import '../model/app_config.dart';
import '../model/codec.dart';
import '../model/device.dart';
import '../model/identity.dart';
import '../model/schedule.dart';
import '../model/settings/matching_settings.dart';
import 'match_result.dart';
import 'match_text.dart';
import 'room_matcher.dart';
import 'room_proposals.dart';

/// Which piece of data a [MatchEvidence] came from.
enum MatchField {
  /// `DeviceIdentity.roomHint`, matched as a room name, then as a location.
  roomHint,

  /// `DeviceIdentity.hostname`.
  hostname,

  /// `DeviceIdentity.ip`, through subnet mappings alone.
  address,

  /// `ScheduleEntry.locationText`.
  location,
}

/// One match made for a device or schedule location, with where its text
/// came from.
@immutable
final class MatchEvidence {
  /// Creates evidence.
  const MatchEvidence({
    this.identityKey,
    required this.field,
    required this.result,
  });

  /// Decodes evidence written by [toJson].
  factory MatchEvidence.fromJson(Object? json) {
    final map = asJsonMap(json, 'evidence');
    return MatchEvidence(
      identityKey: readOptString(map, 'identityKey'),
      field: readEnum(map, 'field', MatchField.values),
      result: MatchResult.fromJson(map['result']),
    );
  }

  /// `DeviceIdentity.key` (`sourceId/nativeId`) of the identity, or `null`
  /// for a schedule location.
  final String? identityKey;

  /// The field the text came from.
  final MatchField field;

  /// The match.
  final MatchResult result;

  /// Encodes this evidence as JSON.
  JsonMap toJson() => {
    'identityKey': ?identityKey,
    'field': field.name,
    'result': result.toJson(),
  };

  @override
  bool operator ==(Object other) =>
      other is MatchEvidence &&
      other.identityKey == identityKey &&
      other.field == field &&
      other.result == result;

  @override
  int get hashCode => Object.hash(identityKey, field, result);
}

/// Why something is in the review queue.
enum ReviewReason {
  /// Nothing matched.
  unmatched,

  /// The best match is below the confidence needed to assign it.
  lowConfidence,

  /// Two identities of one device point to different buildings or rooms.
  conflict,

  /// A schedule location matched a building but no room number.
  buildingOnly,
}

/// What a [MatchReviewItem] is about.
enum ReviewSubject {
  /// A device; the subject ID is `Device.id`.
  device,

  /// Every schedule entry with one location text; the subject ID is that
  /// text.
  scheduleLocation,
}

/// An entry in the review queue: a device or schedule location the
/// commander should confirm or assign by hand.
///
/// To resolve one, set the device's room with `manualRoomAssignment`, or
/// add the schedule location text as an alias of the room (`Room.aliases`)
/// so the next run matches it.
@immutable
final class MatchReviewItem {
  /// Creates an item.
  MatchReviewItem({
    required this.subject,
    required this.subjectId,
    required this.label,
    required this.reason,
    required this.explanation,
    List<MatchCandidate> candidates = const [],
    List<MatchEvidence> evidence = const [],
    this.occurrences = 1,
  }) : candidates = List.unmodifiable(candidates),
       evidence = List.unmodifiable(evidence);

  /// Decodes an item written by [toJson].
  factory MatchReviewItem.fromJson(Object? json) {
    final map = asJsonMap(json, 'reviewItem');
    return MatchReviewItem(
      subject: readEnum(map, 'subject', ReviewSubject.values),
      subjectId: readString(map, 'subjectId'),
      label: readString(map, 'label'),
      reason: readEnum(map, 'reason', ReviewReason.values),
      explanation: readString(map, 'explanation'),
      candidates: readList(map, 'candidates', MatchCandidate.fromJson),
      evidence: readList(map, 'evidence', MatchEvidence.fromJson),
      occurrences: readIntOr(map, 'occurrences', 1),
    );
  }

  /// What the item is about.
  final ReviewSubject subject;

  /// The device ID or location text.
  final String subjectId;

  /// What to show: the device's name or the location text.
  final String label;

  /// Why it needs review.
  final ReviewReason reason;

  /// What the pipeline found, as plain facts.
  final String explanation;

  /// Buildings or rooms it could be, best first.
  final List<MatchCandidate> candidates;

  /// Every match made for it.
  final List<MatchEvidence> evidence;

  /// For a schedule location, how many entries use it; otherwise 1.
  final int occurrences;

  /// Encodes this item as JSON.
  JsonMap toJson() => {
    'subject': subject.name,
    'subjectId': subjectId,
    'label': label,
    'reason': reason.name,
    'explanation': explanation,
    'candidates': [for (final c in candidates) c.toJson()],
    'evidence': [for (final e in evidence) e.toJson()],
    'occurrences': occurrences,
  };

  @override
  bool operator ==(Object other) =>
      other is MatchReviewItem &&
      other.subject == subject &&
      other.subjectId == subjectId &&
      other.label == label &&
      other.reason == reason &&
      other.explanation == explanation &&
      deepEquality.equals(other.candidates, candidates) &&
      deepEquality.equals(other.evidence, evidence) &&
      other.occurrences == occurrences;

  @override
  int get hashCode => Object.hash(
    subject,
    subjectId,
    label,
    reason,
    explanation,
    deepEquality.hash(candidates),
    deepEquality.hash(evidence),
    occurrences,
  );

  @override
  String toString() =>
      'MatchReviewItem(${subject.name} $subjectId, ${reason.name})';
}

/// Where [CampusMatcher] places one device.
@immutable
final class DeviceAssignment {
  /// Creates an assignment.
  DeviceAssignment({
    required this.deviceId,
    this.buildingId,
    this.roomId,
    this.roomNumber,
    required this.confidence,
    required this.method,
    this.patternId,
    required this.explanation,
    List<MatchEvidence> evidence = const [],
    this.best,
    this.conflict = false,
  }) : evidence = List.unmodifiable(evidence);

  /// The device.
  final String deviceId;

  /// The assigned building, or `null`.
  final String? buildingId;

  /// The assigned room, or `null`.
  final String? roomId;

  /// The room number, when known, even without a room on record.
  final String? roomNumber;

  /// How sure the assignment is. For [MatchMethod.manual] it is high.
  final MatchConfidence confidence;

  /// How it was made.
  final MatchMethod method;

  /// The pattern behind it, for [MatchMethod.pattern].
  final String? patternId;

  /// Plain facts behind it.
  final String explanation;

  /// Every match made for the device's identities, strongest first.
  final List<MatchEvidence> evidence;

  /// The match the assignment rests on: the strongest match, or, when that
  /// names a building only, the strongest assigned match that names a room
  /// in the same building. `null` for a manual assignment or a device with
  /// nothing to match.
  final MatchResult? best;

  /// Whether identities disagree; see [CampusMatcher.assignDevice].
  final bool conflict;

  /// Whether the room was set by hand and left alone.
  bool get isManual => method == MatchMethod.manual;

  /// Whether a building (and possibly a room) was assigned.
  bool get isAssigned => buildingId != null;

  /// [device] with this assignment applied. A manual assignment returns
  /// [device] unchanged; otherwise `roomId` and `buildingId` are replaced,
  /// and cleared when nothing was assigned.
  Device applyTo(Device device) {
    if (isManual) return device;
    if (device.roomId == roomId && device.buildingId == buildingId) {
      return device;
    }
    return device.copyWith(
      roomId: roomId,
      clearRoomId: roomId == null,
      buildingId: buildingId,
      clearBuildingId: buildingId == null,
    );
  }

  @override
  String toString() =>
      'DeviceAssignment($deviceId -> ${buildingId ?? '-'} '
      '${roomId ?? '-'}, ${confidence.name}, ${method.name}'
      '${conflict ? ', conflict' : ''})';
}

/// The outcome of [CampusMatcher.matchDevices].
@immutable
final class DeviceMatchReport {
  /// Creates a report.
  DeviceMatchReport({
    required List<Device> devices,
    required List<DeviceAssignment> assignments,
    required List<MatchReviewItem> reviewItems,
    required List<RoomProposal> proposals,
  }) : devices = List.unmodifiable(devices),
       assignments = List.unmodifiable(assignments),
       reviewItems = List.unmodifiable(reviewItems),
       proposals = List.unmodifiable(proposals);

  /// The devices with assignments applied, in the order given.
  final List<Device> devices;

  /// One assignment per device, in the same order.
  final List<DeviceAssignment> assignments;

  /// Devices to review: unmatched, low confidence or conflicting. Retired
  /// and manually assigned devices are never listed.
  final List<MatchReviewItem> reviewItems;

  /// Rooms the devices point to that are not on record.
  final List<RoomProposal> proposals;
}

/// The outcome of [CampusMatcher.matchSchedule].
@immutable
final class ScheduleMatchReport {
  /// Creates a report.
  ScheduleMatchReport({
    required List<ScheduleEntry> entries,
    required Map<String, MatchResult> results,
    required List<MatchReviewItem> reviewItems,
    required List<RoomProposal> proposals,
  }) : entries = List.unmodifiable(entries),
       results = Map.unmodifiable(results),
       reviewItems = List.unmodifiable(reviewItems),
       proposals = List.unmodifiable(proposals);

  /// The entries with `roomId` set where a room matched, in the order
  /// given.
  final List<ScheduleEntry> entries;

  /// The match for each distinct location text.
  final Map<String, MatchResult> results;

  /// Locations to review, one per distinct text.
  final List<MatchReviewItem> reviewItems;

  /// Rooms the schedule names that are not on record.
  final List<RoomProposal> proposals;
}

/// Assigns devices and schedule entries to rooms and buildings with a
/// [RoomMatcher], and collects review items and room proposals.
final class CampusMatcher {
  /// Creates a campus matcher. Matches with at least [assignAt] confidence
  /// are assigned; weaker ones go to the review queue.
  CampusMatcher(this.matcher, {this.assignAt = MatchConfidence.medium});

  /// Creates a campus matcher from a whole configuration.
  factory CampusMatcher.fromConfig(AppConfig config) =>
      CampusMatcher(RoomMatcher.fromConfig(config));

  /// The matcher.
  final RoomMatcher matcher;

  /// The least confidence that is assigned without review.
  final MatchConfidence assignAt;

  /// Assigns every device; see [assignDevice].
  DeviceMatchReport matchDevices(Iterable<Device> devices) {
    final updated = <Device>[];
    final assignments = <DeviceAssignment>[];
    final reviews = <MatchReviewItem>[];
    final proposalSources = <MatchResult>[];
    for (final device in devices) {
      final assignment = assignDevice(device);
      assignments.add(assignment);
      updated.add(assignment.applyTo(device));
      if (device.retired || assignment.isManual) continue;
      final review = _deviceReview(device, assignment);
      if (review != null) reviews.add(review);
      final best = assignment.best;
      if (!assignment.conflict &&
          best != null &&
          best.confidence.isAtLeast(assignAt)) {
        proposalSources.add(best);
      }
    }
    return DeviceMatchReport(
      devices: updated,
      assignments: assignments,
      reviewItems: reviews,
      proposals: RoomProposals.collect(
        proposalSources,
        existing: matcher.rooms,
        minConfidence: assignAt,
      ),
    );
  }

  /// Works out where [device] is.
  ///
  /// A device with `manualRoomAssignment` keeps its room and building. For
  /// any other device, each identity is matched in turn: its `roomHint`
  /// (as a room name, then as a schedule location if that matches
  /// nothing), its `hostname`, and, when it has neither, its address alone.
  /// The identity's address feeds the subnet step of each text match.
  ///
  /// The strongest match ([MatchResult.strength]) wins if it has at least
  /// [assignAt] confidence. When it names a building only, the room comes
  /// from the strongest other match of at least [assignAt] confidence that
  /// names a room in that building. When two matches of at least [assignAt]
  /// confidence disagree (different buildings, or different rooms in one
  /// building), the assignment is marked as a conflict: a strictly more
  /// confident match is still assigned; a tie between rooms of one building
  /// assigns the building only; a tie between buildings assigns nothing.
  DeviceAssignment assignDevice(Device device) {
    if (device.manualRoomAssignment) {
      return DeviceAssignment(
        deviceId: device.id,
        buildingId: device.buildingId,
        roomId: device.roomId,
        roomNumber: device.roomId == null
            ? null
            : matcher.roomById(device.roomId!)?.number,
        confidence: MatchConfidence.high,
        method: MatchMethod.manual,
        explanation: 'The room was assigned by hand; matching leaves it.',
      );
    }
    final evidence = _evidence(device);
    if (evidence.isEmpty) {
      return DeviceAssignment(
        deviceId: device.id,
        confidence: MatchConfidence.none,
        method: MatchMethod.none,
        explanation:
            'No identity of this device has a room name, hostname or '
            'address.',
      );
    }
    final best = evidence.first.result;
    final strong = [
      for (final e in evidence)
        if (e.result.confidence.isAtLeast(assignAt)) e,
    ];
    final rivals = [
      for (final e in strong)
        if (_disagree(e.result, best)) e,
    ];

    if (rivals.isEmpty) {
      final assign = best.confidence.isAtLeast(assignAt);
      // A building-only best match ("Lecture Hall Complex") takes the room
      // from the strongest assigned match that names a room in the same
      // building ("LHC-124-PROJ1").
      final roomSource = best.roomNumber != null
          ? best
          : strong
                .map((e) => e.result)
                .where(
                  (r) =>
                      r.buildingId != null &&
                      r.buildingId == best.buildingId &&
                      r.roomNumber != null,
                )
                .firstOrNull;
      final explanation = identical(roomSource, best) || roomSource == null
          ? best.explanation
          : '${best.explanation} The room comes from '
                '"${roomSource.text}": ${roomSource.explanation}';
      return DeviceAssignment(
        deviceId: device.id,
        buildingId: assign ? best.buildingId : null,
        roomId: assign ? roomSource?.roomId : null,
        roomNumber: roomSource?.roomNumber ?? best.roomNumber,
        confidence: best.confidence,
        method: best.method,
        patternId: best.patternId,
        explanation: explanation,
        evidence: evidence,
        best: roomSource ?? best,
      );
    }

    final tied = [
      for (final e in rivals)
        if (e.result.confidence == best.confidence) e,
    ];
    final facts = [
      'Identities of this device point to different places.',
      for (final e in strong) _evidenceFact(e),
    ];
    String? buildingId;
    String? roomId;
    String? roomNumber;
    if (tied.isEmpty) {
      buildingId = best.buildingId;
      roomId = best.roomId;
      roomNumber = best.roomNumber;
      facts.add('The more confident match is used.');
    } else if (tied.every((e) => e.result.buildingId == best.buildingId)) {
      buildingId = best.buildingId;
      facts.add('They agree on the building only.');
    } else {
      facts.add('No assignment is made.');
    }
    return DeviceAssignment(
      deviceId: device.id,
      buildingId: buildingId,
      roomId: roomId,
      roomNumber: roomNumber,
      confidence: best.confidence,
      method: best.method,
      patternId: best.patternId,
      explanation: facts.join(' '),
      evidence: evidence,
      best: best,
      conflict: true,
    );
  }

  /// Assigns each schedule entry the room its location text matches, when
  /// the match has at least [assignAt] confidence; other entries get no
  /// room. Each distinct location text is matched once and reviewed once.
  ScheduleMatchReport matchSchedule(Iterable<ScheduleEntry> entries) {
    final list = entries.toList();
    final results = <String, MatchResult>{};
    final counts = <String, int>{};
    for (final entry in list) {
      final text = entry.locationText;
      results.putIfAbsent(
        text,
        () => matcher.match(text, MatchTarget.location),
      );
      counts[text] = (counts[text] ?? 0) + 1;
    }
    final updated = [
      for (final entry in list)
        _applyToEntry(entry, results[entry.locationText]!),
    ];
    final reviews = <MatchReviewItem>[];
    for (final MapEntry(key: text, value: result) in results.entries) {
      final reason = _scheduleReason(result);
      if (reason == null) continue;
      reviews.add(
        MatchReviewItem(
          subject: ReviewSubject.scheduleLocation,
          subjectId: text,
          label: text.trim().isEmpty ? '(no location)' : text,
          reason: reason,
          explanation: result.explanation,
          candidates: _candidatesOf(result),
          evidence: [MatchEvidence(field: MatchField.location, result: result)],
          occurrences: counts[text]!,
        ),
      );
    }
    return ScheduleMatchReport(
      entries: updated,
      results: results,
      reviewItems: reviews,
      proposals: RoomProposals.collect(
        [for (final entry in list) results[entry.locationText]!],
        existing: matcher.rooms,
        minConfidence: assignAt,
      ),
    );
  }

  ScheduleEntry _applyToEntry(ScheduleEntry entry, MatchResult result) {
    final roomId = result.confidence.isAtLeast(assignAt) ? result.roomId : null;
    if (roomId == entry.roomId) return entry;
    return entry.copyWith(roomId: roomId, clearRoomId: roomId == null);
  }

  ReviewReason? _scheduleReason(MatchResult result) {
    if (!result.isMatched) return ReviewReason.unmatched;
    if (!result.confidence.isAtLeast(assignAt)) {
      return ReviewReason.lowConfidence;
    }
    if (result.roomId == null && result.roomNumber == null) {
      return ReviewReason.buildingOnly;
    }
    // A building and number with no room on record becomes a proposal.
    return null;
  }

  MatchReviewItem? _deviceReview(Device device, DeviceAssignment assignment) {
    final ReviewReason reason;
    if (assignment.conflict) {
      reason = ReviewReason.conflict;
    } else if (assignment.confidence == MatchConfidence.none) {
      reason = ReviewReason.unmatched;
    } else if (!assignment.confidence.isAtLeast(assignAt)) {
      reason = ReviewReason.lowConfidence;
    } else {
      return null;
    }
    final candidates = <MatchCandidate>[];
    final seen = <String>{};
    void addCandidate(MatchCandidate c) {
      if (seen.add('${c.buildingId}/${c.roomId}')) candidates.add(c);
    }

    if (reason == ReviewReason.conflict) {
      for (final e in assignment.evidence) {
        final r = e.result;
        if (r.buildingId == null) continue;
        addCandidate(
          MatchCandidate(
            buildingId: r.buildingId!,
            roomId: r.roomId,
            score: r.confidence.index / MatchConfidence.high.index,
            reason: _evidenceFact(e),
          ),
        );
      }
    } else if (assignment.best case final best?) {
      _candidatesOf(best).forEach(addCandidate);
    }
    return MatchReviewItem(
      subject: ReviewSubject.device,
      subjectId: device.id,
      label: device.displayName,
      reason: reason,
      explanation: assignment.explanation,
      candidates: candidates,
      evidence: assignment.evidence,
    );
  }

  /// [result]'s own building first (when it has one), then its candidates.
  static List<MatchCandidate> _candidatesOf(MatchResult result) {
    final own = result.buildingId;
    return [
      if (own != null)
        MatchCandidate(
          buildingId: own,
          roomId: result.roomId,
          score: 1,
          reason: 'Best match.',
        ),
      for (final c in result.candidates)
        if (c.buildingId != own || c.roomId != result.roomId) c,
    ];
  }

  List<MatchEvidence> _evidence(Device device) {
    final evidence = <MatchEvidence>[];
    for (final identity in device.identities) {
      evidence.addAll(_identityEvidence(identity));
    }
    // Stable: equal strength keeps identity order, room hint before
    // hostname.
    final indexed = evidence.indexed.toList()
      ..sort((a, b) {
        final byStrength = b.$2.result.strength - a.$2.result.strength;
        return byStrength != 0 ? byStrength : a.$1 - b.$1;
      });
    return [for (final (_, e) in indexed) e];
  }

  Iterable<MatchEvidence> _identityEvidence(DeviceIdentity identity) sync* {
    final ip = identity.ipKey;
    final hint = identity.roomHint?.trim();
    final host = identity.hostname?.trim();
    if (hint != null && hint.isNotEmpty) {
      var result = matcher.match(hint, MatchTarget.roomName, ip: ip);
      if (result.buildingId == null || result.method == MatchMethod.subnet) {
        final asLocation = matcher.match(hint, MatchTarget.location, ip: ip);
        if (asLocation.strength > result.strength) result = asLocation;
      }
      yield MatchEvidence(
        identityKey: identity.key,
        field: MatchField.roomHint,
        result: result,
      );
    }
    if (host != null && host.isNotEmpty) {
      yield MatchEvidence(
        identityKey: identity.key,
        field: MatchField.hostname,
        result: matcher.match(host, MatchTarget.hostname, ip: ip),
      );
    }
    if ((hint == null || hint.isEmpty) &&
        (host == null || host.isEmpty) &&
        ip != null) {
      yield MatchEvidence(
        identityKey: identity.key,
        field: MatchField.address,
        result: matcher.matchAddress(ip),
      );
    }
  }

  /// Whether [a] and [b] point to different buildings, or to different
  /// rooms of one building. A building-only match agrees with any room in
  /// its building.
  static bool _disagree(MatchResult a, MatchResult b) {
    final buildingA = a.buildingId;
    final buildingB = b.buildingId;
    if (buildingA == null || buildingB == null) return false;
    if (buildingA != buildingB) return true;
    if (a.roomId != null && b.roomId != null) return a.roomId != b.roomId;
    final numberA = a.roomNumber;
    final numberB = b.roomNumber;
    if (numberA == null || numberB == null) return false;
    return !RoomNumbers.same(numberA, numberB);
  }

  String _evidenceFact(MatchEvidence e) {
    final r = e.result;
    final field = switch (e.field) {
      MatchField.roomHint => 'room name',
      MatchField.hostname => 'hostname',
      MatchField.address => 'address',
      MatchField.location => 'location',
    };
    final building = r.buildingId == null
        ? null
        : matcher.resolver.byId(r.buildingId!)?.name ?? r.buildingId;
    final place = building == null
        ? 'no building'
        : r.roomNumber == null
        ? building
        : '$building room ${r.roomNumber}';
    return '${e.identityKey ?? ''} $field "${r.text}" gives $place '
            '(${r.confidence.name} confidence).'
        .trim();
  }
}

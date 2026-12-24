import '../http/read_only_http_client.dart';

/// One column the Astra adapter asks `calendarList` for.
///
/// Astra's `fields` parameter takes `Alias:Path` to rename a joined field,
/// or a bare `Path`. The adapter reads every column by [alias].
final class AstraField {
  /// A column read from [path] and called [alias] in the response.
  const AstraField(this.alias, this.path);

  /// A column whose name is its own path, such as `StartDate`.
  const AstraField.plain(String path) : this(path, path);

  /// The column name the parser reads.
  final String alias;

  /// The Astra field path, such as
  /// `SectionMeetInstanceByActivityId.SectionMeeting.Enrollment`.
  final String path;

  /// The text sent in the `fields` parameter.
  String get spec => alias == path ? path : '$alias:$path';

  @override
  String toString() => spec;
}

/// Every Astra Schedule 8 path, field name and filter the adapter uses, in
/// one place.
///
/// **Confidence is low.** These come from Ad Astra's public Astra Schedule
/// 8.0 help pages (2011 to 2018) and one 2026 community client; none has
/// been checked against a live system by this project. See
/// `docs/dev/vendor-apis/astra-schedule-8.md`, "Confidence and unknowns".
/// After a live test, adjust the values here; the adapter and the mock read
/// nothing else.
///
/// Privacy: [calendarFields] is an allow-list. It must never name a person
/// field (instructor, customer, contact, owner, title or free text);
/// [personFieldPattern] guards it, and the adapter refuses to start if a
/// field matches.
abstract final class AstraApi {
  /// Sign-in path used when the source sets none. Observed working on a
  /// hosted instance in 2026 by a community client. **Unverified here.**
  static const String defaultSignInPath = '~api/logon';

  /// The older sign-in path from the vendor's C#, Java and PHP examples.
  static const String legacySignInPath = 'Logon.ashx';

  /// The sign-in paths a source may choose from.
  static const List<String> signInPaths = [defaultSignInPath, legacySignInPath];

  /// Room activities for a date range. Read with `GET` only.
  static const String calendarListPath = '~api/calendar/calendarList';

  /// Sort order sent with every calendar query.
  static const String sortOrder = '+StartDate,+StartMinute';

  /// Activity type codes requested by default: `1` section (class) and `2`
  /// event. `130` (ad hoc reservation) may matter on some sites; unverified.
  static const List<int> defaultActivityTypeCodes = [1, 2];

  /// Rows per request. The vendor docs page with `start`; a community
  /// client found `start > 0` returned nothing, so one large page is the
  /// norm and anything past it is reported as truncated.
  static const int defaultPageSize = 5000;

  /// The most pages fetched for one day before the result is marked
  /// truncated.
  static const int maxPages = 10;

  /// How long one request may take. A day of rows can take seconds.
  static const Duration requestTimeout = Duration(seconds: 90);

  /// Waits before retrying a `429` or `5xx` answer, as a community client
  /// did.
  static const List<Duration> retryDelays = [
    Duration(seconds: 2),
    Duration(seconds: 6),
  ];

  /// How long a rejected password is not tried again: the account may be a
  /// directory account with a lockout policy.
  static const Duration rejectedPasswordPause = Duration(minutes: 30);

  // Column aliases the parser reads. Keep them in step with calendarFields.

  /// Row ID, for de-duplication across pages.
  static const String activityId = 'ActivityId';

  /// Start date, `YYYY-MM-DDT00:00:00`, campus local.
  static const String startDate = 'StartDate';

  /// End date, `YYYY-MM-DDT00:00:00`, campus local.
  static const String endDate = 'EndDate';

  /// Minutes after local midnight at the start, such as `480`.
  static const String startMinute = 'StartMinute';

  /// Minutes after local midnight at the end.
  static const String endMinute = 'EndMinute';

  /// `1` section, `2` event, and others.
  static const String activityTypeCode = 'ActivityTypeCode';

  /// Building code, such as `SCI`.
  static const String buildingCode = 'BuildingCode';

  /// Room number, such as `124`.
  static const String roomNumber = 'RoomNumber';

  /// Event state, such as `Scheduled`.
  static const String currentState = 'CurrentState';

  /// Section meeting type, such as `LEC` or `LAB`.
  static const String meetingType = 'MeetingType';

  /// Event type name, for events.
  static const String eventType = 'EventType';

  /// Whether a class meeting is cancelled.
  static const String cancelled = 'Cancelled';

  /// Class enrollment.
  static const String enrollment = 'Enrollment';

  /// Class cap, the fallback headcount.
  static const String maxEnrollment = 'MaxEnrollment';

  /// Expected event attendance.
  static const String eventAttendance = 'EventAttendance';

  /// The columns requested from `calendarList`, in order: time, room,
  /// activity type, event type and headcount. Nothing else.
  static const List<AstraField> calendarFields = [
    AstraField.plain(activityId),
    AstraField.plain(startDate),
    AstraField.plain(endDate),
    AstraField.plain(startMinute),
    AstraField.plain(endMinute),
    AstraField.plain(activityTypeCode),
    AstraField.plain(buildingCode),
    AstraField.plain(roomNumber),
    AstraField.plain(currentState),
    AstraField.plain(meetingType),
    AstraField(eventType, 'EventMeetingByActivityId.Event.EventType.Name'),
    AstraField(cancelled, 'SectionMeetInstanceByActivityId.IsCancellation'),
    AstraField(
      enrollment,
      'SectionMeetInstanceByActivityId.SectionMeeting.Enrollment',
    ),
    AstraField(
      maxEnrollment,
      'SectionMeetInstanceByActivityId.SectionMeeting.MaxEnrollment',
    ),
    AstraField(eventAttendance, 'EventMeetingByActivityId.MaxAttendance'),
  ];

  /// The one-row query that confirms a session.
  static const List<AstraField> probeFields = [AstraField.plain(activityId)];

  /// Matches field names and paths that can hold personal data or free
  /// text. None may ever be requested; any column the server sends that is
  /// not requested is dropped unread anyway.
  static final RegExp personFieldPattern = RegExp(
    r'instructor|person|customer|contact|owner|createdby|modifiedby|'
    r'activityname|description|notes|userfield|firstname|lastname|'
    r'email|phone|attendee|organi[sz]er|name$',
    caseSensitive: false,
  );

  /// Throws [StateError] when a field in [fields] could hold personal data.
  ///
  /// Event type names end in `.Name`, so the bare `name$` rule allows the
  /// one known type-name path.
  static void checkNoPersonFields(Iterable<AstraField> fields) {
    for (final field in fields) {
      final path = field.path;
      final isTypeName = path.endsWith('.EventType.Name');
      for (final part in [field.alias, path]) {
        if (personFieldPattern.hasMatch(part) && !isTypeName) {
          throw StateError(
            'Astra field "${field.spec}" may hold personal data and must '
            'not be requested.',
          );
        }
      }
    }
  }

  /// Paths the adapter must never request, whatever the method.
  ///
  /// The vendor FAQ says the API does not limit calls by permission, and
  /// the Entity API accepts inserts, updates and deletes. The adapter never
  /// needs it, so all of it is denied, as are record types that hold
  /// people.
  ///
  /// The patterns match a prefix, not a whole segment, so variants such as
  /// `~api//entity`, `~api/entity;x`, `~api/entity.json` or
  /// `~api/entity%2Froom` are denied too.
  static final List<DeniedPath> deniedPaths = List.unmodifiable([
    DeniedPath(
      r'/(~|%7e)api/+entit',
      'the Astra Entity API can change schedule data',
    ),
    DeniedPath(
      r'/(~|%7e)api/.*(instructor|person|customer|contact)',
      'the record type holds personal data',
    ),
    DeniedPath(
      r'/(~|%7e)api/+query/+(user|account)',
      'the record type holds personal data',
    ),
  ]);

  /// Words in a redirect target or HTML body that mean the session ended
  /// or the site sent the request to single sign-on.
  static final RegExp signInPagePattern = RegExp(
    r'logon\.aspx|login|logon|signin|sign-in|shibboleth|/cas/|saml|'
    r'/idp/|adfs|/sso',
    caseSensitive: false,
  );

  /// Activity type code of an event. [dayFilter] applies `states` to
  /// events only.
  static const int eventActivityTypeCode = 2;

  /// The `filter` for bookings that start on the local day beginning at
  /// [dayStart] and ending before [nextDay], both local midnights.
  ///
  /// A half-open range on `StartDate`: "spans the day" filters pull in
  /// semester-long series rows that have no room. A booking that starts
  /// the day before and runs past midnight is therefore only in the day
  /// before's read: callers that need it read that day as well (the app's
  /// schedule service does, once a day) rather than widening this range.
  ///
  /// [states] limits **events** to those `CurrentState` values. Class
  /// sections are kept whatever their state (the vendor examples use the
  /// clause for events, and a section's state may be empty), so the clause
  /// is `((ActivityTypeCode!=2)||(CurrentState in (...)))`.
  static String dayFilter(
    DateTime dayStart,
    DateTime nextDay, {
    List<int> activityTypeCodes = defaultActivityTypeCodes,
    List<String> states = const [],
  }) {
    final parts = [
      '(StartDate>="${formatDate(dayStart)}")',
      '(StartDate<"${formatDate(nextDay)}")',
      if (activityTypeCodes.isNotEmpty)
        '(ActivityTypeCode in (${activityTypeCodes.join(',')}))',
      if (states.isNotEmpty)
        '((ActivityTypeCode!=$eventActivityTypeCode)||'
            '(CurrentState in (${states.map(_quote).join(',')})))',
    ];
    return parts.join('&&');
  }

  static String _quote(String value) =>
      '"${value.replaceAll(r'\', r'\\').replaceAll('"', r'\"')}"';

  /// `YYYY-MM-DDT00:00:00` for the calendar date of [day].
  static String formatDate(DateTime day) =>
      '${day.year.toString().padLeft(4, '0')}-'
      '${day.month.toString().padLeft(2, '0')}-'
      '${day.day.toString().padLeft(2, '0')}T00:00:00';

  /// Query parameters for a `calendarList` request.
  static Map<String, String> calendarQuery({
    required List<AstraField> fields,
    String? filter,
    required int start,
    required int limit,
  }) => {
    'action': 'get',
    'fields': fields.map((f) => f.spec).join(','),
    'filter': ?filter,
    'sortOrder': sortOrder,
    'start': '$start',
    'limit': '$limit',
  };
}

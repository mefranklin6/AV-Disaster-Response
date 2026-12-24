# Astra Schedule 8 (Ad Astra)

Back to the [vendor API reference](../vendor-apis.md).

**Confidence: Low to Medium.**

- The query API (`~api/calendar/calendarList`, `~api/query/<type>`), the filter syntax and the entity fields come from Ad Astra's public Astra Schedule 8.0 help pages. Those pages are old: their examples date from 2011 and 2018.
- Sign-in is the weakest part. The vendor help shows `POST Logon.ashx`. A 2026 open-source client reports `POST ~api/logon` working against a hosted instance.
- Ad Astra's current help center (help.adastra.live) needs a customer sign-in, so we could not read it.

**Live testing:** none. This source is built from vendor docs and tested against mock servers only.

## Base URL

- An instance lives under a virtual directory. API paths are relative to that directory.
  - Hosted: `https://<host>.aaiscloud.com/<InstanceName>/`
  - Self-hosted: `https://schedule.tallowmere.example/<vdir>/`
- API calls are `{base}~api/...`, such as `https://schedule.tallowmere.example/Astra/~api/calendar/calendarList`.
- The user enters the full instance URL, including the instance name. Keep the trailing `/`.

## Authentication

### Option A: `~api/logon` (recent community client)

```http
POST /Astra/~api/logon HTTP/1.1
Host: schedule.tallowmere.example
Content-Type: application/json
Accept: application/json, */*

{"username": "svc-adr", "password": "<secret>"}
```

- **Observed working** on 2026-12-09 against a hosted Astra Schedule instance by an open-source Dart client ([source][relensky]).
- The response sets session cookies and may redirect. Follow redirects **only** while they stay on the Astra host, and never on to an SSO host.
- Then confirm the session with a one-row query:

  ```http
  GET /Astra/~api/calendar/calendarList?action=get&fields=ActivityId&start=0&limit=1
  ```

  `200` with a JSON body containing `data` means signed in.
- The same client found that ASP.NET may treat an unknown User-Agent as a client without cookies. If sign-in "succeeds" but queries redirect to `Logon.aspx`, check this first. Don't impersonate a browser by default. Make the User-Agent a setting only if a live system needs it, and say why in the setup guide.

### Option B: `Logon.ashx` (vendor help, older)

```http
POST /Astra/Logon.ashx HTTP/1.1
Content-Type: application/json
Accept: application/json

{"username": "svc-adr", "password": "<secret>"}
```

- This is what the vendor's C#, Java and PHP examples do. Their bodies use single-quoted pseudo-JSON (`{'username': ..., 'password': ...}`); send real JSON.
- The response sets cookies. The Java example keeps two of them: an ASP.NET session cookie and an auth cookie.

### Adapter rule

- Configure the sign-in path (default `~api/logon`, fallback `Logon.ashx`). Try the configured path, then check with the one-row query.
- Treat these as "session ended": a `3xx` to `Logon.aspx`, any SSO redirect (Shibboleth, CAS, SAML), or an HTML body containing a SAML form. Sign in once more and retry once. If that fails, report `authenticated: false` and keep the schedule data that is already cached.
- After a rejected password, don't retry the same password for at least 30 minutes. The account may be a directory account with a lockout policy.
- Both sign-in paths are `POST`. Put the configured one on the Astra allow-list in `ReadOnlyHttpClient`.
- Logout: undocumented. Don't call one; drop the cookies.

### SSO-only sites and guest access

- Sites where people sign in with SSO need a **local** (non-SSO) Astra account for the API. Ask the Astra administrator.
- Some sites publish calendars to guests without sign-in. That depends on configuration and is not a supported mode for v1.

### Permissions and the risk of writes

The vendor FAQ says the API **does not limit calls by user permissions**: "After authentication, a user can access all features available through the API." The Entity API also accepts writes (`POST ~api/entity`, with inserts, updates and deletes).

- Every Astra call ADR makes is a `GET`, except the sign-in `POST`.
- `ReadOnlyHttpClient` must also deny `POST` to `~api/entity`, even if someone misconfigures the allow-list.
- Ask for a dedicated account with the narrowest role Astra offers. Its role doesn't restrict the API today, but it limits damage if the account is used in the web UI.
- The vendor examples send queries as `POST` with a form body. **We use `GET` only.** Community clients show `GET` works for `calendarList` and `query`.

## Endpoints we call

### `GET ~api/calendar/calendarList`: today's room activities

| Parameter | Value | Notes |
| --- | --- | --- |
| `action` | `get` | Always `get`. |
| `fields` | Comma-separated field paths, in result order | See the allow-list below. `Alias:Path` renames a joined field, such as `EventType:EventMeetingByActivityId.Event.EventType.Name`. |
| `filter` | Filter expression, URL-encoded **as a whole** | See below. |
| `sortOrder` | `+StartDate,+StartMinute` | `+` ascending, `-` descending. |
| `start`, `limit` | `0`, `5000` | Paging. See the warning below. |
| `view` | Omit (JSON is the default) | Other views: Excel, XML, RSS, vCal, Text, HTML. |
| `_dc` | Omit | A cache-buster added by the web UI. |

**Filter for one day.** Use a half-open range on `StartDate`. "Spans the day" filters pull in semester-long series rows that have no room.

```text
(StartDate>="2027-01-11T00:00:00")&&(StartDate<"2027-01-12T00:00:00")&&(ActivityTypeCode in (1,2))
```

Optionally add `&&(CurrentState in ("Scheduled"))` for events. The vendor's own examples use that clause.

**Filter syntax.** `==`, `!=`, `<`, `<=`, `>`, `>=`, `&&`, `||`, `!`, `?=` (LIKE, with `%`), `in (...)` and parentheses. Strings take double quotes. Field paths use dots through associations, such as `Location.Room.Building.Name`.

**Paging warning.** The vendor docs say to page with `start=limit, 2×limit, ...`. A 2026 client found that `start` greater than 0 returned nothing on its instance.

- Fetch one day per request with `limit=5000`. A busy weekday was about 1,000 rows in that client's report.
- If `data.length == limit`, or `totalRecords > data.length`, mark the result **truncated** and show a warning. Never drop rows silently.

**Fields we request (privacy allow-list).** Request only these:

| Field (path) | Meaning |
| --- | --- |
| `ActivityId` | Row ID, for de-duplication. |
| `StartDate`, `EndDate` | Date, `YYYY-MM-DDT00:00:00`. Campus local time, no offset. |
| `StartMinute`, `EndMinute` | Minutes after local midnight, such as `480` for 08:00. |
| `ActivityTypeCode` | `1` section (class), `2` event. See the table below. |
| `BuildingCode`, `RoomNumber` | Location. Feed them to room matching as `"<BuildingCode> <RoomNumber>"`. |
| `CampusName` | Optional, for multi-campus sites. |
| `CurrentState` | Event state, such as `Scheduled`. |
| `MeetingType` | `LEC`, `LAB` and so on, for sections. Used as the event type for classes. |
| `EventType:EventMeetingByActivityId.Event.EventType.Name` | Event type name for events. |
| `Cancelled:SectionMeetInstanceByActivityId.IsCancellation` | Cancelled class meeting. Skip those rows. |
| `Enrollment:SectionMeetInstanceByActivityId.SectionMeeting.Enrollment` | Class headcount. |
| `MaxEnrollment:SectionMeetInstanceByActivityId.SectionMeeting.MaxEnrollment` | Class cap, the fallback headcount. |
| `EventAttendance:EventMeetingByActivityId.MaxAttendance` | Expected event attendance. `Event.EstimatedAttendance` is another candidate. |

A community client reads `MaxAttendance`, `ActualAttendance` and `Capacity` directly as `calendarList` fields from the web UI's week-grid call. The joined paths above are the documented route.

**Activity type codes** (vendor table): `1` Section, `2` Event, `9` Usage Policy, `130` AdHoc Reservation, `250` ResourceReservation, `251` SetupTeardownWindow, `252` PrePostMeeting, `253` RoomBlockingEventResource, `254` ResourceNotAllowedInRoom, `255` PartitionConflict, `356` Holiday, `357` Announcement, `358` Hybrid. ADR uses `1` and `2`. `130` (ad hoc reservation) may also be worth including: verify on a live system.

**Response.** Rows come back as arrays in the order of `fields`.

```json
{
  "totalRecords": 2,
  "data": [
    ["a3d1c2e4-0000-4000-8000-000000000001", "2027-01-11T00:00:00", "2027-01-11T00:00:00", 480, 530, 1, "SCI", "101", "Main", null, "LEC", null, false, 42, 45, null],
    ["a3d1c2e4-0000-4000-8000-000000000002", "2027-01-11T00:00:00", "2027-01-11T00:00:00", 720, 840, 2, "LIB", "210", "Main", "Scheduled", null, "Meeting", null, null, null, 30]
  ]
}
```

- `totalRecords` and `data` are documented for the Query API, and community clients see the same in `calendarList`.
- A community client also handles an optional `fields` key (a comma-separated string) and uses it to map columns when present. **Use `fields` when it is present, else the requested order.**
- Booleans may arrive as `true`/`false` or `1`/`0`. Accept both.
- Error bodies: JSON with `Message` or `ErrorCode` (**Observed**), or an HTML error page. Treat anything without a `data` array as a failed fetch.

### `GET ~api/query/room`: room list (optional)

A rooms list to seed matching aliases:

```http
GET ~api/query/room?fields=Id,RoomNumber,Name,Building.BuildingCode,Building.Name,MaxOccupancy,RoomType.Name&start=0&limit=5000
```

The vendor documents the Query API as read-only `GET`, with the same `fields`, `filter`, `sortOrder`, `start` and `limit` parameters and the same `{totalRecords, data}` response.

## Person names: never request them

The privacy rule is enforced by **not asking for these fields**. The parser also drops any column it did not request. Never request:

| Field or association | Why |
| --- | --- |
| `ActivityName` | An event's title often names people ("Retirement reception for ..."). For classes it is the course title, which ADR doesn't need. |
| `Description` | Free text. Community code shows section descriptions can carry instructor names. |
| `ParentActivityName` | The section code. Not personal, but not needed. |
| `SectionMeetInstanceByActivityId.SectionMeeting.PrimaryInstructorId`, `...SectionMeeting.PrimaryInstructor.*`, `...SectionMeeting.Instructors` | The instructor. |
| `EventMeetingByActivityId.Event.Customer.Name` | The customer, which can be a person or a group. |
| `...Event.PrimaryCustomerContact.Person.FirstName` and `.LastName`, `...CustomerContactId`, `...InstitutionContactId`, `...Event.EventContacts`, `...Event.CustomerContacts` | Contacts. |
| `...Owner.*`, `...WorkflowIntentOwner.*`, `CreatedBy`, `ModifiedBy`, `OwnerId` | Astra user accounts. |
| `NotesByRecordId`, `UserFieldValuesByRecordId` | Free text and custom fields. |
| Any `~api/entity/instructor/...` or `~api/entity/person/...` call | Person records. |

Private events (`IsPrivate`) keep their room and time, which is occupancy, not personal data. ADR never fetches their titles.

## Online and offline

Not applicable: Astra is a schedule source, not a device source.

- `health.reachable` and `authenticated` come from the last fetch.
- `dataAge` is the time since the last successful day fetch.
- When Astra is down, keep the last good schedule for today and label it with its age. The priority engine's "Unknown schedule" setting applies only to rooms with no cached data.

## Rate limits and polling

- None are documented. A community client saw `429` and `5xx` answers under load, and retried after 2 and then 6 seconds.
- **Assumed** policy:
  - One request at a time.
  - Fetch today, and optionally tomorrow, once at start.
  - Refresh every 30 minutes, and every 10 minutes during an incident (the app's defaults; both are settings).
  - Use a 90-second timeout. A day of rows can take seconds.

## Time zone

`StartDate` plus `StartMinute` is campus local wall-clock time with no offset. The adapter reads it as the PC's local time, which is right when the commander PC is set to the campus time zone. `docs/data-sources.md` tells users to do so. Check the daylight-saving changeover days in tests.

## Confidence and unknowns

| Item | Status | How to verify |
| --- | --- | --- |
| Sign-in path (`~api/logon` or `Logon.ashx`) and cookie names | Low | Try both on a test account. Record which sets a working session. |
| Session lifetime and the expiry signal | Low | Re-run the one-row query hourly and note when it redirects. |
| `start` paging | Low (sources disagree) | Request `limit=10&start=10` for a busy day and compare. |
| Response `fields` key | Low | Inspect one raw response. |
| Joined headcount paths, and `Alias:Path` support | Medium | Request them with `limit=5`. |
| `CurrentState` values | Unknown | Count the distinct values for a week. |
| Whether `130` ad hoc reservations matter | Unknown | Ask the Astra administrator how rooms are booked. |
| The newer Ad Astra platform APIs ("Astra Apps": Events API with a bearer key, OAuth client credentials) | Out of scope for v1 | Help center needs a customer sign-in. Revisit when a campus on that platform contributes. |

## Sources

- Vendor help, Astra Schedule 8.0:
  - [Ad Astra API (Query and Entity APIs, filter syntax)](https://s3-us-west-2.amazonaws.com/astra-help/ad_astra_api.htm)
  - [Calendar API](https://s3-us-west-2.amazonaws.com/astra-help/calendar_api.htm)
  - [Getting started with the Calendar API (paging, activity type codes, fields)](https://s3-us-west-2.amazonaws.com/astra-help/getting-started-with-the-calen.htm)
  - [Calendar API data elements and associations](https://s3-us-west-2.amazonaws.com/astra-help/calendarapidataelementsandassociations.htm)
  - [API FAQ (permissions are not enforced)](https://s3-us-west-2.amazonaws.com/astra-help/api_faq.htm)
  - Examples: [C#](https://s3-us-west-2.amazonaws.com/astra-help/c_api_call_example.htm), [Java](https://s3-us-west-2.amazonaws.com/astra-help/java_api_call_example.htm), [PHP](https://s3-us-west-2.amazonaws.com/astra-help/php_api_call_example.htm) (`Logon.ashx`).
- Vendor help center, current, sign-in required, not read: [APIs section](https://help.adastra.live/hc/en-us/sections/360006411632-APIs).
- Community clients, used for observed behaviour only:
  - [Dart client with live-instance notes, 2026-12-09][relensky]
  - [Python client using `CalendarWeekGrid` fields](https://github.com/dpnny/UIC-Study-Room-Finder/blob/main/backend/CalendarAPI.py)
  - [PHP client using `Logon.ashx` and the instructor lookup](https://github.com/genericAnomaly/rapidsign/blob/master/include/astra.php)
  - [Python client using an event-customer field](https://github.com/BrandonDelM/UCM-EON-Monitoring/blob/main/aaiscloud.py)

[relensky]: https://github.com/Relensky/extron_configurator/blob/main/lib/astra_api.dart

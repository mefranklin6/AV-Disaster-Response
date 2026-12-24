# Schedule files: ICS and CSV exports

Back to the [vendor API reference](../vendor-apis.md).

**Confidence: High** for ICS, which follows RFC 5545. **Low** for vendor CSV column names: no vendor publishes its export headers, so the presets below are starting guesses that the column-mapping step corrects.

**Live testing:** fully testable with the mock-server sample files. No vendor export has been checked yet.

## The privacy rule for every file import

The parser works from an **allow-list**. It reads only the mapped columns (room, start, end, date, optional headcount, optional event type) and **discards everything else before storing anything**. Unmapped columns are never stored, logged or shown after the preview. Column-name deny-lists (below) are a second line of defence: they warn the user, but the allow-list is the guarantee.

## ICS (iCalendar, RFC 5545)

### Read

| Property | Use |
| --- | --- |
| `LOCATION` | Room. Unescape `\,`, `\;`, `\\` and `\n`, then feed it to room matching. |
| `DTSTART` | Start. The forms are `DATE-TIME` with a `TZID` parameter, UTC (`...Z`), floating (no zone: treat as campus local), or `VALUE=DATE` (all day). The importer has no time zone database: it reads `TZID` and floating times as the PC's local time and ignores `VTIMEZONE`, so the commander PC must be set to the campus time zone. |
| `DTEND` or `DURATION` | End. Exactly one is present, or neither: a `DATE` start then means one day, a `DATE-TIME` start means zero length. |
| `RRULE`, `RDATE`, `EXDATE` | Recurrence. Expand **only for the dates the app needs** (today, plus tomorrow for planning). |
| `RECURRENCE-ID` | A changed instance of a recurring event. It replaces the matching instance. |
| `STATUS` | `CANCELLED` means skip. |
| `UID` | De-duplication and matching overrides only. Store a hash, not the raw value. UIDs often embed email-style host names. |
| `CATEGORIES` | Optional event type, only when the user maps it. |

Also handle line unfolding (a CRLF followed by a space or tab continues the line) and the UTF-8 text encoding.

### Drop (never stored)

| Property | Why |
| --- | --- |
| `SUMMARY` | Titles often name people ("Office hours: ..."). |
| `DESCRIPTION`, `COMMENT` | Free text. |
| `ORGANIZER` | A person: a `CN=` name plus a `mailto:` address. |
| `ATTENDEE` | People. |
| `CONTACT` | A person. |
| `URL`, `ATTACH` | Can identify people or carry links to them. |
| `X-*` | Vendor extensions, such as Outlook's `X-MS-OLK-*` or custom fields. Unknown content. |

### Sources of ICS files

- Outlook and Exchange room calendars include `ORGANIZER` and `ATTENDEE`. The drop list handles them.
- 25Live Publisher exports iCalendar "with repeating events and custom field data" (vendor help). Custom fields arrive as `X-` properties or inside `DESCRIPTION`, and are dropped.

## CSV exports

### Columns the importer maps

| ADR field | Required | Accepted forms |
| --- | --- | --- |
| Room | Yes | One "location" column, or a building column plus a room column joined as `"<building> <room>"`. |
| Date | If the start and end columns carry only a time | `YYYY-MM-DD`, `M/D/YYYY`, `D/M/YYYY`. The user chooses when ambiguous. |
| Start, End | Yes | Date-time in one column, or a time only (`8:00 AM`, `08:00`, `0800`). Also minutes after midnight: Astra's `StartMinute`/`EndMinute` are integers such as `480`. |
| Headcount | No | An integer. |
| Event type | No | Short text, such as "Class", "Exam" or "Meeting". |

### Presets

The header names below are **unverified guesses** from vendor field names and help pages. Auto-detect matches them case-insensitively, ignoring spaces, underscores and punctuation. The user confirms each mapping in the preview. Replace this table with real headers as anonymized exports arrive (plan, "What I need from the user", item 2).

| Preset | Room | Date | Start | End | Headcount | Event type | Basis |
| --- | --- | --- | --- | --- | --- | --- | --- |
| Astra Schedule calendar export | `BuildingCode` + `RoomNumber`, or `LocationName` / `RoomName` | `StartDate` | `StartMinute` or `StartDateTime` | `EndMinute` or `EndDateTime` | `Enrollment`, `MaxEnrollment`, `MaxAttendance` | `ActivityTypeCode` (1 class, 2 event), `MeetingType`, `EventType` | `calendarList` field names; [Astra adapter page](astra-schedule-8.md). **Low**: report exports may use friendlier labels. |
| 25Live report or export | `Location`, `Space`, `Space Name`, `Location Name` | `Date`, `Event Date`, `Reservation Date` | `Start`, `Start Time`, `Reservation Start`, `Event Start` | `End`, `End Time`, `Reservation End`, `Event End` | `Expected Head Count`, `Headcount`, `Expected Attendance`, `Registered Head Count` | `Event Type` | 25Live UI terms: "Expected Head Count" appears in 25Live help pages. **Low**: export headers vary by report. |
| 25Live Publisher CSV | `Location` | `Start Date` | `Start Time` | `End Time` (`End Date`) | (none) | `Event Type` or a custom field | Vendor help says CSV holds start and end dates, title, location, description and custom fields, with one row per occurrence. **Low.** |
| Generic | `Room`, `Location` | `Date` | `Start` | `End` | `Headcount`, `Attendance`, `Enrollment` | `Type` | Fallback. |

**Header synonyms to warn about.** If one of these columns exists, the preview says "This column may contain names and will not be imported":

`Instructor`, `Instructor Name`, `Primary Instructor`, `Faculty`, `Teacher`, `Organizer`, `Organiser`, `Requestor`, `Requester`, `Scheduler`, `Contact`, `Contact Name`, `Customer`, `Owner`, `Created By`, `Modified By`, `Email`, `Phone`, `Event Name`, `Activity Name`, `Title`, `Summary`, `Description`, `Notes`, `Comments`.

### Other format notes

- Accept UTF-8 with or without a BOM, and Windows-1252 as a fallback (Excel "CSV").
- Accept comma, semicolon and tab delimiters.
- 25Live Publisher CSV has no repeating events: each occurrence is its own row (vendor help). Other exports may list one row per meeting pattern ("MWF 9:00 to 9:50"). That form is **not supported** in v1. The importer flags it.

## Sources

- RFC 5545, Internet Calendaring and Scheduling (iCalendar): <https://www.rfc-editor.org/rfc/rfc5545>
- 25Live Publisher export help (formats, repeating events, custom fields): <https://25livepub.collegenet.com/help/export>
- 25Live CSV *import* template guide (sign-in wall when fetched; search snippets mention `EVENT_NAME` and `EXP_HEADCOUNT`): <https://knowledge25.knowledgeowl.com/help/csv-event-import-formatting-guidelines>
- Astra field names: see the [Astra Schedule 8 page](astra-schedule-8.md#sources).

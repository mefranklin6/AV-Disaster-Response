# Accessibility: AV Disaster Response

> **Status: draft Accessibility Conformance Report (ACR), not independently
> audited.** This document records how the app is designed and tested to
> meet WCAG 2.2 Level A and AA, Revised Section 508 and EN 301 549. Every
> screen is built. The conformance levels below come from code review and
> automated Flutter widget tests. **No part of the app has been tested with
> a screen reader yet**, and no third party has reviewed it. Before you
> publish an ACR or submit this app for a higher-education IT procurement
> review (ITPR), run the [manual test procedure](#manual-test-procedure) on
> the exact build you will deploy, record the results in
> [the test record](docs/accessibility/manual-test-record.md), and update
> the tables.

This document is adapted from the accessibility documentation of
[AV-System-Metrics](https://github.com/mefranklin6/AV-System-Metrics) (MIT
License, Copyright (c) 2026 mefranklin6), whose theme, focus ring, heading
and test scaffolding the app reuses.

- [Accessibility statement](#accessibility-statement)
- [Scope and evaluation basis](#scope-and-evaluation-basis)
- [Accessibility features](#accessibility-features)
- [Screen notes](#screen-notes)
- [Accessibility Conformance Report (draft)](#accessibility-conformance-report-draft)
- [Section 508 and EN 301 549 notes](#section-508-and-en-301-549-notes)
- [Known limitations](#known-limitations)
- [Manual test procedure](#manual-test-procedure)
- [Reporting accessibility problems](#reporting-accessibility-problems)
- [Rules for contributors](#rules-for-contributors)

## Accessibility statement

AV Disaster Response is built for the person who leads a campus AV team
through a mass outage, including commanders who use screen readers,
keyboard-only navigation, magnification, high-contrast settings or reduced
motion. Our goal is for the Windows app to conform to **WCAG 2.2 Level AA**,
and through it to the software provisions of **Revised Section 508** and
**EN 301 549**. Accessibility problems are treated as bugs with the same
priority as functional defects.

Every state in the app is written in words. Colour and icons only support
the text. Every map view has a text equivalent. Live updates can be paused
at any time, and screen readers hear changes as short batched summaries
instead of a stream of interruptions.

**Conformance status: not yet determined.** The app is designed to meet
WCAG 2.2 AA, but it has not been verified with assistive technology and has
not been audited. The ACR below marks three criteria as **Partially
Supports**: 1.3.1 and 4.1.3, because of how Flutter exposes headings,
tables and live regions on Windows, and 1.4.10, because layouts are tested
only down to the 800 x 600 minimum window at 200% text (see
[Window sizes tested](#window-sizes-tested)).

## Scope and evaluation basis

| Item | Value |
| --- | --- |
| Product | AV Disaster Response (`app/`), version 0.1.0 |
| Platform | The Windows desktop build only (Windows 10 and 11), built with Flutter 3.50 (Dart 3.14). macOS and Linux builds are on the roadmap and are not covered. There is no web or mobile build. |
| Standards | WCAG 2.2 Level A and AA (which also covers WCAG 2.0 and 2.1 A and AA); Revised Section 508 (36 CFR 1194, chapters 3, 5 and 6); EN 301 549 V3.2.1 (chapters 11 and 12), applied to software as WCAG2ICT describes |
| Covered | The startup and error screens, the setup wizard, the shell (navigation rail, status bar, pause, incident and demo banners), the seven pages (Status, Map, Rooms & devices, Network, Incident, History, Settings), their dialogs, the tray menu and Windows notifications. |
| Evaluation methods used | Code review of every screen and shared widget. Automated Flutter widget tests in `app/test/ui/` (listed per screen below), which run Flutter's `textContrastGuideline`, `labeledTapTargetGuideline` and `androidTapTargetGuideline`, check for layout overflow, heading semantics, keyboard order and focus, in 800 x 600 and 1,280 x 800 windows, at 100% and 200% text, in the light, dark, light high-contrast and dark high-contrast themes. An end-to-end walk over the mock servers (`app/test/e2e/demo_campus_e2e_test.dart`) runs detection, confirm, plan, close and the after-action export, and checks contrast and tap targets on the Status, Incident and History pages with live mock data. One Windows integration test (`app/integration_test/app_test.dart`), which CI runs on Windows, runs the same walk in the real Windows build in demo mode, reads back the window caption and checks that the window cannot be made smaller than 800 x 600. A source review of the Flutter 3.50 Windows accessibility bridge (how Flutter semantics reach UI Automation). |
| Not yet done | Testing with NVDA, Narrator or JAWS. Inspection with Accessibility Insights for Windows. Keyboard, text size, contrast-theme and animation checks on a real Windows build. An independent audit. See the [manual test procedure](#manual-test-procedure). |
| What the automated tests cannot show | Flutter widget tests run headless and check Flutter's own semantics tree. They do not drive Windows UI Automation or a screen reader, so they cannot show what NVDA or Narrator actually say. |

The **Evidence** column in the tables below tells you what each entry rests
on:

- **Auto**: checked by the automated tests named, with paths relative to
  `app/`.
- **Code**: established by code review. The behaviour is implemented, but no
  test asserts it directly.
- **Manual**: must be confirmed with assistive technology or Windows
  settings on a real build. **None of these checks has been run yet.** A
  criterion whose evidence includes Manual is a design claim until then.

### Window sizes tested

The original test plan called for checks at 320 px and 1,280 px wide. We
changed that on purpose. AV Disaster Response is a Windows desktop app with
a minimum window of 800 x 600, so the automated tests run every screen at
800 px and 1,280 px wide, each at 100% and 200% text.

WCAG 1.4.10 Reflow asks that content work at 320 CSS px wide without
scrolling in two directions, which is what a 1,280 px web page looks like at
400% zoom. WCAG2ICT applies it to desktop software, but a desktop app has no
browser zoom, and this app does not lay out below 800 px. What is checked
instead:

- At 800 x 600 with 200% text, the tests find no layout overflow on any
  page. By design (code review, not a test assertion), every page scrolls
  vertically only, except data tables, which WCAG allows to scroll
  sideways.
- Windows smaller than 800 x 600, and the 400% magnification that 320 px
  stands for, are not tested. Users who need more magnification can use
  Windows Magnifier, which enlarges the screen but does not reflow the app.

That is why 1.4.10 is marked **Partially Supports** in the ACR below, and
not Supports.

## Accessibility features

- **Screen readers.** Each page has one level 1 heading, and each section a
  level 2 heading, named exactly by its visible text. Every control has a
  name, role and state. Decorative icons are hidden from assistive
  technology. See [limitation 2](#known-limitations) for how Windows
  exposes headings.
- **Live changes.** The Announcer gathers live data changes ("3 devices
  went offline.") into one summary at most every 10 seconds. Nothing is
  announced while updates are paused, and **Announce changes** in Settings
  turns summaries off. Results of the commander's own actions, such as
  "Copied to clipboard", "Sorted by Room, ascending" or "6 rooms shown", are
  announced at once, even while paused or with **Announce changes** off.
  The freshness status and the incident banner are also marked as live
  regions while updates run and **Announce changes** is on.
- **Pause.** **Pause updates**, above every page, freezes the data on screen
  until **Resume updates** (the incident banner still changes; see
  [limitation 10](#known-limitations)). It is the first control after the
  freshness status. The bar shows when the data on screen is from.
- **Keyboard.** Everything in the window works by keyboard. Tab finishes
  the navigation rail before the page. Choosing a page moves focus to its
  heading. Table headers sort with Enter or Space. Dialogs open with focus
  on their first field, or on Cancel when they confirm something, and close
  with Escape. When the focused control goes away (a removed row, a
  dismissed suggestion), focus moves to the nearest heading or action, never
  back to the top of the window. The only single-key shortcuts are the
  map's arrow, plus, minus and Home keys, which work only while the map
  has focus.
- **Focus.** Buttons, inputs, switches, chips and segmented buttons show a
  3 px focus outline with at least 3:1 contrast. Every other focusable
  control (navigation destinations, list rows, table headers, the map) gets
  an app-wide two-tone focus ring that reaches 3:1 against any neighbouring
  colour.
- **Colour and contrast.** Light, dark and high-contrast themes; the Windows
  light or dark setting is followed. Text meets at least 4.5:1, or 7:1 in
  high contrast. A Windows contrast theme switches the app to its own
  high-contrast theme.
- **Not by colour alone.** Every state is an icon, a word and a solid
  border:
  - Devices: Online, Offline, Degraded, Unknown, Sources disagree.
  - Sources: OK, Partial data, Unreachable, Sign-in failed, Invalid
    settings, Not checked yet, Turned off.
  - Priorities: P1 to P5 (read as "Priority 1" and so on) and Priority
    unknown.
  - Incidents: Suspected, Active, Recovering, Closed.
  - Room work: Not assigned, Assigned, In progress, Done, Blocked.
- **Maps have text equivalents.** The map drawing is hidden from screen
  readers. The map area is one focusable item named with a summary, such
  as "Campus map with 12 buildings; 3 with devices offline. The building
  list gives the same information as text." The building list next to it
  carries every count and action. Map markers show an icon, a label and a
  count, and the legend pairs every colour with an icon and a word.
- **Text size.** The in-app text size runs from 100% to 200% and is
  multiplied by the Windows text size, up to 300% in all. Layouts wrap and
  reflow instead of clipping; table rows grow with their text. The window
  cannot be made smaller than 800 x 600 unless the screen itself is
  smaller.
- **Motion.** **Reduce motion** in Settings sets every app animation to
  zero, including page transitions, theme changes and progress spinners,
  which become a still icon. The app does the same when Windows
  **Animation effects** is off. Nothing flashes.
- **Target size.** Every interactive target is at least 48 x 48 px.
- **Plain facts.** The app states counts, times and readings, in local time,
  never causes or judgements. For example: "Incident active since 10:05 -
  23 rooms affected".
- **Safe messages.** Error text, notifications, exports and copied text
  never show passwords, tokens or other secrets, or the names of people
  from schedules.

## Screen notes

What each part of the app offers to assistive technology, and the tests
that check it. Test paths are relative to `app/`.

### Shell: navigation rail and status bar

- The rail ("Main navigation") lists the seven pages with icons and words.
  The selected page reads as selected. The rail scrolls at large text sizes
  so no page is cut off.
- The status bar shows the freshness status (Live, Connecting…, No
  data yet, Reconnecting…, Paused, Not configured) in words, then **Pause
  updates**, then the incident banner with **Open incident** while an
  incident is open. In demo mode a banner says so and offers **Leave demo
  mode**, with confirmation.
- Each page sets the window caption to "*Page* - AV Disaster Response".
- Changes of freshness ("Updates: Reconnecting…") and of the incident
  banner ("Incident opened: active.") are spoken through the same batched
  announcements as device changes, as well as being live regions.
- While updates are paused, live regions are turned off and the Announcer
  is silent.
- After **Delete all local data**, until the app starts again, one panel
  covers the window: an icon, "Local data was deleted. Restart the app to
  set it up again.", **Restart** (when the app can restart itself) and
  **Quit**. Focus moves to its heading and the message is spoken; the
  pages underneath are out of reach of Tab and screen readers.
- Tests: `test/ui/shell/shell_wiring_test.dart`,
  `test/ui/shell/shell_focus_announce_test.dart`,
  `test/ui/status_bar_test.dart`, `test/ui/announcer_test.dart`,
  `test/ui/accessibility_test.dart`, `test/ui/app_test.dart`,
  `test/ui/theme_contrast_test.dart`, `test/ui/widgets/heading_test.dart`,
  `test/ui/widgets/screen_body_test.dart`, `integration_test/app_test.dart`
  (caption on Windows).

### Startup and error screens

- "Opening the app" names what is happening in words. Under reduce motion
  the spinner is a still hourglass icon.
- Each startup problem has its own page: a level 1 heading naming the
  problem (for example "The local data cannot be unlocked"), a status chip
  in words ("Not opened"), a plain explanation, and a level 2 heading
  "What you can do" with numbered steps and buttons (Try again, Copy
  command, Open without demo mode, Delete local data and start over).
- Deleting local data asks first, with focus on Cancel.
- Tests: `test/ui/shell/startup_test.dart` (the wording of every error,
  including the demo-mode errors; one error page and one demo-mode error
  page at both window sizes and text sizes, in all four themes).

### Setup wizard

- Seven steps: Welcome, Campus, Buildings, Data sources, Rooms, Network
  baseline, Finish. "Step 2 of 7: Campus" is shown as text above the
  progress bar, and each step title is a level 2 heading. Next and Back move
  focus to the new step's heading.
- Every field has a visible label. Errors appear in text next to the
  field, and focus moves to the first field to fix. Problems with no field
  (such as a missing campus area) are spoken when Next is refused.
- Password and token fields are obscured and can be pasted into. A saved
  secret is never shown again ("Saved. Leave blank to keep the saved
  password.").
- The campus area can be typed as corner coordinates or taken from the map
  view. Buildings can be added from typed coordinates or OpenStreetMap, and
  their outlines typed as a corner list (see [Map](#map)). The
  shop can be placed by typed coordinates, by choosing a building, or by
  moving the map with the arrow keys and choosing **Put the shop under the
  crosshair**. No step needs the mouse.
- Connection tests report Connected, Could not reach, Sign-in rejected or
  Misconfigured in words. Results of the commander's actions (buildings
  found, rooms fetched, CSV columns read) are spoken.
- Close setup keeps valid edits, so nothing has to be typed twice.
- Tests: `test/ui/screens/setup_wizard/wizard_accessibility_test.dart`,
  `wizard_flow_test.dart` (keyboard, including 80 Tab presses through the
  Campus step with no trap), `wizard_sources_test.dart`,
  `wizard_review_test.dart`, `wizard_map_kit_test.dart`,
  `test/ui/map/map_kit_widgets_test.dart` (typed corners and building
  editor), `test/ui/map/map_tap_test.dart` (the crosshair by keyboard).

### Status

- Sections: Devices (the totals), Network baseline, Sources, Buildings by
  impact (a sortable table), Review queue, and, when detection fires, a
  "Possible incident" panel with "What was seen" and "Patterns" as level 3
  headings.
- **Network baseline** is one line with a status chip (icon and word): how
  many baseline hosts are not answering ping compared with the saved
  baseline, or that no baseline is saved or ping monitoring is off. Its
  **Open Network page** button opens the Network page.
- A source that is down or rejects its sign-in reads **Unknown** for its
  devices, never Offline, and the board says so in words. A failing ping
  source, or one that has not checked its hosts yet while others report,
  makes the Network baseline line read **Unknown**, never Offline or All
  answering.
- Batched change summaries ("3 devices went offline.") are spoken on
  whichever page is open, at most one every 10 seconds, and never while
  paused.
- "Dismiss for now", "Resume updates" and "Resume monitoring" remove the
  focused button; focus moves to the board's first action.
- The Review queue section's **Open review queue** button opens the Review
  queue tab of Rooms & devices with the queue's filters cleared, so the
  items shown match the count on the board, and says how many items there
  are.
- The board is built in full, not as it scrolls, so Shift+Tab can always
  return to controls scrolled out of view, such as "Declare incident".
- Tests: `test/ui/screens/status/status_accessibility_test.dart`,
  `status_screen_test.dart` (keyboard order, batching, pause),
  `status_baseline_test.dart` (the Network baseline line),
  `status_text_test.dart` (wording).

### Map

- The **building list is the text equivalent** of the map: every building
  with its offline and total counts and its top priority, sorted by impact.
  Each row is a button that selects the building, and the map moves to it.
  "Open in Rooms & devices" opens the building's rooms.
- The map drawing is **hidden from screen readers by design**. The map
  area is one focusable item named with its summary. With the map focused,
  the arrow keys move it, plus and minus zoom, and Home shows the starting
  view. Zoom in, Zoom out and Show starting view are also buttons.
- Buildings cannot be selected on the map with the keyboard; keyboard and
  screen reader users select them in the list.
- If map tiles fail or are turned off, a note says so in words and the
  building outlines still show.
- The Map tiles dialog validates its address in text next to the field and
  moves focus there.
- The building editor's **corner list is the text equivalent** of an
  outline being drawn. Each corner has latitude and longitude fields,
  **Move on the map** and **Remove**, plus **Add corner** and **Add the map
  centre as a corner**, so outlines can be drawn without a mouse. Outline
  problems (fewer than 3 corners, corners at the same place, edges that
  cross) are shown next to the list and announced. Field errors are shown
  on their fields. After a corner is removed, focus moves to the next
  corner, else the previous one, else **Add corner**.
- Tests: `test/ui/screens/map/map_screen_test.dart` (list as text
  equivalent, keyboard, screen-reader tap and focus on every row, pause,
  the accessibility matrix), `test/ui/map/map_kit_widgets_test.dart`,
  `test/ui/map/building_outline_test.dart` (drawing and editing an
  outline by keyboard and from the corner list).

### Rooms & devices

- Three tabs: Rooms, Devices and Review queue, each with a count. Search
  and filters sit above a sortable list; each list row opens a detail.
- In wide windows the list and detail sit side by side. When the page is
  narrower than 900 px times the text size (1,800 px at 200% text) the
  detail replaces the list, with a Back button; Back returns focus to the
  row, scrolled into view.
- The number of results is spoken after typing pauses ("6 rooms shown")
  and when a filter changes.
- Bulk review actions show "Working: 3 of 10" as text and a progress bar.
  Until the first item is done the text reads "Working on 10 items…";
  under reduced motion that bar stays still and is hidden from screen
  readers, because the text carries the meaning. Each review item title is
  a level 3 heading.
- Room schedules show times, event type and headcount, never names.
- Tests: `test/ui/screens/rooms/rooms_accessibility_test.dart`,
  `rooms_regressions_test.dart`, `rooms_tab_test.dart`,
  `devices_tab_test.dart`, `review_tab_test.dart`,
  `rooms_navigation_test.dart`.

### Network

- Sections: Before you scan (the scan sign-off), Subnets, Sweep, Baseline,
  MAC vendor list and Ping monitoring.
- Start stays turned off until the sign-off box is ticked, and a refused
  sweep says why next to the button.
- The sweep shows its progress in words and as a progress bar, and
  progress is announced at most every 10 seconds.
- The hosts-found table says in words where a MAC address came from, such
  as "(from NetDisco)", and a note under the sweep counts MAC addresses by
  source and says why any are unknown.
- **Ignore** and **Stop ignoring** on a comparison row announce the result;
  ignored rows stay hidden after later sweeps, and **Show ignored** lists
  them again.
- Retiring a host, removing a subnet and deleting a baseline ask for
  confirmation.
- The subnet dialog focuses its first field, shows errors next to the field
  and closes with Escape.
- Tests: `test/ui/screens/network/network_accessibility_test.dart` (page
  and subnet dialog in every combination, Tab order, Enter starts a
  sweep), `network_screen_test.dart`, `network_review_test.dart`.

### Incident

- Sections: Declare an incident (or Incident status), Technicians, Plan
  board, Run sheets, Messages, Timeline.
- The plan board reads technician by technician: each technician's stops in
  order, with the room, priority and state in words. Each room has In
  progress, Done, Blocked and Reassign buttons that always stay in place;
  the one matching the room's state reads as selected.
- "Why this order" expands and reads as collapsed or expanded.
- Closing an incident asks for confirmation. When a control the commander
  is using goes away (Declare, Remove Tech 2, the Replan prompt), focus
  moves to that section's heading.
- Run sheets and messages are copied as plain text and "Copied to
  clipboard" is spoken.
- Tests: `test/ui/screens/incident/incident_accessibility_test.dart`,
  `incident_focus_test.dart`, `incident_flow_test.dart`.

### History

- A sortable table of past incidents, newest first. Open incidents carry a
  status chip in words.
- Opening an incident replaces the table with its detail at every window
  width (summary, room outcomes, final plan, timeline). Back returns focus
  to the row.
- The export dialog focuses its first option and closes with Escape.
  Technician labels are left out of exports unless the commander asks for
  them.
- Deleting an incident asks first, with focus on Cancel.
- Tests: `test/ui/screens/history/history_accessibility_test.dart`,
  `history_screen_test.dart`.

### Settings

- Sections: Data sources, Schedule priority, Incident detection, Polling,
  Travel and dispatch, Room matching, Display and accessibility, Desktop,
  Data and privacy, About. "Jump to a section" links move focus to a
  section, and the next Tab reaches its first field.
- **Display and accessibility**: Theme (System, Light, Dark), High
  contrast, Text size (100% to 200%, read as "150 percent"), Reduce motion
  and Announce changes. Changes apply at once.
- Saving with a problem says what to fix, speaks "Incident detection not
  saved. 1 problem to fix.", opens a closed editor if needed and focuses
  the field. Each result is spoken once.
- Delete all local data needs the word DELETE typed; the field's helper
  text says to type it in capital letters.
- Polling has **Pause monitoring** (or **Resume monitoring**), the same as
  the tray menu; the new state is spoken.
- Tests: `test/ui/screens/settings/settings_accessibility_test.dart`,
  `settings_screen_test.dart` (60 Tab presses visit 61 controls in page
  order, and Shift+Tab retraces them), `settings_review_test.dart`.

### Tray and notifications

- The tray icon's tooltip is "AV Disaster Response", or "AV Disaster
  Response (monitoring paused)". Its menu is a standard Windows menu: Open,
  Pause monitoring or Resume monitoring, Declare incident, Quit.
- Pause monitoring is also in Settings > Polling. Resume monitoring
  appears there, and on the Status and Incident pages, while monitoring is
  paused.
- Notifications are standard Windows notifications, read by screen readers
  as Windows presents them. They state counts and source names only, never
  room schedules or people, for example "Possible AV incident" with "14
  devices offline in 2 buildings. Open AV Disaster Response to review."
  How long they stay on screen follows Windows settings, and Windows keeps
  them in the notification centre. They can be turned off in Settings >
  Desktop.
- Tests: `test/state/app_services_test.dart` checks the tray commands and
  the notification wording against a stand-in for the Windows tray. Nothing
  automated checks the native tray menu or notifications; see the manual
  procedure.

## Accessibility Conformance Report (draft)

This report follows the structure of the ITI VPAT® 2.5 WCAG edition. It is
a draft: see the status note at the top.

| Item | Value |
| --- | --- |
| Name of product and version | AV Disaster Response 0.1.0, Windows desktop build |
| Report date | Draft, December 2026 |
| Product description | A Windows desktop app for one campus AV incident commander during a mass outage. It combines read-only data sources into one device inventory, detects incidents, ranks rooms by class schedule, plans technician routes and drafts messages. |
| Contact information | The repository's Issues tab (see [Reporting accessibility problems](#reporting-accessibility-problems)) |
| Notes | Not independently audited. Not yet tested with assistive technology. Conformance levels are the expected levels from code review and automated tests; entries with Manual evidence are unconfirmed. |
| Evaluation methods used | See [Scope and evaluation basis](#scope-and-evaluation-basis). |

### Applicable standards and guidelines

| Standard or guideline | Included in report |
| --- | --- |
| WCAG 2.0 | Level A (Yes), Level AA (Yes), Level AAA (No) |
| WCAG 2.1 | Level A (Yes), Level AA (Yes), Level AAA (No) |
| WCAG 2.2 | Level A (Yes), Level AA (Yes), Level AAA (No) |
| Revised Section 508 (January 18, 2017) | Yes, see [notes](#section-508-and-en-301-549-notes) |
| EN 301 549 V3.2.1 (2021-03) | Yes, see [notes](#section-508-and-en-301-549-notes) |

### Terms

- **Supports**: the functionality of the product has at least one method
  that meets the criterion without known defects, or meets it with
  equivalent facilitation.
- **Partially Supports**: some functionality of the product does not meet
  the criterion.
- **Does Not Support**: the majority of product functionality does not meet
  the criterion.
- **Not Applicable**: the criterion is not relevant to the product.

WCAG2ICT applies some criteria to "sets of software programs" rather than
to one program (2.4.1, 2.4.5, 3.2.3, 3.2.4). We report them against the
app's pages, as if each page were a web page, because that is how the
commander uses them.

### Table 1: Success Criteria, Level A

| Criteria | Conformance Level | Remarks and Explanations | Evidence |
| --- | --- | --- | --- |
| 1.1.1 Non-text Content | Supports | Status icons sit next to the word they illustrate and are hidden from assistive technology. The map drawing is hidden; the focusable map area is named with a summary, and the building list carries the same information. The startup spinner is hidden; the text beside it says what is happening. | Auto: `test/ui/widgets_test.dart`, `test/ui/map/map_kit_widgets_test.dart`, `test/ui/screens/map/map_screen_test.dart`. Manual |
| 1.2.1 Audio-only and Video-only (Prerecorded) | Not Applicable | The app has no audio or video. | Code |
| 1.2.2 Captions (Prerecorded) | Not Applicable | No media. | Code |
| 1.2.3 Audio Description or Media Alternative (Prerecorded) | Not Applicable | No media. | Code |
| 1.3.1 Info and Relationships | Partially Supports | In Flutter's semantics tree every heading is its own header node with a level, fields have labels, and table headers are text. On Windows, a source review of the Flutter 3.50 accessibility bridge shows two gaps. Headings appear to reach UI Automation as groups (Chromium's "header", the banner landmark) without a heading level. Tables have no table, row or column-header roles, so they are probably read as text in order, and a cell is not read with its column header. See limitations 2 and 3. | Auto: `test/ui/accessibility_test.dart`, `test/ui/shell/shell_wiring_test.dart`, `test/ui/screens/status/status_accessibility_test.dart`, `test/ui/screens/network/network_accessibility_test.dart`, `test/ui/screens/rooms/rooms_accessibility_test.dart`. Code (Flutter engine). Manual |
| 1.3.2 Meaningful Sequence | Supports | The semantics order follows the visual order: rail, status bar, page. The incident plan board reads technician by technician. | Auto: `test/ui/screens/incident/incident_accessibility_test.dart`, `test/ui/shell/shell_wiring_test.dart`. Manual |
| 1.3.3 Sensory Characteristics | Supports | Instructions never rely on shape, position or colour; they name controls by their visible words. | Code. Manual |
| 1.4.1 Use of Color | Supports | Every state is a word, an icon and a border; colour only supports them. The map legend pairs colours with icons and words, and markers show counts. | Auto: `test/ui/widgets_test.dart`, `test/ui/accessibility_test.dart`, `test/ui/map/map_kit_widgets_test.dart` |
| 1.4.2 Audio Control | Not Applicable | The app plays no audio. Windows notification sounds follow the Windows settings. | Code |
| 2.1.1 Keyboard | Supports | Every page, dialog and wizard step works with Tab, Shift+Tab, Enter, Space, the arrow keys and Escape. With the map focused, arrows pan and plus and minus zoom; buildings are selected from the building list, which moves the map, and the setup wizard's shop is placed with the crosshair button. The tray menu is a standard Windows menu; its keyboard use has not been checked (limitation 9), but everything in it is also in the window. | Auto: `test/ui/shell/shell_wiring_test.dart`, `test/ui/screens/map/map_screen_test.dart`, `test/ui/map/map_tap_test.dart`, `test/ui/screens/rooms/rooms_accessibility_test.dart`, `test/ui/screens/network/network_accessibility_test.dart`, `test/ui/screens/incident/incident_accessibility_test.dart`, `test/ui/screens/history/history_accessibility_test.dart`, `test/ui/screens/settings/settings_screen_test.dart`, `test/ui/screens/setup_wizard/wizard_flow_test.dart`. Manual |
| 2.1.2 No Keyboard Trap | Supports | Full Tab cycles leave every page, the map and every dialog. Dialogs close with Escape. | Auto: `test/ui/shell/shell_wiring_test.dart`, `test/ui/screens/incident/incident_accessibility_test.dart`, `test/ui/screens/history/history_accessibility_test.dart`, `test/ui/screens/rooms/rooms_accessibility_test.dart`, `test/ui/screens/setup_wizard/wizard_flow_test.dart`, `test/ui/map/map_kit_widgets_test.dart`. Manual |
| 2.1.4 Character Key Shortcuts | Supports | The only single-key shortcuts are the map's plus and minus keys (and the arrow and Home keys), which act only while the map has focus. | Auto: `test/ui/map/map_kit_widgets_test.dart`. Code |
| 2.2.1 Timing Adjustable | Supports | The app sets no time limits. Windows notifications stay as long as Windows settings say and remain in the notification centre. | Code |
| 2.2.2 Pause, Stop, Hide | Supports | **Pause updates** above every page freezes the device data on every page until **Resume updates**, and silences announcements and live regions. By design, the incident banner and a new incident suggestion still change while paused, because they are urgent; they are not announced while paused. The only moving indicators are progress spinners, which become still icons under Reduce motion. | Auto: `test/ui/status_bar_test.dart`, `test/ui/shell/shell_wiring_test.dart`, `test/ui/announcer_test.dart`, `test/ui/screens/map/map_screen_test.dart`, `test/ui/screens/status/status_screen_test.dart`. Manual |
| 2.3.1 Three Flashes or Below Threshold | Supports | Nothing flashes. | Code |
| 2.4.1 Bypass Blocks | Supports | Choosing a page in the rail moves focus to that page's level 1 heading, past the rail and the status bar. There is no skip link. Heading navigation with a screen reader depends on limitation 2. | Auto: `test/ui/shell/shell_wiring_test.dart`. Manual |
| 2.4.2 Page Titled | Supports | The window caption is "*Page* - AV Disaster Response" for each page, and each page has a level 1 heading naming it. | Auto: `test/ui/accessibility_test.dart`, `test/ui/shell/shell_wiring_test.dart`, `integration_test/app_test.dart` (reads the native caption on Windows) |
| 2.4.3 Focus Order | Supports | Focus moves in reading order. When the focused control is removed or disabled, focus moves to the nearest heading or action. Closing a detail or dialog returns focus to where it was. | Auto: `test/ui/shell/shell_wiring_test.dart`, `test/ui/screens/incident/incident_focus_test.dart`, `test/ui/screens/settings/settings_review_test.dart`, `test/ui/screens/status/status_screen_test.dart`, `test/ui/screens/rooms/rooms_regressions_test.dart`, `test/ui/screens/history/history_accessibility_test.dart`. Manual |
| 2.4.4 Link Purpose (In Context) | Supports | Buttons and links say what they do and to what: "Open in Rooms & devices", "Check now, GVE", "Retire 10.20.1.15", the map tile credit. | Auto: `labeledTapTargetGuideline` in every screen's accessibility test. Code. Manual |
| 2.5.1 Pointer Gestures | Supports | No multi-point or path-based gestures. Map zoom has Zoom in, Zoom out and Show starting view buttons. | Code. Manual |
| 2.5.2 Pointer Cancellation | Supports | Material controls act on release, and moving the pointer away cancels. A map click acts on release. | Code |
| 2.5.3 Label in Name | Supports | Accessible names start with the visible label ("Check now, GVE (test)", "Available, Tech 1"). Status chips with abbreviations ("P1") are not controls and are read in full ("Priority 1"). | Auto: `test/ui/screens/status/status_screen_test.dart`, `test/ui/screens/incident/incident_focus_test.dart`, `test/ui/status_bar_test.dart`, `test/ui/app_test.dart`. Manual |
| 2.5.4 Motion Actuation | Not Applicable | No device-motion input. | Code |
| 3.1.1 Language of Page | Supports | All interface text is English and the app runs in the English locale. | Code. Manual |
| 3.2.1 On Focus | Supports | Focus never navigates or changes context. | Code |
| 3.2.2 On Input | Supports | Settings, filters and pickers apply in place without moving focus. Searches update the list and speak the count. | Auto: `test/ui/screens/incident/incident_focus_test.dart`, `test/ui/screens/rooms/rooms_regressions_test.dart`, `test/ui/app_test.dart`. Manual |
| 3.2.6 Consistent Help | Not Applicable | The app has no help mechanism repeated across pages. The startup error pages' "What you can do" steps are specific to each problem. | Code |
| 3.3.1 Error Identification | Supports | Errors are described in text next to the field, focus moves to the first field to fix, and the problem is spoken. Errors without a field appear in an error panel. Secrets are removed from every message. | Auto: `test/ui/widgets_test.dart`, `test/ui/screens/settings/settings_review_test.dart`, `test/ui/screens/setup_wizard/wizard_sources_test.dart`, `test/ui/screens/setup_wizard/wizard_review_test.dart`, `test/ui/screens/network/network_screen_test.dart`, `test/ui/screens/map/map_screen_test.dart`. Manual |
| 3.3.2 Labels or Instructions | Supports | Every field has a visible label, with helper text where the format matters (subnets in CIDR form, DELETE in capital letters). | Auto: `labeledTapTargetGuideline` in every screen's accessibility test. Code. Manual |
| 3.3.7 Redundant Entry | Supports | The wizard saves each step and keeps valid edits on Close. Editing a source keeps its saved secret unless a new one is typed. The configuration can be exported, without secrets, for a backup commander. | Auto: `test/ui/screens/setup_wizard/wizard_review_test.dart`, `test/ui/screens/setup_wizard/wizard_sources_test.dart`, `test/ui/screens/settings/settings_screen_test.dart` |
| 4.1.1 Parsing (WCAG 2.0 and 2.1 only) | Supports | Removed from WCAG 2.2. For WCAG 2.0 and 2.1 reports: the app exposes no markup; Flutter builds the accessibility tree directly. | Code |
| 4.1.2 Name, Role, Value | Supports | Buttons, text fields, checkboxes, radio buttons, switches, sliders and links reach UI Automation with their names, roles and states, including selected and expanded. The text size slider reads "Text size, 150 percent"; sorted table headers read "sorted ascending"; progress bars report a percentage. Headings and tables are covered under 1.3.1. | Auto: `labeledTapTargetGuideline` in every screen's accessibility test, `test/ui/app_test.dart`, `test/ui/widgets_test.dart`, `test/ui/screens/map/map_screen_test.dart`, `test/ui/screens/incident/incident_focus_test.dart`, `test/ui/screens/rooms/rooms_regressions_test.dart`. Code (Flutter engine). Manual |

### Table 2: Success Criteria, Level AA

| Criteria | Conformance Level | Remarks and Explanations | Evidence |
| --- | --- | --- | --- |
| 1.2.4 Captions (Live) | Not Applicable | No media. | Code |
| 1.2.5 Audio Description (Prerecorded) | Not Applicable | No media. | Code |
| 1.3.4 Orientation | Supports | Desktop windows of any shape; no orientation lock. | Code |
| 1.3.5 Identify Input Purpose | Not Applicable | The app collects no information about the commander. Its user name, password and token fields hold sign-in details for vendor systems, normally service accounts. The fields set no autofill purpose. If your campus signs in to these systems with personal accounts, report this criterion as Does Not Support. | Code |
| 1.4.3 Contrast (Minimum) | Supports | Theme colour pairs reach 4.5:1 (7:1 in high contrast), including every status chip, legend and banner colour. `textContrastGuideline` passes on every page in all four themes, and on every wizard step and the main dialogs. Map tiles are third-party pictures; the labels and counts the app draws on the map have their own backing. | Auto: `test/ui/theme_contrast_test.dart`, every `*_accessibility_test.dart`, `test/ui/map/map_kit_widgets_test.dart`. Manual (text over map tiles) |
| 1.4.4 Resize Text | Supports | Text size from 100% to 200% in Settings, multiplied by the Windows text size (up to 300% in all), which Flutter reads from Windows. Every page and wizard step, and the main dialogs, are tested at 200% with no overflow, pages and wizard steps in 800 px and 1,280 px wide windows. | Auto: every `*_accessibility_test.dart`, `test/ui/app_test.dart`. Manual (Windows text size) |
| 1.4.5 Images of Text | Supports | No images of text. Map tiles may contain street names; the building list carries the information the app adds. | Code |
| 1.4.10 Reflow | Partially Supports | The window cannot be made smaller than 800 x 600. At that size with 200% text every page scrolls vertically only, except data tables, which scroll sideways as WCAG allows. List-and-detail layouts switch to one pane when the page is narrower than 900 px times the text size. Not tested: windows below 800 x 600, which happen only when display scaling leaves a smaller screen, and combined text sizes above 200% (limitation 7). Tested at 800 px wide, not the 320 px the criterion names; see [Window sizes tested](#window-sizes-tested). | Auto: every `*_accessibility_test.dart` (800 x 600 at 200%), `integration_test/app_test.dart` (minimum window size on Windows). Code (`windows/runner/main.cpp`, `windows/runner/win32_window.cpp`). Manual |
| 1.4.11 Non-text Contrast | Supports | Chip, marker, banner and field borders reach 3:1 against every surface. The focus outline is 3 px at 3:1 or more, and the two-tone focus ring has 9:1 between its tones. The selected rail item is outlined at 3:1. | Auto: `test/ui/theme_contrast_test.dart`, `test/ui/shell/shell_wiring_test.dart`. Manual (building outlines over map tiles) |
| 1.4.12 Text Spacing | Not Applicable | WCAG2ICT applies this criterion to software only where the platform lets users override text spacing. Flutter draws its own text and offers no such override. No text container has a fixed height, so larger text wraps and grows. | Code |
| 1.4.13 Content on Hover or Focus | Supports | The only hover content is Material tooltips on icon buttons, which repeat the button's name. Check with the manual procedure that Escape dismisses them and that they stay while hovered. | Code. Manual |
| 2.4.5 Multiple Ways | Supports | A room can be reached from the Status board, the Map's building list ("Open in Rooms & devices"), the Rooms & devices search and filters, and the Incident plan board. Every page is in the rail. | Auto: `test/ui/screens/map/map_screen_test.dart`, `test/ui/screens/rooms/rooms_navigation_test.dart` |
| 2.4.6 Headings and Labels | Supports | Headings name each page, section and step; labels say what each field holds. | Auto: heading checks in every `*_accessibility_test.dart`. Code |
| 2.4.7 Focus Visible | Supports | The theme focus outline and the app-wide two-tone focus ring, including on the map, list rows and table headers. | Auto: `test/ui/theme_contrast_test.dart`, `test/ui/shell/shell_wiring_test.dart`. Manual |
| 2.4.11 Focus Not Obscured (Minimum) | Supports | Focus traversal scrolls the focused control into view, and a row that gets focus back is scrolled into view. The rail and status bar sit outside the scrolling content. On the map, the tile note sits above the map; the zoom buttons, the tile credit and (in setup) the crosshair button cover corners of the focusable map area, which stays mostly visible. | Auto: `test/ui/screens/rooms/rooms_regressions_test.dart`. Code. Manual |
| 2.5.7 Dragging Movements | Supports | Nothing requires dragging. The map can be dragged, but every result has a single-pointer way: the zoom and starting-view buttons, clicking a building in the list (the map moves to it), typed corners for the campus area, typed coordinates for buildings and the shop, and a single click on the map for the shop. The text size slider can be clicked at a point on its track. There are no pan buttons (limitation 6). | Auto: `test/ui/map/map_kit_widgets_test.dart`, `test/ui/map/map_tap_test.dart`, `test/ui/screens/map/map_screen_test.dart`. Code. Manual |
| 2.5.8 Target Size (Minimum) | Supports | The theme makes targets at least 48 x 48 px. `androidTapTargetGuideline` (48 px) passes on every page and wizard step and on the main dialogs. | Auto: every `*_accessibility_test.dart` |
| 3.1.2 Language of Parts | Supports | All interface text is English. Room, building and device names are identifiers from the data. | Code |
| 3.2.3 Consistent Navigation | Supports | The same rail, in the same order, and the same status bar on every page. | Code |
| 3.2.4 Consistent Identification | Supports | States and actions keep the same words everywhere: every screen takes its status words from one shared set, and repeated actions use one pattern ("Check now, *source*"). | Auto: `test/ui/widgets_test.dart`. Code |
| 3.3.3 Error Suggestion | Supports | Errors say what to change, for example "Choose the start column." or that the address must start with `https://`. | Auto: `test/ui/screens/setup_wizard/wizard_sources_test.dart`, `test/ui/screens/network/network_screen_test.dart`, `test/ui/screens/settings/settings_screen_test.dart`, `test/ui/screens/map/map_screen_test.dart` |
| 3.3.4 Error Prevention (Legal, Financial, Data) | Supports | The app never changes data on vendor systems. Closing an incident, removing a source, retiring a host, deleting a subnet, baseline or incident, and leaving demo mode ask for confirmation, with focus on Cancel. Deleting all local data needs DELETE typed. Importing a configuration shows a preview first. | Auto: `test/ui/widgets_test.dart`, `test/ui/screens/incident/incident_flow_test.dart`, `test/ui/screens/settings/settings_screen_test.dart`, `test/ui/screens/network/network_screen_test.dart`, `test/ui/screens/history/history_screen_test.dart` |
| 3.3.8 Accessible Authentication (Minimum) | Supports | The app itself has no sign-in. Vendor passwords, tokens and keys are typed once in setup, can be pasted, and involve no cognitive test. | Code. Manual (paste into a password field) |
| 4.1.3 Status Messages | Partially Supports | Change summaries and the results of the commander's actions are spoken through Flutter's announcement service without moving focus. Change summaries are never spoken while paused. On Windows, Flutter 3.50 sends every announcement as an alert, so it may interrupt speech. The freshness status and the incident banner are live regions, which the Windows accessibility bridge does not appear to pass to UI Automation, so their changes are also announced (limitation 4). Kept at Partially Supports until checked with a screen reader. | Auto: `test/ui/announcer_test.dart`, `test/ui/shell/shell_focus_announce_test.dart`, `test/ui/status_bar_test.dart`, `test/ui/screens/status/status_screen_test.dart`, `test/ui/screens/settings/settings_review_test.dart`, `test/ui/screens/setup_wizard/wizard_review_test.dart`, `test/ui/screens/rooms/rooms_regressions_test.dart`. Code (Flutter engine). Manual |

## Section 508 and EN 301 549 notes

| Provision | Notes |
| --- | --- |
| 508 E207.2 / EN 301 549 chapter 11 (software) | The Windows build is evaluated against the WCAG criteria above, applied to software as WCAG2ICT describes. |
| 508 chapter 3 / EN 301 549 chapter 4 Functional performance criteria | Not reported separately. They follow from the WCAG results above and from the manual procedure, which has not been run. |
| 502.2.1, 502.4 / 11.5.2.1, 11.5.2.2, 11.6.1 | Not applicable. These apply to platform software. |
| 502.2.2 / 11.6.2 No disruption of accessibility features | The app does not change or turn off Windows accessibility features such as Magnifier, Narrator, Sticky Keys or Filter Keys. Confirm with the manual procedure. |
| 502.3 / 11.5.2.3 to 11.5.2.17 Accessibility services | Partially supports. Flutter exposes its semantics tree to Windows through UI Automation and MSAA. Controls reach it with name, role, state and value. Headings, tables and live regions do not reach it fully (limitations 2 to 4). Verify with the manual procedure and Accessibility Insights for Windows. |
| 503.2 / 11.7 User preferences | The app follows the Windows light or dark mode, text size, high-contrast setting and Animation effects setting (limitation 5). In high contrast it uses its own high-contrast theme instead of the Windows contrast theme colours (limitation 8). |
| 503.4 / 7.3 User controls for captions and audio description | Not applicable. There is no media. |
| 504 / 11.8 Authoring tools | Not applicable. Message drafts and exports are plain text, Markdown or CSV that the commander copies or saves. |
| 602 / chapter 12 Documentation and support | The docs and this document are plain Markdown, readable with assistive technology. Accessibility support requests can be raised as described below. |

## Known limitations

1. **Not tested with assistive technology.** No one has used the app with
   NVDA, Narrator or JAWS, or inspected it with Accessibility Insights.
   Every entry marked Manual is unconfirmed.
2. **Headings on Windows.** The app marks every heading with a level, and
   the widget tests check this in Flutter's semantics tree. A source review
   of the Flutter 3.50 Windows accessibility bridge shows that headings
   reach UI Automation as groups with Chromium's "header" role (the banner
   landmark), and the heading level is not passed on. Screen readers may
   read them as plain text or as a landmark, and heading navigation (H in
   NVDA and Narrator) may not find them. Choosing a page in the rail still
   moves focus to its heading. Fixing this needs a change in Flutter.
3. **Tables on Windows.** Flutter's Windows bridge has no table, row or
   column-header roles. Data tables are probably read as text in reading
   order: the column names once, then each row's cells. Sorted column
   headers name their order ("sorted ascending" or "sorted descending").
4. **Announcements on Windows.** The app asks for polite announcements, but
   Flutter on Windows sends each one as an alert, which may interrupt what
   the screen reader is saying. The 10-second batching limits how often
   this happens. The freshness status and the incident banner are marked as
   live regions, which the Windows bridge does not appear to pass to UI
   Automation, so the app also announces their changes ("Updates:
   Reconnecting…", "Incident opened: active."). Announcement behaviour has
   not been checked with a real screen reader.
5. **Windows animation setting.** Flutter 3.50 on Windows does not report
   the Windows "Animation effects" setting, so the app reads it itself
   (`SystemParametersInfo`) at start and whenever the window comes back to
   the front. A change made while the app is in front takes effect the next
   time it is brought back. Some animations inside Flutter also ignore
   reduce motion: for example, text-field helper and error text fades in
   over about 167 ms. Every animation in the app's own code turns off.
6. **The map.** The map drawing is hidden from screen readers by design.
   Buildings cannot be selected on the map with the keyboard; the building
   list is the text equivalent and selecting a building there moves the
   map. The map has zoom and starting-view buttons but no pan buttons; with
   a pointer, panning is by dragging only.
7. **Small screens and large text.** The window cannot be made smaller
   than 800 x 600, the smallest size the layouts are tested at, with 200%
   text. When Windows display scaling leaves a screen smaller than that,
   the window can shrink to fit it; layouts below 800 x 600 are not tested
   and the rail does not collapse. Combined text sizes above 200% (the
   in-app size times the Windows text size, up to 300%) are not tested. At
   high text sizes data tables (for example the History detail tables at
   800 px and 200% text) scroll sideways, which WCAG allows for data
   tables.
8. **Windows contrast themes.** Flutter draws its own controls, so the app
   does not take its colours from the Windows contrast theme. When Windows
   reports high contrast, the app switches to its own high-contrast theme,
   which meets 7:1 for text.
9. **Tray.** The tray menu is a standard Windows menu, but opening it from
   the keyboard (Windows+B, then the arrow keys and the context menu key or
   Shift+F10) has not been tested. Everything in it is also in the window:
   **Pause monitoring** is in Settings > Polling. With **Keep running in
   the tray when closed** on, closing the window hides it; to quit without
   the tray menu, turn that option off in Settings > Desktop first. Demo
   mode has no tray icon and shows no Windows notifications.
10. **Pause and the incident.** Pause updates freezes device data on every
    page but not the incident banner or a new incident suggestion, which
    are urgent. Those changes are shown but not announced while paused.
11. **No skip link.** Keyboard users pass the navigation rail, Pause updates
    and, during an incident, Open incident before reaching a page's
    controls by Tab. Choosing a page in the rail moves focus straight to
    its heading.
12. **Long lists are built as they scroll.** The Rooms & devices lists,
    History, Network, and the Map page side by side build content near
    the visible area first. A screen reader may not list rows far down
    until they are scrolled into view, and Shift+Tab may not return to a
    control scrolled far out of view. Scroll up, or choose the page in the
    navigation rail to return to its heading. The other pages are built in
    full. Settings has jump links to every section.

## Manual test procedure

Run this procedure for every release you include in an ACR. Use a release
build in demo mode against the mock servers in `tools/mock_servers`, and
switch between their outage scenarios (see
[its README](tools/mock_servers/README.md)), so the app shows offline
devices, an incident and source failures. Record each result as Pass,
Fail (with notes) or N/A in
[the test record](docs/accessibility/manual-test-record.md), together with
the build, the Windows version and the assistive technology versions.

### Test matrix

| Platform | Assistive technology or setting |
| --- | --- |
| Windows 11 | NVDA (latest) |
| Windows 11 | Narrator |
| Windows 11 | JAWS (latest), if your campus uses it |
| Windows 10 and 11 | Keyboard only, no assistive technology |
| Windows 11 | Settings > Accessibility > Text size at 200% |
| Windows 11 | Settings > Accessibility > Contrast themes (each theme) |
| Windows 11 | Settings > Accessibility > Visual effects > Animation effects off |
| Windows 11 | Magnifier at 200% to 400% |
| Windows 11 | Accessibility Insights for Windows |

### Preparation

1. Start the mock servers: `cd tools/mock_servers`, then
   `dart run mock_servers`. They start at the current time, so the class
   schedule lines up with the app's clock.
2. Build the app with `flutter build windows --release` from `app/`, and
   start it with `build\windows\x64\runner\Release\av_disaster_response.exe
   --demo`. Confirm the demo banner shows.
3. Start the `building-power` scenario through the mock servers' control
   API. One building's devices go offline about 2 minutes later.
4. Open each page once so it is loaded.

Later steps switch to other scenarios: `partial-campus` for more offline
devices, and `source-down` for a failing source.

Demo mode has no tray icon and shows no Windows notifications. For
Keyboard only step 11 and NVDA step 16, start the app without `--demo`,
set up with at least one data source you can reach, and leave **Keep
running in the tray when closed** on in the setup wizard's Finish step. A
source you make unreachable, for example by disconnecting the network,
raises a notification after two failed polls in a row, and another when
it answers again.

### Keyboard only

1. Press Tab from the top of the window. Focus moves through the rail, then
   to **Pause updates** in the status bar, then into the page.
2. On every page, reach and operate every control with Tab, Shift+Tab,
   Enter, Space, the arrow keys and Escape. Note any control you cannot
   reach or operate.
3. Check that focus is always visible, in particular on rail items, list
   rows, table headers and the map.
4. Choose each page in the rail with Enter. Focus moves to the page's
   heading.
5. Sort a table by a column with Enter, and reverse it with Enter again.
6. Map: Tab to the map. Move it with the arrow keys, zoom with plus and
   minus, press Home. Tab on to the zoom buttons, then the building list.
   Select a building with Enter; the map moves to it. Choose **Open in Rooms
   & devices**.
7. Rooms & devices: narrow the window as far as it goes (800 px). Open a
   room, then choose **Back to rooms**. Focus returns to the row, which is
   visible.
8. Incident: declare an incident, set the technician count, plan, mark a
   room Done and choose Replan. Focus never jumps back to the rail. Close
   the incident and confirm with the keyboard.
9. Open every dialog (subnet, map tiles, edit room, export, confirmations).
   Focus starts on the first field or on Cancel; Escape closes it and focus
   returns to the control that opened it.
10. Setup wizard: from Settings, choose **Open setup wizard**. Complete the
    Campus step with typed corner coordinates only, and place the shop by
    moving the map with the arrow keys and choosing **Put the shop under
    the crosshair**. Leave a required field empty and press Next: focus
    moves to the field and the error is next to it.
11. Tray: press Windows+B, move to the app's icon with the arrow keys, and
    try Enter, the context menu key and Shift+F10. Record whether the menu
    opens and whether Pause monitoring and Quit work.
12. Cycle Tab through each page and dialog until focus comes back round.
    Nothing traps focus.

### NVDA

1. Start NVDA, then the app. Record the NVDA version. NVDA may treat the
   app as an application rather than a document, so browse mode (H and
   arrow-key reading) may not be available. If so, read with object
   navigation (NVDA+Numpad keys) and record that.
2. Press Tab through the rail. Each page is read with its name and
   whether it is selected.
3. Press H, then Insert+F7 (elements list, headings). Record whether the
   page's headings are found and whether their levels are read
   (limitation 2).
4. Read the Status page. Status chips are read as words, and priorities
   as "Priority 1" and so on.
5. Start the `partial-campus` scenario. Shortly after its buildings drop,
   one summary is read, without moving focus. Record whether it interrupts
   other speech (limitation 4).
6. Pause updates, start the `healthy` scenario, and check that nothing is
   read until you resume.
7. Start the `source-down` scenario. Record whether "Reconnecting…" is read
   without moving focus to the status bar (limitation 4). On the Status
   page, the failing source's devices read Unknown, never Offline.
8. Declare an incident from the Status page. Record whether the incident
   banner is read.
9. In Settings, turn **Announce changes** off and repeat step 5. Nothing is
   read.
10. Read a data table (Buildings by impact on the Status page). Record
    how cells and column names are read (limitation 3). Sort it and check
    "Sorted by …" is read.
11. Copy a run sheet: "Copied to clipboard" is read.
12. Type in the Rooms & devices search. After a pause, "*n* rooms shown"
    is read once.
13. Forms: in the setup wizard and the subnet dialog, every field reads its
    label. Make a mistake: the error is read when it appears.
14. States: switches, checkboxes, segmented buttons, the text size slider
    ("Text size, 150 percent") and "Why this order" (expanded or collapsed)
    read their state or value.
15. Map: the map area reads its summary and its keyboard hint. The building
    list gives every building's counts. Each building can be activated.
16. Outside demo mode (see [Preparation](#preparation)), make a source
    fail and then answer again. Windows shows a notification each time.
    Record whether NVDA reads it.
17. Building outline: in the setup wizard's Buildings step, edit a
    building and draw its outline with the corner list only. Choose **Add
    corner** and type each corner's latitude and longitude; every field
    reads its label. With only 2 corners, choose **Save**: the outline
    problem is read and shown next to the list. Remove a corner: the
    removal is read and focus moves to the next corner, else the previous
    one, else **Add corner**. Finish with at least 3 corners and save.

### Narrator

Repeat NVDA steps 2 to 17 with Narrator (Windows+Ctrl+Enter). Use Caps
Lock+F6 or H for headings, and scan mode (Caps Lock+Space) for reading.

### 200% text

1. In Settings > Display and accessibility, set **Text size** to 200%.
2. In an 800 x 600 window and a maximised window, check every page,
   dialog and wizard step: no clipped or overlapping text and no lost
   content. Only data tables may scroll sideways.
3. Set the app back to 100%. Set Windows Settings > Accessibility > Text
   size to 200%. Repeat step 2. Record whether the Windows setting reaches
   the app.
4. Set the app's **Text size** to 200% as well (300% in all) and repeat
   step 2. Record what happens (limitation 7).
5. Narrow the window as far as it goes. Record the smallest size. If your
   display scaling leaves a screen smaller than 800 x 600, record what
   happens there (limitation 7).

### Windows high contrast

1. In the app, turn on **High contrast** with the Light and then the Dark
   theme. Check text, chip borders, field borders and focus rings on every
   page.
2. Turn the app's option off. Turn on each Windows contrast theme (Aquatic,
   Desert, Dusk, Night sky). Record that the app switches to its own
   high-contrast theme and whether anything becomes hard to see
   (limitation 8).
3. On the Map page, check that building outlines and labels stay visible
   over the map tiles.

### Reduced motion

1. In the app, turn on **Reduce motion**. Change pages, change the theme,
   open and close a dialog and expand "Why this order". Each change is
   instant.
2. In the setup wizard's Buildings step, import buildings from
   OpenStreetMap. While it reads, the spinner is a still hourglass icon.
3. Turn the app's option off. Turn Windows Animation effects off, then
   switch back to the app. Repeat step 1: each change is instant
   (limitation 5).
4. Check that nothing anywhere flashes more than 3 times per second.

### Magnifier

1. At 200% to 400%, Tab through each page. Magnifier follows focus and the
   focus ring is visible.

### Inspection tools

1. With Accessibility Insights for Windows, inspect each page: names,
   control types, states and values, the window title, and how headings
   and tables are exposed. Record anything with no name or the wrong
   control type.

### Checklist

- [ ] Every control can be reached and operated by keyboard; no traps
- [ ] Focus is visible everywhere (note weak indicators)
- [ ] Pause updates is the first control after the freshness status
- [ ] Choosing a page moves focus to its heading
- [ ] Headings can be found with screen reader heading navigation (record result)
- [ ] Tables are readable with a screen reader (record how)
- [ ] Every state is shown in words, not colour alone
- [ ] The map's building list gives the same information and actions as the map
- [ ] Text and controls meet contrast in light, dark and high-contrast themes
- [ ] 200% text: no loss of content (in-app setting and Windows setting)
- [ ] Reduce motion removes all animation (app setting; Windows setting recorded)
- [ ] Changes are announced as batched summaries, and not while paused
- [ ] Freshness and incident banner changes: spoken or not (record result)
- [ ] Pause updates freezes every page
- [ ] Errors are described in text and announced, without secrets
- [ ] Every target is at least 24 x 24 px (app goal: 48 x 48)
- [ ] Window title recorded for each page
- [ ] Tray menu operable by keyboard (record result)
- [ ] Notifications read by the screen reader (record result)
- [ ] NVDA, Narrator and (optionally) JAWS results recorded

## Reporting accessibility problems

Please open an issue in the repository's **Issues** tab and start its title
with "Accessibility:". Include:

- the page and control involved;
- the Windows version and the app version;
- the assistive technology and its version, if any;
- what you expected and what happened.

Don't include passwords, API tokens, hostnames or schedule data from your
campus. If you cannot use GitHub, ask your campus AV or IT accessibility
coordinator to pass the report on. We treat accessibility barriers as
defects and fix them with the same priority as functional bugs.

## Rules for contributors

Every new screen follows these rules, and the tests in `app/test/ui/` check
most of them:

1. Start the page with `ScreenBody` (one level 1 `Heading`), and title each
   section with a level 2 heading or a `SectionCard`.
2. Show states with `StatusChip` and its named constructors, never colour
   alone, and never a new word for an existing state.
3. Give every map view a text equivalent, and use `MapLegend` for the
   legend and `BuildingMarker` (`lib/ui/map/map_markers.dart`) for markers.
4. Time every animation through `Motion.of(context)`, and replace spinners
   with a still icon when motion is reduced.
5. Announce live changes through `Announcer.maybeOf(context)?.announce(...)`,
   and the results of the commander's own actions through
   `Announcer.announceNow`. Don't rely on `liveRegion` alone: Flutter on
   Windows may not pass it to screen readers.
6. Show errors next to their field, move focus to the first field to fix,
   and use `ErrorPanel`, which removes secrets, for errors without a field.
7. When the focused control goes away, move focus to the nearest heading or
   action.
8. Ask before closing an incident or deleting data with
   `showConfirmDialog`.
9. Give progress bars a `semanticsValue` that is a whole number from 0 to
   100, with the words in visible text beside it.
10. Add the new page to an accessibility test at both window sizes, both
    text sizes and in every theme, with the contrast and target guidelines
    and an overflow check.

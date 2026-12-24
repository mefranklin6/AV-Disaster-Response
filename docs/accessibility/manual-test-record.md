# Accessibility manual test record

Copy this file for each build you test, fill it in while you follow the
[manual test procedure](../../ACCESSIBILITY.md#manual-test-procedure), and
keep it with the ACR you publish. Record each result as **Pass**, **Fail**
(with notes) or **N/A**.

Don't record passwords, tokens, hostnames or schedule data from your
campus. Test in demo mode against the mock servers. Demo mode has no tray
icon or Windows notifications, so test the tray and notification rows
outside demo mode, as the procedure's Preparation describes.

## Test setup

| Item | Value |
| --- | --- |
| App version and build | |
| Build type | Release / Debug |
| Windows version and build | |
| Display scaling and resolution | |
| NVDA version | |
| Narrator (Windows build) | |
| JAWS version (optional) | |
| Accessibility Insights version | |
| Mock server scenario | |
| Tester | |
| Date | |

## Results by procedure

| Procedure | Step | Result | Notes |
| --- | --- | --- | --- |
| Keyboard only | 1. Tab order: rail, Pause updates, page | | |
| Keyboard only | 2. Every control reachable and operable | | |
| Keyboard only | 3. Focus always visible | | |
| Keyboard only | 4. Choosing a page focuses its heading | | |
| Keyboard only | 5. Table sorting with Enter | | |
| Keyboard only | 6. Map keys, zoom buttons, building list | | |
| Keyboard only | 7. Rooms detail Back returns focus to the row | | |
| Keyboard only | 8. Incident flow keeps focus in the page | | |
| Keyboard only | 9. Dialogs: first focus, Escape, focus return | | |
| Keyboard only | 10. Setup wizard by keyboard, shop by crosshair; error focus | | |
| Keyboard only | 11. Tray menu from the keyboard | | |
| Keyboard only | 12. No keyboard traps | | |
| NVDA | 1. Browse mode available, or object navigation used | | |
| NVDA | 2. Rail pages read with selected state | | |
| NVDA | 3. Headings found with H and Insert+F7; levels read | | |
| NVDA | 4. Status chips and priorities read as words | | |
| NVDA | 5. Change summary read once, without moving focus; interrupts? | | |
| NVDA | 6. Nothing read while paused | | |
| NVDA | 7. "Reconnecting…" read; failing source's devices read Unknown | | |
| NVDA | 8. Incident banner read | | |
| NVDA | 9. Announce changes off: nothing read | | |
| NVDA | 10. Tables: how cells and column names are read | | |
| NVDA | 11. "Copied to clipboard" read | | |
| NVDA | 12. Search result count read once | | |
| NVDA | 13. Field labels and errors read | | |
| NVDA | 14. Control states and values read | | |
| NVDA | 15. Map summary, hint and building list | | |
| NVDA | 16. Windows notification read | | |
| NVDA | 17. Building outline from the corner list only: Add corner, typed coordinates, outline problem, Remove corner and the focus that follows, Save | | |
| Narrator | 2 to 17 as for NVDA (note differences) | | |
| 200% text | In-app 200%, 800 x 600 and maximised | | |
| 200% text | Windows text size 200% reaches the app | | |
| 200% text | In-app 200% times Windows 200% (300%) | | |
| 200% text | Smallest window size (and below 800 x 600, if your screen allows) | | |
| High contrast | App high contrast, light and dark | | |
| High contrast | Each Windows contrast theme | | |
| High contrast | Map outlines and labels over tiles | | |
| Reduced motion | App Reduce motion: changes are instant | | |
| Reduced motion | Spinner replaced by a still icon | | |
| Reduced motion | Windows Animation effects off reaches the app | | |
| Reduced motion | Nothing flashes | | |
| Magnifier | Focus followed, focus ring visible | | |
| Inspection | Names, control types, states, title, headings, tables | | |

## Results by page

Note anything page-specific that the procedures above did not capture.

| Page or screen | Keyboard | NVDA | Narrator | 200% text | High contrast | Notes |
| --- | --- | --- | --- | --- | --- | --- |
| Startup and error screens | | | | | | |
| Setup wizard | | | | | | |
| Status | | | | | | |
| Map | | | | | | |
| Rooms & devices | | | | | | |
| Network | | | | | | |
| Incident | | | | | | |
| History | | | | | | |
| Settings | | | | | | |
| Tray and notifications | | | | | | |

## Changes to the ACR

List each WCAG criterion whose conformance level or remarks in
`ACCESSIBILITY.md` should change because of these results.

| Criterion | Current level | New level | Reason |
| --- | --- | --- | --- |
| | | | |

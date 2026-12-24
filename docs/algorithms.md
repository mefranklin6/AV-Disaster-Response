# Algorithms

How AV-Disaster-Response ranks rooms, splits the work across technicians and drafts messages. All of it is pure Dart in `packages/adr_core`, runs offline and gives the same answer for the same input.

## Room priority

The priority engine ranks every affected room from today's schedule. The defaults follow these rules:

| Priority | Rule | Deadline given to the planner |
| --- | --- | --- |
| P1 | In session, with more than 15 minutes left | End of the class |
| P2 | In session, otherwise | End of the class |
| P3 | Next class starts within 60 minutes | Start of the class |
| P4 | Next class starts later today | None |
| P5 | Nothing left today | None |

It also applies the following:

1. A room the commander pinned keeps the pinned priority.
2. A room with no schedule data, while no schedule source is usable, is Unknown. It plans as the "unknown schedule" level (P5 by default).
3. When bookings overlap, the most urgent one wins.
4. "Today" is the campus's local day. A class that runs past midnight is in session on both sides of it.
5. Priorities change as the clock moves. The app recomputes at the next moment a room's level would change.

Only room, start, end, event type and headcount reach the engine. Person names are dropped when a schedule is read.

### Priority settings

| Setting | Default | What it does |
| --- | --- | --- |
| `inSessionRemainingMinutes` | 15 | Minutes left in a class that still make it P1 |
| `startsWithinMinutes` | 60 | How soon a class must start to make the room P3 |
| `unknownSchedulePriority` | 5 | The level a room with no schedule data counts as |
| `useHeadcount` | off | Raises a room's weight with the expected headcount |
| `plannerWeights` | 100, 40, 20, 5, 1 | How much the planner values each level, P1 to P5 |
| Room weight | 1.0 | Per-room multiplier, for large halls or testing rooms |

A room's planner weight is its level's weight times its room weight, times the headcount factor when that is on.

## Dispatch planner

The planner splits the affected rooms across the available technicians. One commander drives the response; the plan is a suggestion they can change at any time.

### Inputs

- Affected rooms, each with a priority, a planner weight, an optional deadline, service minutes and a work state.
- Available technicians, each with a start point and, during an incident, the building they last reported from.
- Building locations, travel settings and dispatch settings.
- The previous plan, when replanning.

Done and blocked rooms are left out. A room in progress stays first on its technician's run. A room listed twice is planned once, keeping the entry furthest along (in progress, then assigned, then pending), and the plan says how many entries it ignored.

### Travel model

Walking time works offline, with no routing service:

1. **Between buildings:** straight-line distance between entrances (or footprint centres), times the detour factor, divided by the walking speed. A measured pair override wins over the estimate.
2. **Same building:** zero minutes.
3. **Inside a building:** a fixed number of minutes between consecutive rooms. Rooms are visited low to high by room number (`B12`, `101`, `124`, `124A`, `210`).
4. **No location:** a building with no entrance or outline takes 10 minutes from anywhere, and its stop says so. The same 10 minutes stand in for any walk that cannot be measured, such as from an invalid start point or with a walking speed of zero. Negative pair overrides are ignored.

| Setting | Default |
| --- | --- |
| `walkingSpeedMps` | 1.3 m/s |
| `detourFactor` | 1.3 |
| `perRoomMinutes` | 2 |
| `pairOverrides` | none |

### Objective

The planner minimizes one number, in weighted minutes. For each room it adds:

- **Lateness:** weight times minutes past the deadline. A room with no deadline counts every minute until arrival instead, so high-weight rooms are still reached early.
- **Early arrival:** for rooms with a deadline, half their weight times minutes until arrival. Among rooms that will all be reached in time, the higher-priority ones still come first. With the default weights, a minute of waiting costs 50, 20, 10, 5 and 1 for P1 to P5.
- **Stickiness:** when replanning, weight times `stickinessMinutes` for a room given to a different technician than before.

It also adds `travelWeight` times the total walking minutes, so that between equal plans the shorter walk wins.

Every plan reports each term separately, along with how many rooms are expected after their deadline.

### How a plan is built

It performs the following:

1. Groups the rooms into building visits. Each technician visits a building at most once.
2. Places the work tier by tier, P1 first, by regret insertion: the visit that would lose the most by not getting its best technician is placed first, at the cheapest spot on that technician's run.
3. Before each tier, pulls rooms of that tier into a building a technician already visits for higher-priority rooms ("while you're there"), as long as they add no more than `whileThereMaxExtraMinutes` to that run.
4. Improves the plan with local search. It moves a visit to another place or technician, swaps two visits, reverses part of a run (2-opt), and moves rooms between technicians who are in the same building.
5. Builds the run sheets and a short "Why this order" note for each stop.

### Splitting a large building

A building visit with four or more rooms may be split across technicians. The split is kept only when it lowers the objective by at least 10 weighted minutes, so small buildings stay with one person.

### Replanning

The commander replans after marking rooms done, blocked or in progress, or after adding or removing technicians. On replan:

- Each technician starts from the building they last reported from.
- Rooms in progress stay first with the technician working them.
- Moving a room to someone else costs `stickinessMinutes` of that room's weight. A small gain does not reshuffle everyone's run; a large one still does.
- "Someone else" is measured from the room's own work record when it is assigned or in progress, and from the previous plan otherwise. A room the commander reassigned by hand stays with its new technician.
- A room whose previous technician is no longer available moves freely.

### Determinism and time budget

The improvement phase stops after a fixed number of checked moves: `solverTimeBudgetMs` times 250. It never stops on a clock, so the same input always gives the same plan, on any PC. The input order of rooms does not matter either. 200 rooms and 8 technicians plan in well under a second.

| Setting | Default | What it does |
| --- | --- | --- |
| `travelWeight` | 0.1 | Weight on walking minutes |
| `solverTimeBudgetMs` | 200 | Sets the improvement step limit |
| `stickinessMinutes` | 5 | Cost of moving a room to another technician |
| `whileThereMaxExtraMinutes` | 10 | Most extra minutes "while you're there" rooms may add to one visit |

### Explanations

Each stop lists short facts for the expandable "Why this order" view:

- The rooms by priority, such as "Rooms here: 2 P1, 1 P4."
- The walk to get there.
- The earliest deadline and the expected arrival, and any room expected late.
- Why it comes before the next stop: higher priority, an earlier deadline, a shorter walk, or a lower weighted total.
- Rooms added while there, rooms shared with another technician, and rooms moved on replan.

The explanations state facts. They never guess at a cause.

### Run sheets

A run sheet is plain text for Teams or email. For each technician it lists numbered stops: building, rooms low to high with what is offline and class timing ("Class in session until 10:50", "Class starts 11:00"), and arrival times. It holds no instructor or organizer names.

### Limits

- The planner is a heuristic. Its plans are good, not proven best.
- Walking times are straight-line estimates. Add pair overrides for walks that are much longer than they look.
- Floors and stairs are not modelled; rooms in a building are a fixed time apart.
- Rooms in a building go low to high, so a "while you're there" room with a low number comes before a higher-priority room in the same visit. The extra-minutes limit caps that delay.

## Message templates

The commander sends drafts by copying them; the app sends nothing.

Templates use a small subset of Mustache:

- `{{name}}` prints a value.
- `{{#buildings}}...{{/buildings}}` repeats for each building, or shows a block when a flag is true or a number is not zero.
- `{{^hasBuildings}}...{{/hasBuildings}}` shows a block when the value is false, zero or empty.
- `{{! note }}` is a comment.

A section tag alone on its line removes that line. Nothing is escaped, since the output is plain text, but control characters are removed.

Templates can only use the placeholders of the impact summary: counts, times, building names and room labels. That list has no person fields. Validation reports unknown placeholders, unbalanced sections and malformed tags, with line numbers. An unknown placeholder renders as nothing.

The app ships three templates, which the commander can edit:

1. **Campus status update:** devices offline, rooms affected and restored, one line per building.
2. **Faculty notice:** affected rooms per building and what is working again.
3. **Leadership update:** incident state and duration, totals, and the five most affected buildings.

Buildings are ordered by affected rooms, then offline devices, then best priority, then name. Rooms in a building are listed by priority, then low to high by number. A building or room listed twice counts once, and a room listed as both affected and restored counts as affected.

## After-action report

An incident exports to Markdown and CSV, closed or still open. The report holds the timeline, each room's outcome, durations and counts. Free text is checked for secrets. Technician labels are replaced with "Technician 1", "Technician 2" and so on, including inside notes and timeline entries, unless the commander chooses to include them. The report can only hide labels it knows, so the app passes the roster and anyone removed during the incident as well. Entries at the same time keep their recorded order. CSV cells that a spreadsheet would run as a formula start with an apostrophe.

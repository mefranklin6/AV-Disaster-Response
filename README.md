# AV Disaster Response

A Windows desktop app for the person who leads a campus AV team through a mass outage.

When a power blip, a partial campus outage or a bad firmware push takes out hundreds of rooms at once, the app shows what is down and where. It ranks rooms by the class schedule, splits the work across your technicians by priority and walking distance, and drafts the messages you send.

One commander drives the response and talks to the team over Teams or radio. The app plans; people do the work.

It is free and open source under the MIT License.

## Current State

**Note that this is in a pre-alpha state!**

Development and testing is still ongoing, and you should not use this in production yet.

If you think this or something similar can be useful to your campus, you can open an issue to start a discussion and help shape the end product.

## What it does

It performs the following:

1. Reads the systems you already have and merges them into one device list.
2. Places each device in a room and each room in a building on a campus map.
3. Watches for outage patterns and suggests an incident. Nothing opens until you confirm.
4. Ranks affected rooms by what is in session now, what starts soon and what is free.
5. Splits the rooms across the technicians on duty, in a sensible walking order, and replans as rooms are fixed.
6. Gives each technician a plain-text run sheet to paste into Teams or email.
7. Drafts status updates for your team, faculty and leadership from templates you can edit.
8. Keeps a timeline and exports an after-action report when the incident is closed.

The app never sends messages, opens tickets or touches devices. You copy what it drafts and send it yourself.

## How it works

1. **Sources.** Each data source reports what it knows: devices, their state, or today's room bookings.
2. **One inventory.** The app matches devices across sources by MAC address, IP address and hostname, so one projector reported by three systems counts once.
3. **Map.** Room names from every source are matched to your buildings and rooms. Naming patterns and building aliases are settings, so `SCI 124`, `Science-124` and `sci124-proj1` all land in the same room.
4. **Detection.** The app watches for many devices going offline at once, a large share of one building going dark, or several buildings affected together. It suggests an incident and shows the facts.
5. **Priority.** Today's schedule ranks each affected room from P1 (class in session) to P5 (nothing left today).
6. **Dispatch.** The planner assigns rooms to technicians, highest priority first, and keeps each walk short. Each stop has a "Why this order" note.
7. **Messages.** Templates fill in counts, buildings and times. They never contain instructor or organizer names.

A source that fails or rejects its sign-in shows its devices as **Unknown**, never Offline. A broken monitoring system is not mistaken for a broken campus.

See [docs/algorithms.md](docs/algorithms.md) for the priority rules and the planner.

## Data sources in v1

| Source | What it gives | Test status |
| --- | --- | --- |
| Extron GlobalViewer Enterprise (GVE) | Rooms, devices, controllers and their live connection state | Available for live testing; live verification in progress |
| AV-System-Metrics v2 | Room presence and device state, with live updates | Available for live testing; live verification in progress |
| NetDisco | MAC addresses, switch ports and DNS names for the AV network | Built from vendor docs; tested against mock servers only |
| Astra Schedule 8 | Today's room bookings | Built from vendor docs; tested against mock servers only |
| Ping and subnet scan | Devices no other source knows, from a saved network baseline | Tested on a developer PC against loopback and fakes; not yet run on a live campus subnet |
| CSV or ICS schedule file | Today's room bookings from an export | Fully testable with files |

During development, only Extron GVE and AV-System-Metrics are available for live testing. Their live checks, such as the [GVE live-verify checklist](docs/data-sources.md#live-verify-checklist), are still being run and recorded. If you run NetDisco or Astra Schedule 8 and can test against them, please open an issue. See [docs/data-sources.md](docs/data-sources.md) for setup and least-privilege accounts.

### Planned sources

- Crestron XiO Cloud
- Q-SYS Reflect
- 25Live (CSV exports from 25Live already work through the schedule file source)

### Roadmap

- PDU control, to power-cycle equipment from the app. v1 is strictly read-only.
- macOS and Linux builds. Windows-specific code already sits behind small interfaces.

## Privacy and security

- **Read-only.** The app only reads from your systems. The one exception is managing its own session: it signs in, and signs out where that only ends its own session. Destructive requests are blocked in code for every source.
- **Local only.** Everything stays on the commander's PC. There is no server and no cloud service. Besides your own systems, the app contacts only the OpenStreetMap tile server for the map (you can change or turn it off), the public Overpass service when you import buildings during setup, and the IEEE when you ask for the MAC vendor list.
- **Encrypted local data.** The local database is encrypted. Passwords, tokens and keys are kept in a separate secure storage file, encrypted with Windows DPAPI for the signed-in Windows user, and never appear in config files, logs or exports.
- **No person names.** Schedules keep only the room, start, end, event type and headcount. Instructor and organizer names are dropped when the schedule is read.
- **TLS always verified.** You can add a campus certificate authority or pin a certificate fingerprint. There is no option to ignore certificate errors.
- **No telemetry.** The app sends no usage data and never checks for updates.

For security reviewers, [docs/security/](docs/security/) holds the list of every outbound call, a data inventory, the data flow, a threat model and service-account guidance. For procurement reviews, [docs/itpr/](docs/itpr/README.md) collects the answers IT reviewers usually ask for. To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Accessibility

The app targets **WCAG 2.2 Level AA**.

- Every state is an icon plus a word, never colour alone.
- Every map view has a text equivalent: the building list and the run sheets.
- Live updates can be paused, and screen readers hear short batched summaries.
- Light, dark and high-contrast themes, and text sizes up to 200%.

Automated tests check every screen for contrast, tap targets, headings, keyboard order and focus, at 100% and 200% text, in every theme. The app has not yet been tested with a screen reader or checked by hand on a Windows build. See [ACCESSIBILITY.md](ACCESSIBILITY.md) for the details and known limitations, and [the manual test record](docs/accessibility/manual-test-record.md) for results by hand.

## Requirements

- Windows 10 or Windows 11, 64-bit (x64).
- A screen that fits an 800 x 600 window, the app's smallest size.
- Network access from the commander's PC to the data sources you use.
- Accounts for those sources. Read-only accounts are enough and recommended.

## Install

Download `AV-Disaster-Response-v<version>-windows-x64.zip` from the Releases page, unzip it, and run `av_disaster_response.exe`. Each release also has an SBOM, a third-party license report and `SHA256SUMS.txt` so you can check the download.

Release builds may be unsigned until the project has a code-signing certificate, so Windows SmartScreen may warn the first time you run the app. Check the download against `SHA256SUMS.txt` before you allow it.

The first run opens a setup wizard. See [docs/getting-started.md](docs/getting-started.md).

## Build from source

You need Flutter 3.50 (stable) and Visual Studio 2022 with the "Desktop development with C++" workload.

```sh
flutter pub get
cd app
flutter build windows --release
```

The app is in `app/build/windows/x64/runner/Release/`.

## Try the demo

Demo mode runs the app against fake vendor servers on your own PC, with a fictional campus called Tallowmere University. It keeps the campus, sources and incidents in memory and saves none of them. Apart from map tiles, and the OpenStreetMap and IEEE downloads if you start them, the app talks only to your own PC. You need a copy of this repository and the Dart SDK that comes with Flutter.

1. Start the mock servers and leave them running:

   ```powershell
   cd tools/mock_servers
   dart run mock_servers
   ```

   The fake servers lay out the fictional class schedule around the current time, so some rooms are in session.

2. In a second terminal, start the app in demo mode:

   ```powershell
   cd app
   flutter run -d windows --dart-entrypoint-args=--demo
   ```

   Or run a built app with `av_disaster_response.exe --demo`.

3. Stage an outage. For example, Science Hall loses power two minutes after this call:

   ```powershell
   Invoke-RestMethod -Method Post -Uri http://127.0.0.1:8700/_control/scenario -ContentType application/json -Body '{"name": "building-power"}'
   ```

`--demo-url=http://127.0.0.1:<port>` connects to mock servers on another port. Demo mode accepts loopback addresses only. See [tools/mock_servers/README.md](tools/mock_servers/README.md) for every scenario.

Screenshots from the demo campus will be added to this page. Until then, demo mode is the quickest way to see every screen.

## Documentation

- [Getting started](docs/getting-started.md): setup wizard, daily monitoring and running an incident.
- [Data sources](docs/data-sources.md): what each source reads, its settings and the account it needs.
- [Algorithms](docs/algorithms.md): room priority, the dispatch planner and message templates.
- [Accessibility](ACCESSIBILITY.md): WCAG 2.2 conformance and the manual test procedure.
- [Security policy](SECURITY.md) and [network calls](docs/security/network-calls.md).
- [Adding a source](docs/adding-a-source.md): for developers writing a new adapter.

## License

MIT. See [LICENSE](LICENSE).

# App core

Besides the screens in `ui/`, the app has four layers. Screens read the
state objects and never talk to services, the database or vendors directly.

| Folder | What it holds |
| --- | --- |
| `data/` | The encrypted local database and the `LocalStore` interface over it. |
| `secrets/` | Source passwords, keys and tokens in `flutter_secure_storage`: a DPAPI-encrypted file under the user profile, not Windows Credential Manager. |
| `services/` | Polling, fusion, detection, schedule, incidents, scans, setup, desktop. |
| `state/` | `ChangeNotifier`s for the screens and the `AppServices` composition root. |

All the domain logic (merging, matching, fusing, detection, priorities,
dispatch planning, messages) lives in `packages/adr_core`. Vendor access
lives in `packages/adr_sources` and `packages/adr_netscan`. This folder
wires them together.

## Start-up

`AppServices.open()` performs the following:

1. Takes a lock on `instance.lock`, so a second copy of the app refuses to
   start.
2. Reads the database key `adr.db.key` from secure storage, or creates one
   for a new database.
3. Opens `adr_local.db` in the app support directory with SQLite3 Multiple
   Ciphers (ChaCha20-Poly1305). The key is applied before anything else,
   the cipher is verified, and a plain or unreadable file is refused.
4. Loads the configuration, builds the services and the state objects.

`AppServices.start()` then starts monitoring, the schedule, incidents,
NetDisco enrichment and the tray, and deletes data past retention.

`main.dart` does not call these directly. It hands them to
`StartupController` (`ui/startup/`), which shows "Opening the app", opens
the real data or demo mode, starts the services and loads the display
preferences. It then shows the shell, or the setup wizard on the first run.
A failure gets a start-up screen with plain words and safe next steps.

## Data

* `LocalStore` stores each record as its adr_core JSON: configuration,
  devices, latest observations, fused statuses, source health, baseline
  versions, schedule entries per day, review decisions, incidents, plans,
  message templates and small preference groups.
* `EncryptedLocalStore` is the database; `MemoryLocalStore` backs tests and
  demo mode.
* Retention (`AppSettings.retention`) prunes closed incidents, old
  observations and old schedule days at start and every six hours.
* `deleteAllLocalData` removes the database, its side files, the MAC vendor
  lists, the database key and every `adr.*` secret.
* Migrations: `AppDatabase.schemaVersion` is 1. A schema change bumps it
  and adds a step to `onUpgrade`; a database from a newer app is refused.

## Secrets

`SecureSecretStore` is the only place secrets are read or written. Keys are
`adr.db.key` and `adr.source.<sourceId>`. With flutter_secure_storage 11 on
Windows, all values sit in one file, `flutter_secure_storage.dat`, in the
app support directory, encrypted with DPAPI for the signed-in Windows user.

A saved secret is sent only to the source it was entered for: changing a
source's address or kind, or importing a configuration that points it
elsewhere, clears the secret until it is entered again. `SourceRegistry`
also gives each adapter a resolver that answers only that source's own
`adr.source.<sourceId>` entry, so no configuration can send the database
key or another source's secret.

## Services

| Service | Job |
| --- | --- |
| `MonitorService` | Polls each device source on its own timer, never overlapping; merges, matches, fuses and runs detection. |
| `ScheduleService` | Reads today's bookings and keeps room priorities current; rolls over at midnight. |
| `IncidentService` | Suggestions, life cycle, technicians, room work, dispatch plans, run sheets, messages, after-action export. |
| `NetdiscoEnricher` | Asks NetDisco for the MACs of devices known only by IP. |
| `NetdiscoMacLookup` | NetDisco as a sweep's MAC lookup, for hosts that ARP cannot resolve. |
| `ScanService` | Subnet sweeps, baselines, saved sweep settings and ignored comparison rows, and the MAC vendor list. |
| `SetupService` | Campus, OpenStreetMap buildings, sources and their secrets, proposed rooms. |
| `DesktopIntegration` | Tray menu, close to tray, notifications, launch at login. |

A source that fails keeps its devices on the board as Unknown. Detection
never opens an incident by itself; the commander confirms a suggestion.

## State

| Class | Screen |
| --- | --- |
| `StatusState` | Status board and status bar (`ShellStatusModel`). |
| `ScheduleState` | Rooms and priorities. |
| `IncidentCommandState` | Incident screen and history. |
| `ScanState` | Network screen. |
| `SetupState` | Setup wizard and source settings. |
| `AppConfigState` | Settings, export and import. |
| `DesktopState` | Tray and notification options. |
| `UiPrefs` | Display and accessibility preferences. |

`StatusState.pause()` freezes what the board shows (WCAG 2.2.2) while
polling and detection carry on. `StatusState.pauseMonitoring()` stops
polling.

## Demo mode

`AppServices.openDemo()` connects to `tools/mock_servers` on
`http://127.0.0.1:8700` and reads its fictional campus. It refuses any
address that is not loopback, adds no ping source, refuses subnet sweeps,
keeps everything in memory and labels every source "(demo)".

`main.dart` opens demo mode for the `--demo` argument, or for
`--demo-url=http://127.0.0.1:<port>` (loopback only). The mock servers
must already be running (`cd tools/mock_servers` then
`dart run mock_servers`); release builds do not contain them.

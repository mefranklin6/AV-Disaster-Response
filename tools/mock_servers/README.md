# mock_servers

Fake vendor APIs and a scenario simulator for a fictional campus. Use them to develop, test and demo AV-Disaster-Response without touching a real system.

> **Never deploy this.** The mocks accept fake, published credentials, have an unauthenticated control API and exist only for development. The server binds to `127.0.0.1` and has no option to listen anywhere else.

## What it does

It performs the following:

1. Generates a fictional campus, **Tallowmere University**, from a seed: 12 buildings with outlines and entrances, about 130 rooms, about 540 AV devices and one day of class schedule.
2. Runs a simulation clock and a scripted scenario, so devices and sources go down and come back at known times.
3. Serves fake GVE, AV-System-Metrics, NetDisco and Astra Schedule 8 APIs from one server, each reporting its own partial view of the campus.
4. Exposes a control API to switch scenarios and move time.

Every name, person, course and address in the campus is invented. The same seed always gives the same campus.

## The fake campus

- **Buildings.** 12 buildings clustered within about 500 m of a made-up centre, each with its own `/24` AV subnet (`10.40.11.0/24` to `10.40.22.0/24`).
- **Hosts.** DNS names sit under `av.tallowmere.example`. NetDisco's core switch is `10.40.0.2`, with one access switch per building at `.2` of its subnet.
- **Rooms.** Numbered like real rooms: `101` to `350`, split rooms such as `235A`, and basement rooms such as `B05`.
- **Devices.** A control processor in every room, plus projectors or displays, switchers, DSPs and touch panels. Each has a stable MAC, IP, hostname, model and firmware.
- **Mixed naming, on purpose.** Each building spells rooms its own way in each source. GVE uses styles such as `SCI 124`, `Science-124` or `SCI124`. Hostnames look like `SCI-124-PROJ1`, `sci124-proj1` or `SCI124-PROJ-1`. Schedules print `Science Hall - 124`, `SCI 0124` or `Science Hall Room 124`, and AVSM uses `Science_Hall_124` or the control processor's hostname. Some sources use variant acronyms, such as `TAMR` or `TAM` for Tamarack Hall (`TAMK`).
- **Overlapping sources, on purpose.** Devices are known to different mixes of GVE, AVSM, NetDisco and ping, so de-duplication has work to do. Some are ping-only, some block ping, some lack reverse DNS and some have a stale IP in NetDisco.
- **Schedule.** At the start time, some rooms are in session, some start soon, some have classes later and some have nothing left. Events carry a fake instructor name so the app's privacy stripping can be tested.
- **Baseline.** A handful of devices are offline in every scenario, as on a real campus.

## Scenarios

Times are from the moment the scenario is selected.

| Scenario | What happens |
| --- | --- |
| `healthy` | A normal day. Only the baseline devices are offline. |
| `building-power` | Science Hall (`SCI`) loses power at +2 min. |
| `partial-campus` | Three buildings drop at +2 min, then Tamarack Hall's subnet at +5 min. |
| `firmware-brick` | Every `TLP-710` touch panel on firmware `2.4.1` goes offline at +2 min. |
| `source-down` | GVE answers 503 from +1 min, hangs then answers 504 from +10 min, recovers at +25 min. Devices stay fine. |
| `flapping` | 4 devices toggle every 90 s from +1 min for 30 min. |
| `staged-recovery` | Two buildings go dark at +1 min. Devices return over 20 min from +6 min; about 10% stay down. |

## Run it

From `tools/mock_servers`:

```powershell
dart run mock_servers
```

Options:

- `--port 8700`: port on `127.0.0.1` (`0` picks a free port).
- `--seed 42`: campus seed.
- `--scenario healthy`: starting scenario.
- `--clock real|manual`: `real` (the default) runs with the wall clock; `manual` moves only through the control API.
- `--start 2026-12-23T10:20:00`: simulated start time, local. The day's class schedule is laid out around it. The default is the current time with `--clock real` and `2026-12-23T10:20:00` with `--clock manual`.
- `--timeout-delay 30`: seconds a hung source holds each request before answering `504`.
- `--help`: list the options.

The server prints the base URL and fake credentials of each mock. Stop it with Ctrl+C.

## Demo the app

The app's demo mode reads the mocks on `http://127.0.0.1:8700`.

1. Start the mocks. With the real clock they start at the current time, so the schedule lines up with the app's clock:

   ```powershell
   dart run mock_servers
   ```

2. From `app/` in another terminal, run `flutter run -d windows --dart-entrypoint-args=--demo`, or run a built app with `av_disaster_response.exe --demo`.
3. Start a scenario through the control API:

   ```powershell
   Invoke-RestMethod -Method Post -Uri http://127.0.0.1:8700/_control/scenario -ContentType application/json -Body '{"name": "building-power"}'
   ```

For another port, pass `--port` here and `--demo-url=http://127.0.0.1:<port>` to the app. Demo mode accepts loopback addresses only. Release builds of the app don't contain the mocks.

## Endpoints

Each mock serves the endpoints its adapter calls, as described in `docs/dev/vendor-apis/`:

| Mock | Mounted at | Endpoints |
| --- | --- | --- |
| GVE | `/gve` | `POST /GVE/api/auth`; `GET /GVE/api/rooms`, `/devices`, `/controllers`, `/locations`, `/devices/model/{id}`, `/devices/manufacturer/{id}` |
| AV-System-Metrics | `/avsm` | `GET /health`, `/api/v1/info`, `/api/v1/status/clients`, `/api/v1/status/clients/{clientname}`, `/api/v1/status/attention`, `/api/v1/stream` (server-sent events) |
| NetDisco | `/netdisco` | `POST /login`, `GET /logout`, `GET /api/v1/search/device`, `/search/node`, `/object/device/{ip}` (with `/ports`, `/port/{port}` and `/nodes`), `/object/vlan/{vlan}/nodes`; the same under `/t/campus/` |
| Astra Schedule 8 | `/astra` | `POST ~api/logon` and `Logon.ashx`; `GET ~api/calendar/calendarList`, `~api/query/room`, `Logon.aspx` |

The mocks also reproduce the failure modes the adapters must handle:

- GVE: `401` on a bad password, sessions that expire after 30 minutes idle, and stale readings for devices behind an offline controller.
- AV-System-Metrics: `401` and `403` for a missing or wrong token, optional request and stream limits answered `429`, and a stream `reset`.
- NetDisco: `401` JSON, keys that expire after an hour, HTML without `Accept: application/json`, and `/logout` destroying the key.
- Astra: a `302` to `Logon.aspx` without a session, and fake person columns on every row that the adapter must drop.
- Every mock: `503` or a hang then `504` while a scenario takes its source down. Writes answer `405` where the vendor would refuse them.

## Fake credentials

| Mock | Base URL | Credentials |
| --- | --- | --- |
| GVE | `http://127.0.0.1:8700/gve` | user `mock-gve-user`, password `mock-gve-password` |
| AV-System-Metrics | `http://127.0.0.1:8700/avsm` | token `mock-token` |
| NetDisco | `http://127.0.0.1:8700/netdisco` | user `mock-netdisco-user`, password `mock-netdisco-password`, API key `mock-netdisco-api-key` |
| Astra Schedule 8 | `http://127.0.0.1:8700/astra` | user `mock-astra-user`, password `mock-astra-password` |

The CLI also prints a user name and password for AV-System-Metrics. The mock has no sign-in route, because the app uses a token only.

These values are public and fake. Never reuse them anywhere real.

## Control API

For development only.

- `GET /_control/state`: clock, scenario, source status and offline devices.
- `GET /_control/scenarios`: every scenario and its steps.
- `GET /_control/campus`: buildings, rooms and devices (no schedule). Demo mode reads this.
- `POST /_control/scenario` with `{"name": "building-power"}`: start a scenario now.
- `POST /_control/advance` with `{"seconds": 120}`: move simulated time forward (manual clock).
- `POST /_control/reset`: back to the start time and starting scenario.

## Use it in tests

```dart
final mocks = await startMockServers(scenario: 'building-power');
addTearDown(mocks.close);
mocks.sim.advance(const Duration(minutes: 3));
final gve = mocks.uriFor(const GveMockSource());
```

In tests the clock is manual, the start is the fixed `defaultSimStart` (2026-12-23 10:20) and the port is free-picked by default, so runs are repeatable. Pass `start:` for another time. `mocks.sim` answers `stateOf(device)` and `sourceAvailable(source)` for assertions.

`writeSampleCsv(sim, dir)` and `writeSampleIcs(sim, dir)` write the simulated day's schedule as a CSV export and an iCalendar file. Both carry a fake instructor name and event title on purpose, so tests can prove the import drops them.

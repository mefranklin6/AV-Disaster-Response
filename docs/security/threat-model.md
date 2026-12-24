# Threat model

This page describes what AV-Disaster-Response protects, from whom, and how. It covers v1: one incident commander running the Windows app on their own PC.

Read it with:

- [Network calls](network-calls.md): every outbound call.
- [Data flow](data-flow.md): where data comes from and goes.
- [Data inventory](data-inventory.md): every item stored on the PC.
- [Service accounts](service-accounts.md): the vendor accounts the app needs.

## System in one paragraph

The app runs as the signed-in Windows user. It reads device and schedule data from vendor systems (Extron GVE, AV-System-Metrics, NetDisco, Astra Schedule 8), local CSV or ICS files, and ICMP pings. It keeps its data in an encrypted SQLite database and its secrets in `flutter_secure_storage`, both in the user's app data folder. It shows the commander which rooms are down, ranks them by class schedule, splits the work across technicians and drafts messages. It sends nothing to people or to any service on its own.

## Assets

| Asset | Why it matters |
| --- | --- |
| Vendor credentials: GVE password, AVSM token, NetDisco API key or password, Astra password | They open systems that hold the campus AV inventory and schedule. Some may be directory accounts. |
| The database key | It opens the local database. |
| Device inventory: names, IPs, MACs, hostnames, models, rooms, switch ports | A map of the AV network, useful for reconnaissance. |
| Network baselines | IPs, MACs, hostnames and vendors of every host that answered a sweep. |
| Schedule data | Room bookings with times and headcounts. No person names. |
| Incident records, plans, run sheets, technician labels, room notes | Operational records of an outage. Technician labels may be first names. |
| Vendor system integrity | The app must never change inventory, devices, schedules or configuration. |
| Availability during an outage | The app is used when things are already broken. |

## Actors

| Actor | Capability |
| --- | --- |
| Incident commander | Signed-in Windows user. Trusted. Configures sources and starts sweeps. |
| Another user on the same PC | Has their own Windows account; no access to the commander's profile. |
| Malware or a person running as the commander's Windows user | Full access to everything the commander can read. Out of scope (see below). |
| A thief with the PC or its disk | Offline access to files. |
| A network attacker | Can watch or change traffic between the PC and vendor servers or public services. |
| A compromised or hostile vendor server | Can send any response to the app. |
| Someone who supplies a file | A schedule CSV or ICS, a configuration file to import, or an IEEE vendor list. |
| A compromised dependency or build pipeline | Can change the code that ships. |

## Trust boundaries

1. **App and Windows user profile.** Everything in the app data folder is trusted only as far as the user account is.
2. **App and vendor servers.** Responses are untrusted input. Requests pass through `ReadOnlyHttpClient`.
3. **App and public services.** OpenStreetMap tiles, the Overpass API and the IEEE site. Responses are untrusted input. No credentials cross this boundary.
4. **App and the local network.** ICMP, ARP and DNS replies are untrusted input.
5. **App and files.** Schedule files, imported configuration files and vendor lists are untrusted input.
6. **Source code and release.** Dependencies, CI and the release workflow.

## Threats and mitigations

### Credential theft

| Threat | Mitigation | Source in code |
| --- | --- | --- |
| Secrets read from config, logs, exports or error messages | Secrets are stored only in `flutter_secure_storage`. `SourceConfig` holds a reference (`secretRef`), and option keys that look secret are dropped. Error messages pass through `Redaction.redactText`. Secret store errors use fixed messages. | `app/lib/secrets/secure_secret_store.dart`, `packages/adr_core/lib/src/model/source.dart`, `packages/adr_core/lib/src/model/redaction.dart` |
| Secrets read from disk by another user or on another PC | The secrets file (`flutter_secure_storage.dat`) is encrypted with DPAPI for the signed-in Windows user. | `app/lib/secrets/secure_secret_store.dart` |
| A saved secret sent to the wrong server | Each adapter gets a resolver that answers only its own `adr.source.<id>` entry. Changing a source's address or kind, or importing a configuration that does, clears its secret until it is entered again. | `app/lib/services/source_registry.dart`, `app/lib/services/setup_service.dart`, `app/lib/state/app_config_state.dart` |
| Credentials leak through a redirect | `ReadOnlyHttpClient` drops `Authorization`, cookies and API-key headers on a hop to another server. GVE and NetDisco do not follow redirects at all; Astra follows a sign-in redirect only on the same server. | `packages/adr_sources/lib/src/http/read_only_http_client.dart` |
| Credentials in URLs | URLs with user info are refused. Tile addresses with key-like parameters are refused. | `read_only_http_client.dart`, `app/lib/ui/map/tile_settings.dart` |
| Account lockout from repeated failed sign-ins | GVE waits 15 minutes and Astra 30 minutes before resending a rejected password. | `gve_source.dart`, `astra_api.dart` |

Residual risk: any program running as the commander's Windows user can call DPAPI and read the secrets file, as it could read Windows Credential Manager. Use a dedicated, least-privilege account for each source ([Service accounts](service-accounts.md)) so a stolen credential reads only what ADR reads.

### Tampered or stolen local database

| Threat | Mitigation | Source in code |
| --- | --- | --- |
| Reading the database file offline | SQLite3 Multiple Ciphers with ChaCha20-Poly1305 and a random 256-bit key held in secure storage. The cipher is pinned. | `app/lib/data/database_key.dart` |
| A plain or tampered database is loaded | The key is applied before any other statement. The app checks that the cipher is active and that the key opens the file, and refuses a plain or unreadable file. ChaCha20-Poly1305 authenticates each page, so an edited page fails to read. | `database_key.dart` |
| The app silently loads a SQLite library without encryption | `sqlite3mc_version()` and `PRAGMA cipher` must answer, or the app refuses to store data. | `database_key.dart` |
| A database from a newer app version | Refused. | `app/lib/data/database/app_database.dart` |

Residual risk: as for secrets, a program running as the commander can read the key and the database.

### Writes to vendor systems

| Threat | Mitigation | Source in code |
| --- | --- | --- |
| The app changes inventory, devices or schedules | `ReadOnlyHttpClient` allows only `GET` and `HEAD`, plus an exact allow-list of sign-in endpoints per adapter. | `read_only_http_client.dart` |
| A `GET` that changes state | Per-adapter deny-lists: NetDisco `/logout` on the polling client, AVSM `/auth/*`, the Astra Entity API. A built-in deny-list for every source refuses paths that name `delete`, `reboot`, `shutdown`, `poweroff`, `factoryreset` and similar. | `read_only_http_client.dart`, `netdisco_source.dart`, `avsm_source.dart`, `astra_api.dart` |
| Method-override tricks | `X-HTTP-Method-Override` and similar headers and the `_method` parameter are refused. | `read_only_http_client.dart` |
| Revoking a credential the user supplied | NetDisco signs out only in login mode, only for the key this session obtained, and not when NetDisco marks it permanent. | `netdisco_source.dart` |

Residual risk: Astra's API does not limit calls by user permissions, so an Astra account can write through the API if a client asks. The app never asks; the deny-list is a second line of defence.

### TLS man-in-the-middle

| Threat | Mitigation | Source in code |
| --- | --- | --- |
| Interception of vendor traffic | TLS is always verified against the Windows trust store. A campus CA or a pinned SHA-256 certificate fingerprint can be added per source. There is no option to ignore certificate errors. | `packages/adr_sources/lib/src/tls/tls_trust.dart` |
| Downgrade to plain HTTP | Plain `http` is refused, except to loopback in demo mode. | `read_only_http_client.dart`, `app/lib/state/demo_mode.dart` |
| Redirect off HTTPS for a public download | The IEEE download and map tile requests do not follow redirects. Overpass goes through `ReadOnlyHttpClient`, which checks each hop. | `oui_downloader.dart`, `cached_tile_provider.dart`, `overpass_client.dart` |

### Malicious input files and responses

| Threat | Mitigation | Source in code |
| --- | --- | --- |
| A schedule file that carries names into the app | Only mapped CSV columns and a fixed list of ICS properties are read. `SUMMARY`, `DESCRIPTION`, `ORGANIZER`, `ATTENDEE`, `CONTACT` and `X-` properties are never read. Long event types are dropped, not shortened. Parse errors never quote file content. | `packages/adr_sources/lib/src/schedule_files/` |
| A schedule file that exhausts memory or CPU | The setup preview and every poll refuse files over 20 MB before reading them. ICS recurrence expansion stops after 200,000 steps. | `schedule_file_source.dart`, `app/lib/ui/screens/setup_wizard/steps/csv_mapping.dart`, `ics_schedule.dart` |
| An exported CSV that runs formulas in a spreadsheet | Cells that start with `=`, `+`, `-`, `@`, tab or carriage return get a leading apostrophe. | `packages/adr_core/lib/src/comms/after_action_report.dart` |
| An imported configuration that points a secret elsewhere | Secrets of sources whose address or kind changed are cleared. | `app/lib/state/app_config_state.dart` |
| A hostile vendor or public server sends huge or malformed replies | Per-request timeouts, JSON checks, and limits on pages and requests per poll. Redirect bodies are discarded unread. Vendor lists over 32 MB are refused. A tile that is not an image is never cached. | adapters, `oui_downloader.dart`, `cached_tile_provider.dart` |
| A planted `ping.exe` | The fallback pinger runs `PING.EXE` from the Windows system folder by full path. | `process_pinger.dart` |
| Path tricks from vendor data | NetDisco switch and port values are checked before they become a URL path. | `netdisco_source.dart` |

### PII leakage

| Threat | Mitigation | Source in code |
| --- | --- | --- |
| Instructor or organizer names stored | Dropped at parse time. `ScheduleEntry` holds only source, location, room, start, end, event type and headcount. The Astra query never asks for person fields, and the adapter refuses to start if one is added. | `packages/adr_core/lib/src/model/schedule.dart`, `astra_api.dart` |
| Names in messages, logs or exports | Message templates have fields for rooms, buildings, times and counts only. Run sheets and the after-action report also show technician labels, which the commander chooses; the code docs ask for call signs such as "Tech 1". | `packages/adr_core/lib/src/comms/`, `packages/adr_core/lib/src/model/technician.dart` |
| A Windows user name in error messages | Schedule file errors never include the file path. | `schedule_file_source.dart` |

Residual risk: drafted messages are copied to the Windows clipboard, which Windows clipboard history or cloud clipboard may keep. Desktop notifications hold only source names and counts.

### Supply chain

| Threat | Mitigation | Source in code |
| --- | --- | --- |
| A dependency with a bad license | `tool/check_licenses.dart` fails CI and release builds on GPL, LGPL, AGPL or unknown licenses. MPL-2.0 passes with a review note. | `tool/check_licenses.dart`, `.github/workflows/ci.yml`, `.github/workflows/release.yml` |
| A dependency with a known vulnerability | OSV-Scanner on `pubspec.lock` weekly, on pushes and on pull requests. Dependency review blocks pull requests that add a moderate or worse vulnerability. Dependabot proposes updates weekly. | `.github/workflows/security.yml`, `.github/dependabot.yml` |
| A changed GitHub Action | Every action is pinned by commit SHA. The workflow token is read-only or has no permissions by default; only the jobs that publish a release or upload scan results get write access. | `.github/workflows/` |
| A changed `avsm_client` | Pinned to a commit. | `packages/adr_sources/pubspec.yaml` |
| A tampered release download | Each release ships a CycloneDX SBOM and `SHA256SUMS.txt`, verified in the publish job. Executables are code-signed when signing secrets are set up; otherwise the release is unsigned. | `.github/workflows/release.yml`, `tool/sbom.dart` |

Residual risk: releases are unsigned until the project has a code-signing certificate. Check the SHA-256 sums before you deploy.

### IDS alarms and network disruption from sweeps

| Threat | Mitigation | Source in code |
| --- | --- | --- |
| A sweep trips intrusion detection or alarms the security team | Sweeps run only when the commander starts one, after confirming sign-off from the network and security team. The confirmation is saved with its date. | `app/lib/ui/screens/network/scan_warning_section.dart` |
| A sweep floods a network | At most 50 echo requests a second and 32 in flight by default. Subnets shorter than /16 are refused; sweeps over a /20 need a second confirmation. | `packages/adr_netscan/lib/src/sweep/` |
| Ping monitoring adds steady traffic | Only baseline hosts no other source covers are pinged, at the same rate limits, every 5 minutes by default. | `packages/adr_netscan/lib/src/source/ping_source.dart` |
| A vendor API is overloaded during an outage | Requests run one at a time (GVE, Astra) or under a small cap (AVSM 3, NetDisco 2). Polls never overlap. | adapters, `app/lib/services/monitor_service.dart` |

### Wrong status during an outage

| Threat | Mitigation |
| --- | --- |
| A source that is down or rejects sign-in makes rooms look offline | Its devices show as Unknown, never Offline. |
| This PC's own network is down | Ping monitoring checks the gateway first and reports Unknown when the PC is cut off. |
| Detection opens incidents by itself | It only suggests; the commander confirms. |

Source in code: `packages/adr_core/lib/src/fusion/`, `packages/adr_netscan/lib/src/source/ping_source.dart`, `packages/adr_core/lib/src/detection/`, `app/lib/services/incident_service.dart`.

## Out of scope

- Malware or an attacker running as the commander's Windows user. They can read the secrets file, the database key and the screen. Protect the PC with the campus endpoint controls.
- Flaws in the vendor systems themselves.
- `tools/mock_servers`, which is a development tool and never shipped.
- PDU control and any other write action. These are roadmap items and not in v1.

## Depends on the deploying campus

- Full-disk encryption, endpoint protection and screen lock on the commander's PC.
- Whether the user profile roams. The app data folder is under `%APPDATA%` (the roaming profile), so on a domain with roaming profiles or folder redirection the database, the secrets file and the tile cache are copied to a file server.
- Account policies on each vendor system ([Service accounts](service-accounts.md)).
- Network-team sign-off for sweeps.

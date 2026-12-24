# CLAUDE.md

AV-Disaster-Response is an MIT-licensed Windows desktop app (Flutter) for one campus AV incident commander during a mass outage. It fuses read-only data sources (Extron GVE, AV-System-Metrics, NetDisco, ping sweeps, Astra Schedule 8, CSV/ICS schedule files) into one device inventory. It maps devices to rooms and buildings, detects incidents, ranks rooms by class schedule, splits the work across technicians, and drafts messages for the commander to send. All logic lives in pure-Dart packages; the app is a thin UI over them.

## Layout

| Path | What it is |
| --- | --- |
| `pubspec.yaml` | Pub workspace root. One `pubspec.lock` for everything. |
| `app/` | Flutter Windows app (provider + ChangeNotifier). |
| `packages/adr_core/` | Models, room matching, dedupe, status fusion, incident detection, priority engine, dispatch planner, message templates. Pure Dart. |
| `packages/adr_sources/` | One adapter per data source, implementing adr_core's `DeviceSource` or `ScheduleSource`; `ReadOnlyHttpClient`, `TlsTrust`. Uses `avsm_client` (git dependency from AV-System-Metrics). |
| `packages/adr_netscan/` | Ping sweeps and the ping monitoring source, reverse DNS, local ARP (IP Helper API through FFI), IEEE OUI lookup and download (`fetch_oui`). |
| `tools/mock_servers/` | Fake vendor APIs and outage scenarios for a fictional campus. Dev only, never shipped. |
| `tools/oui/` | How to download the IEEE vendor lists. Nothing is bundled. |
| `tool/` | Repo scripts: `check_licenses.dart`, `sbom.dart` (shared code in `tool/src/`). |
| `.github/` | CI, security scan, release and Dependabot config. Actions pinned by SHA. |
| `docs/` | User guides (`getting-started.md`, `data-sources.md`), `algorithms.md`, vendor API notes (`dev/`), security docs (`security/`), procurement answers (`itpr/`), the accessibility test record (`accessibility/`). |

## Commands

Run from the repository root unless noted.

```sh
flutter pub get                                  # resolve the whole workspace (root only)
flutter analyze                                  # analyze every package
dart format packages tools app/lib app/test tool # format
cd packages/adr_core && dart test                # same for adr_sources, adr_netscan, tools/mock_servers
cd app && flutter test                           # widget, accessibility and contrast tests
cd app && flutter test integration_test -d windows  # real Windows build: demo flow, caption, minimum size
dart test tool/test                              # tests for the repo scripts
cd tools/mock_servers && dart run mock_servers   # start the fake APIs (see its README)
dart run tool/check_licenses.dart                # dependency license policy (CI gate)
dart run tool/sbom.dart -o sbom.cdx.json         # CycloneDX SBOM
cd app && flutter build windows --release        # Windows build
cd app && dart run build_runner build            # regenerate the drift database code
cd packages/adr_netscan && dart run adr_netscan:fetch_oui <folder>  # download the IEEE vendor lists
```

## Rules

These are non-negotiable.

1. **Read-only toward external systems.** v1 never changes inventory, device, schedule or configuration data on a vendor system. All HTTP to vendor systems, Overpass and the mock servers goes through `ReadOnlyHttpClient` in `adr_sources`: GET and HEAD, plus a per-adapter allow-list of exact session endpoints, and a deny-list of paths that must never be requested. Managing the app's own session is allowed: sign in, sign out, and revoking an API key the app itself obtained (for example NetDisco `/logout` after the app's own `/login`). Never revoke a credential the user supplied. Destructive actions (reboot, delete, power) are denied for every source. PDU control is roadmap only. Two public, credential-free downloads are documented exceptions that use a plain GET client: map tiles and the IEEE vendor lists.
2. **No PII from schedules.** Drop instructor, organizer and other person names at parse time. Keep only room, start, end, event type and headcount. Templates, logs and exports never contain names.
3. **Secrets live only in `flutter_secure_storage`.** On Windows that is one DPAPI-encrypted file (`flutter_secure_storage.dat`) under the user profile, not Windows Credential Manager. The database key lives there too. Never in config, the database, logs, `toString()`, JSON exports or error messages. Config export leaves secrets out.
4. **Campus-neutral code.** Buildings, aliases, naming patterns, subnets, priority rules and the shop location are configuration. Nothing institution-specific in code, tests, mocks or docs. Examples use a fictional campus.
5. **MIT-compatible dependencies only** (MIT, BSD, Apache-2.0, Zlib, ISC, public domain). CI runs `tool/check_licenses.dart` and fails on GPL, LGPL, AGPL or unknown licenses. Don't edit pubspecs to add a dependency without checking its license.
6. **Accessibility: WCAG 2.2 AA.** Follow `ACCESSIBILITY.md`. Every state is an icon plus a word, never colour alone. Every map view has a text equivalent.
7. **Be honest about testing.** During development only GVE and AV-System-Metrics are available for live testing; never claim a live test that has not been recorded. NetDisco and Astra Schedule 8 are built from vendor docs and tested against mocks only. Docs must say so.
8. **Unknown, never Offline,** when a source is down or fails to authenticate.
9. TLS is always verified. No "ignore certificate errors" option.
10. No telemetry and no update checks. Every outbound call is listed in `docs/security/network-calls.md`.

## Conventions

- Dart 3.14, null safety, `package:lints` recommended (`flutter_lints` in `app/`). Doc comments on public API. No `print()` in library code.
- Windows-specific code (secure storage, ICMP and ARP through the IP Helper API, `ping.exe` output, tray) stays behind small interfaces so macOS and Linux can be added later.
- Keep `avsm_client` pinned to a commit. When AV-System-Metrics changes its client API or the v2 status contract, update the pin and the AVSM adapter together.
- The repository `README.md` is for people evaluating the app. Keep design notes here, in code comments or in `docs/`.

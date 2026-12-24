# Vendor API reference

This is the shared contract between the source adapters (`packages/adr_sources`) and the mock servers (`tools/mock_servers`). Both sides build from these pages. If an adapter or a mock needs to differ from them, update the page first.

Research date: 2026-12-23. Every claim carries a confidence level and a source. Where public docs are thin, the page says so and gives the smallest assumption the adapter should make, plus how to check it on a live system.

## Summary

| System | Auth | Endpoints we call | Confidence | Live test status |
| --- | --- | --- | --- | --- |
| [Extron GVE](vendor-apis/gve.md) | `POST /GVE/api/auth` with form fields `UserName` and `Password`, then a session cookie | `GET /GVE/api/rooms`, `/devices`, `/controllers`; optionally `/locations` and the model and manufacturer lookups | **Medium.** The core fields are High (used live by the maintainer's earlier script); the rest come from one third-party client. | Available for live testing with a read-only account; live verification in progress (see the [live-verify checklist](../data-sources.md#live-verify-checklist)). The core endpoints were used live earlier by GVE_Tools, not by this adapter. |
| [AV-System-Metrics v2](vendor-apis/avsm.md) | `Authorization: Bearer <token>`, through `avsm_client` | `GET /health`, `/api/v1/info`, `/api/v1/status/clients`, `/status/clients/{clientname}`, `/status/attention`, `/api/v1/stream` (SSE) | **High.** From the OpenAPI spec and client source at the pinned commit. | Available for live testing against the self-hosted server; live verification in progress. |
| [NetDisco](vendor-apis/netdisco.md) | API key in `Authorization`, from `POST /login` (HTTP Basic) or issued by the admin | `GET /api/v1/search/device`, `/search/node`, `/object/device/{ip}`, `.../port/{port}`, `.../nodes`, `/object/vlan/{vlan}/nodes` | **Medium.** From the wiki and source; response shapes are inferred. | None. Built from vendor docs; tested against mock servers only. |
| [Astra Schedule 8](vendor-apis/astra-schedule-8.md) | `POST ~api/logon` or `POST Logon.ashx` with JSON credentials, then session cookies | `GET ~api/calendar/calendarList`; optionally `~api/query/room` | **Low to Medium.** Old vendor help plus community clients; sign-in is uncertain. | None. Built from vendor docs; tested against mock servers only. |
| [OpenStreetMap](vendor-apis/openstreetmap.md) | None (identifying User-Agent) | Overpass `GET /api/interpreter?data=...` (setup only); tiles `GET /{z}/{x}/{y}.png` | **High** (tile policy, query language); **Medium** (Overpass instance limits) | Public read-only service. Not part of the live-test plan. |
| [IEEE OUI registry](vendor-apis/ieee-oui.md) | None | `GET` `oui.csv`, `mam.csv`, `oui36.csv`, `iab.csv`, only when the user asks | **High** (format); **Medium** (redistribution terms) | Files downloaded and parsed 2026-12-23. |
| [Schedule files (ICS, CSV)](vendor-apis/schedule-files.md) | Not applicable (local files) | Not applicable | **High** (ICS); **Low** (vendor CSV headers) | Fully testable with files. Tested with mock sample files; no vendor export checked yet. |

During development, only GVE and AV-System-Metrics are available for live testing, and their live verification is still in progress. NetDisco and Astra Schedule 8 are built from these pages and tested against the mock servers only. User-facing docs must say so, and must never claim a live test that has not been recorded (CLAUDE.md, rule 7).

## Rules that apply to every adapter

### Allowed and denied requests (`ReadOnlyHttpClient`)

| Adapter | Non-GET allow-list | Extra GET deny-list |
| --- | --- | --- |
| GVE | `POST /GVE/api/auth` | None. GVE has no documented sign-out, so the adapter never calls one. |
| AVSM | **None** (token only, never `POST /auth/*`) | None |
| NetDisco | `POST /login` (only when signing in with a password) | **`/logout`** and `/t/<tenant>/logout`: a `GET` that destroys the user's API key |
| Astra Schedule 8 | The configured sign-in path: `POST ~api/logon` or `POST Logon.ashx` | `~api/entity` for every method, including `GET`, and `~api` paths that name instructors, people, customers, contacts, users or accounts |
| Overpass, tiles, IEEE | None (all `GET`) | None |

- `ReadOnlyHttpClient` follows redirects for `GET` and `HEAD` itself, checking every hop, and drops credentials on a hop to another origin. Other methods never follow redirects. The GVE and Astra adapters turn following off for every request, so a `3xx` never leads them off the configured server.
- A `3xx` to a login page counts as "not authenticated", never as data.

### Status when a source fails

- Auth failure, unreachable server, a malformed body, or a stale live link makes that source's identities **Unknown**, never Offline (CLAUDE.md, rule 8).
- NetDisco never reports a device Offline, and reports Online only with its `reportOnline` option on. The schedule sources report no device state.

### Secrets and privacy

- Credentials and keys come from the app's secure storage (`flutter_secure_storage`, a DPAPI-encrypted file) and go only into request headers or the sign-in body. Never put them in URLs, logs, exceptions, `toString()` or exports.
- Cookies and session keys are secrets too.
- Schedule adapters request **only** the allow-listed fields named on their pages. Parsers discard any column they did not ask for. Person-name fields are listed per source so that reviewers can check them.
- Never persist or log raw vendor objects. Map them to ADR models first. One NetDisco release leaked an SNMP community string in a device object.

### TLS

- Always verified.
- Supported: system roots, plus an imported campus CA, plus SHA-256 fingerprint pinning for a self-signed leaf certificate. `adr_sources` implements pinning; `avsm_client` only provides CA trust.

### User-Agent

Send `AV-Disaster-Response/<version>` on every request, plus a project URL for OSM and IEEE. The OSM tile policy requires a stable, identifying User-Agent. No adapter impersonates a browser by default.

### Polling

Every source is polled one request at a time unless its page says otherwise.

The app's default intervals (`PollingSettings` in `adr_core`, changed in **Settings > Polling**):

| Source | Normal | During an incident |
| --- | --- | --- |
| GVE | 2 min | 30 s |
| AVSM | 1 min, with the live stream in between | 15 s |
| NetDisco | 10 min | 2 min |
| Ping | 5 min | 1 min |
| Astra | 30 min | 10 min |
| Schedule file | 1 hour | 1 hour |

These are settings, not vendor limits.

## Mock server contract notes

- Mocks implement the **Confirmed** fields exactly, and the **Observed** fields as documented.
- Mocks use made-up cookie names and IDs, so adapters cannot hard-code them.
- Mocks reproduce each documented failure mode:
  - GVE: a non-200 login, and HTML on an expired session.
  - AVSM: `429` with `Retry-After`, `503` while starting, and an SSE `reset`.
  - NetDisco: `401` JSON, and a `302` to `/login` for old versions.
  - Astra: a `302` to `Logon.aspx`, `start>0` returning no rows, and `429`.
- Where a page lists an **Unknown**, the mock picks one behaviour and the adapter test also covers the plausible alternative. For example, GVE login failure is tested as both `401` and `200` with no usable session.
- All mock data uses the fictional campus, Tallowmere University: building codes such as `SCI`, `LIB`, `ENG` and `TAMK`, hosts under `av.tallowmere.example`, and addresses in `10.40.0.0/16`.

## Open questions for the maintainer

1. **GVE:** the failed-login response, cookie lifetime, logout route, the `Status` and `LiveStatus` value sets, and what devices behind an offline controller report. See the [GVE checklist](vendor-apis/gve.md#confidence-and-unknowns).
2. **AVSM:** whether contract v2 run subjects carry `make` and `model`, and how soon `device_disconnected` items open. Exposing model and firmware in live status is a candidate upstream change.
3. **Astra:** which sign-in path a real instance accepts, and whether `start` paging works. These need a campus willing to test. They are not part of the v1 live-test plan.
4. **IEEE OUI:** written confirmation from the IEEE Registration Authority that redistributing a trimmed `oui.csv` in an MIT repository is fine. Until then the files are not bundled; users download them on request. See [Can we bundle it?](vendor-apis/ieee-oui.md#can-we-bundle-it).
5. **CSV presets:** replace the guessed 25Live and Astra headers with real ones from anonymized exports.

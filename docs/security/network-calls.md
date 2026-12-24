# Network calls

This page lists every network call AV-Disaster-Response makes. If a call is not on this page, the app does not make it. Change this page in the same pull request as any code that adds, removes or changes a call.

The app sends no telemetry, analytics or crash reports, and it does not check for updates.

Source in code: the list below was written from a search of `app/lib`, `packages/*/lib` and `packages/adr_netscan/bin` for `HttpClient`, `http.Client`, `Uri.parse`, `Uri.https`, `Process.run`, `Socket`, `RawSocket`, `InternetAddress` and `DynamicLibrary.open`.

## Summary

| # | Destination | Protocol | When | Credentials sent |
| --- | --- | --- | --- | --- |
| 1 | Extron GVE server you configure | HTTPS | Every poll (default 2 min, 30 s during an incident) | Sign-in form, then session cookie |
| 2 | AV-System-Metrics server you configure | HTTPS, one long-lived event stream | Continuously while the source is on | Bearer API token |
| 3 | NetDisco server you configure | HTTPS | Every poll (default 10 min, 2 min during an incident) and on demand | API key, or HTTP Basic at sign-in |
| 4 | Astra Schedule 8 server you configure | HTTPS | Every poll (default 30 min, 10 min during an incident) | Sign-in JSON, then session cookies |
| 5 | Hosts in the subnets you configure | ICMP echo | Sweeps you start; ping monitoring of a saved baseline | None |
| 6 | Your DNS servers | DNS (PTR) | During a sweep | None |
| 7 | Hosts on this PC's own subnet | ARP | During a sweep | None |
| 8 | `tile.openstreetmap.org`, or the tile server you set | HTTPS | While a map is on screen | None |
| 9 | `overpass-api.de` | HTTPS | Only when you import buildings during setup | None |
| 10 | `standards-oui.ieee.org` | HTTPS | Only when you select **Download vendor list from IEEE** or run `fetch_oui` | None |
| 11 | `127.0.0.1` (mock servers) | HTTP | Demo mode only | Published test values for the mocks |

Polling intervals are the defaults in `PollingSettings` and can be changed in **Settings > Polling**. The minimum is 5 seconds.

Source in code: `packages/adr_core/lib/src/model/settings/polling_settings.dart`.

## Rules every HTTP call follows

Calls 1 to 4, 9 and 11 go through `ReadOnlyHttpClient`. It performs the following before a request leaves the PC:

1. Allows `GET` and `HEAD`. Any other method is refused unless it exactly matches the adapter's allow-list of sign-in endpoints.
2. Refuses method-override headers (`X-HTTP-Method-Override`, `X-HTTP-Method`, `X-Method-Override`) and the `_method` query parameter.
3. Refuses paths on the adapter's deny-list and, for every source, any path segment that names a destructive action (`delete`, `destroy`, `remove`, `purge`, `reboot`, `restart`, `shutdown`, `poweroff`, `factoryreset` and their spellings).
4. Requires `https`. Plain `http` is allowed only to a loopback address in demo mode. URLs with a user name or password in them are refused.
5. Sets `User-Agent: AV-Disaster-Response/<version>`.
6. Follows redirects itself, for `GET` and `HEAD` only, so every hop passes the same checks. A hop to another server keeps only harmless headers, so `Authorization`, cookies and API keys never leave the configured server. GVE and NetDisco turn redirects off and treat a redirect as "signed out". Astra follows a redirect after sign-in only on the same server, and treats a redirect to another server or to a sign-in page as "signed out".
7. Never logs headers or bodies.

TLS is always verified against the Windows trust store. For each source you can add a campus CA (PEM) or pin a server certificate's SHA-256 fingerprint. There is no setting that accepts any certificate.

The app sets no HTTP proxy.

Source in code: `packages/adr_sources/lib/src/http/read_only_http_client.dart`, `packages/adr_sources/lib/src/tls/tls_trust.dart`.

### Accepted exceptions

Two calls do not use `ReadOnlyHttpClient`, because they reach public servers, carry no credentials and are not vendor systems:

| Call | Client | Limits in place |
| --- | --- | --- |
| Map tiles (8) | `package:http` `Client` in `TileFetcher` | `GET` only. The tile address must be `https`, with no user name, password or key-like query parameter. Redirects are not followed. No credentials, no `Referer`. |
| IEEE vendor lists (10) | `dart:io` `HttpClient` in `OuiDownloader` | `GET` over HTTPS only. Redirects are not followed. No credentials. |

Source in code: `app/lib/ui/map/cached_tile_provider.dart`, `app/lib/ui/map/tile_settings.dart`, `packages/adr_netscan/lib/src/oui/oui_downloader.dart`.

## 1. Extron GVE

Test status: available for live testing; live verification in progress. See the [GVE live-verify checklist](../data-sources.md#live-verify-checklist).

| Method | Path | When | Auth |
| --- | --- | --- | --- |
| `POST` | `/GVE/api/auth` | When there is no session, and once more when a session ends | Form fields `UserName` and `Password` |
| `GET` | `/GVE/api/rooms` | Every poll and **Test connection** | Session cookie |
| `GET` | `/GVE/api/devices` | Every poll | Session cookie |
| `GET` | `/GVE/api/controllers` | Every poll | Session cookie |
| `GET` | `/GVE/api/devices/model/{id}` | When `lookupModels` is on (the default): once per model ID while the source runs, at most 100 lookups a poll | Session cookie |
| `GET` | `/GVE/api/devices/manufacturer/{id}` | With the model lookup, once per manufacturer ID | Session cookie |

- `POST /GVE/api/auth` is the only write on the allow-list.
- GVE has no documented sign-out, so none is sent. Closing the source drops the cookies, which live only in memory.
- After GVE rejects a password, the app does not send that password again by itself for 15 minutes, so a directory account is not locked out.
- Requests run one at a time.

Source in code: `packages/adr_sources/lib/src/gve/gve_source.dart`.

## 2. AV-System-Metrics (AVSM)

Test status: available for live testing; live verification in progress.

| Method | Path | When | Auth |
| --- | --- | --- | --- |
| `GET` | `/health` | **Test connection** | None |
| `GET` | `/api/v1/info` | **Test connection** | Bearer token |
| `GET` | `/api/v1/status/clients` | Start of the stream, on a stream `reset`, and polls while the stream is down | Bearer token |
| `GET` | `/api/v1/status/attention` | Same as above | Bearer token |
| `GET` | `/api/v1/stream` | Kept open (Server-Sent Events); reconnects with backoff of 1 to 30 seconds | Bearer token |
| `GET` | `/api/v1/status/clients/{clientname}` | Only with the `loadRoomDetails` option, one room at a time, 150 ms apart | Bearer token |

- Paths are relative to the server address, which may include a path prefix.
- The adapter never signs in. Its write allow-list is empty, and every path with an `auth` segment (`/auth/login`, `/auth/logout`, `/auth/password`) is denied.
- At most 3 requests are in flight, the server's limit per token.
- `AvsmClient.downloadCa` is never called, because it skips certificate checks.

Source in code: `packages/adr_sources/lib/src/avsm/avsm_source.dart`.

## 3. NetDisco

Test status: built from vendor docs; tested against mock servers only.

`/login` and `/logout` are relative to the server address. In the other paths, `...` stands for `/api/v1`, or `/t/{tenant}/api/v1` when a tenant is set.

| Method | Path | When | Auth |
| --- | --- | --- | --- |
| `POST` | `/login` | Login mode only: first use, every 45 minutes, and once after a rejected key | HTTP Basic |
| `GET` | `.../search/device?ip={subnet}&limit=&offset=` | Every poll, per configured subnet, paged; **Test connection** reads one row | API key |
| `GET` | `.../object/vlan/{vlan}/nodes?active_only=true&include=ips` | Every poll, per configured VLAN | API key |
| `GET` | `.../object/device/{ip}/nodes?active_only=true&include=ips` | Every poll, per network device, when no VLANs are set | API key |
| `GET` | `.../object/device/{ip}` | To name a switch the app has not seen | API key |
| `GET` | `.../search/node?q={ip or mac}&deviceports=false&archived=true` | Configured IPs and MACs; lookups for devices known only by IP; and, after a subnet sweep you start, for hosts whose MAC address ARP did not find (at most 512 hosts a sweep, 64 per lookup) | API key |
| `GET` | `.../object/device/{switch}/port/{port}` | To read the switch port a device is patched into, also during the lookups above | API key |
| `GET` | `/logout` | **Login mode only**, once, when the source closes | The key this session obtained |

- The API key goes in the `Authorization` header as the bare key.
- The polling client denies `/logout` in both modes, because a `GET /logout` destroys the user's API key.
- In login mode, closing the source signs out with one `GET /logout` through a separate client, revoking only the key this session obtained. It does not sign out when NetDisco marked the key as permanent.
- In API key mode the app never signs out, because the key is one the user supplied.
- At most 2 requests are in flight (configurable, 1 to 4) and at most 200 a poll (configurable, 10 to 5,000). Lookups ask about at most 64 addresses at a time.
- The poll reads only the subnets, VLANs, IPs and MACs the options name. It never lists the whole network.

Source in code: `packages/adr_sources/lib/src/netdisco/netdisco_source.dart`, `packages/adr_sources/lib/src/netdisco/netdisco_config.dart`, `app/lib/services/netdisco_enricher.dart`, `app/lib/state/scan_state.dart`, `packages/adr_netscan/lib/src/sweep/subnet_sweeper.dart`.

## 4. Astra Schedule 8

Test status: built from vendor docs; tested against mock servers only.

Paths are relative to the instance URL, such as `https://schedule.tallowmere.example/Astra/`.

| Method | Path | When | Auth |
| --- | --- | --- | --- |
| `POST` | `~api/logon` (default) or `Logon.ashx` | When there is no session, and once more when a session ends | JSON `{"username", "password"}` |
| `GET` | The `Location` of a sign-in redirect, same server only, at most 5 hops | Only if the sign-in answers with a redirect | Session cookies |
| `GET` | `~api/calendar/calendarList` (one-row query) | After sign-in and on **Test connection**, to confirm the session | Session cookies |
| `GET` | `~api/calendar/calendarList` | Every poll, for today; once a day for the day before, for bookings that run past midnight | Session cookies |

- The query asks only for time, room, activity type, event type and headcount. Person fields are never requested, and the adapter refuses to start if one is added.
- Denied for every method: the Entity API (`~api/entity...`, which can change schedule data), any `~api` path naming instructors, persons, customers or contacts, and `~api/query/user` and `~api/query/account`.
- No sign-out is sent; none is documented. Cookies live only in memory.
- After a rejected password, the same password is not tried again for 30 minutes.
- `429` and `5xx` answers are retried after 2 and then 6 seconds.

Source in code: `packages/adr_sources/lib/src/astra/astra_source.dart`, `packages/adr_sources/lib/src/astra/astra_api.dart`.

## Schedule files (CSV, ICS)

No network call. The app reads a local file you choose, once an hour by default. Test status: fully testable with files.

Source in code: `packages/adr_sources/lib/src/schedule_files/schedule_file_source.dart`.

## 5. ICMP ping

Test status: tested on a developer PC against loopback and fakes; not yet run on a live campus subnet.

The app sends ICMP echo requests in two cases:

1. **Sweeps.** Only when you start one on the **Network** screen, after you confirm you have sign-off from your network and security team. Subnets shorter than /16 are refused, and sweeps larger than a /20 (4,094 hosts) need a second confirmation.
2. **Ping monitoring.** When you add a ping source for a saved baseline, it pings the baseline's hosts that no other source covers, every poll (default 5 minutes, 1 minute during an incident). Before each poll it pings the default gateway to check this PC's own connection.

Each echo request carries 32 bytes (`abcdefghijklmnopqrstuvw...`, as Windows `ping.exe` sends). Defaults: at most 32 in flight, at most 50 a second, 1 second timeout.

The app calls `IcmpSendEcho` in `iphlpapi.dll`. If that library cannot be loaded, it runs `PING.EXE` from the Windows system folder by full path.

Demo mode refuses sweeps and ping sources.

Source in code: `packages/adr_netscan/lib/src/windows/iphlpapi.dart`, `packages/adr_netscan/lib/src/ping/process_pinger.dart`, `packages/adr_netscan/lib/src/sweep/subnet_sweeper.dart`, `packages/adr_netscan/lib/src/source/ping_source.dart`, `app/lib/ui/screens/network/scan_warning_section.dart`.

## 6. Reverse DNS

During a sweep, for each host that answers, the app asks the PC's configured DNS servers for the PTR record (`InternetAddress.reverse`), with a 2 second timeout. The Network screen always does this lookup during a sweep. Ping monitoring does not.

Source in code: `packages/adr_netscan/lib/src/resolve/reverse_dns.dart`.

## 7. Local ARP

During a sweep, for hosts that answer on this PC's own subnet, the app reads the MAC address with `SendARP` in `iphlpapi.dll`. Windows answers from its ARP cache or sends an ARP request on the local segment. Nothing crosses a router. Hosts on routed subnets get their MAC from NetDisco instead, when a NetDisco source is set up and turned on (see [section 3](#3-netdisco)); otherwise their MAC addresses are shown as unknown.

The app also reads this PC's own addresses and routes with `GetIpAddrTable` and `GetIpForwardTable`. These are local calls and send nothing.

Source in code: `packages/adr_netscan/lib/src/windows/iphlpapi.dart`, `packages/adr_netscan/lib/src/resolve/mac_resolver.dart`.

## 8. Map tiles

| Item | Value |
| --- | --- |
| Default address | `https://tile.openstreetmap.org/{z}/{x}/{y}.png` |
| Method | `GET` only |
| Headers | `User-Agent: AV-Disaster-Response/<version>`; `If-None-Match` and `If-Modified-Since` when a saved copy exists. No `Referer`, no credentials. |
| When | Only the tiles a map on screen needs. Nothing is downloaded ahead. |
| Concurrency | At most 4 requests at once, 20 second timeout |

Caching:

- Tiles are kept while `Cache-Control: max-age` or `Expires` allows, or 7 days when the server says neither. `no-store` tiles are not kept; `no-cache` tiles are checked again each time.
- Tiles from `tile.openstreetmap.org` and its subdomains are not shown past their lifetime when the server cannot be reached, as the OpenStreetMap tile policy requires. The map then shows building outlines only.
- An answer whose content type is not an image, such as a network sign-in page, is never kept.
- Up to 200 MB on disk, under `tile_cache` in the app data folder, least recently used first out. In demo mode, up to 50 MB in memory only.

You can turn tiles off, point them at another server, or delete saved tiles, in **Map > Map tiles**. The address must be `https`, and addresses with a key, token or password in them are refused, so a tile server that needs a key cannot be used. OpenStreetMap tiles always show the credit "© OpenStreetMap contributors".

Tile requests do not follow redirects. A tile server that answers with a redirect counts as unavailable, so a tile request never moves to plain `http` or another server.

Source in code: `app/lib/ui/map/cached_tile_provider.dart`, `app/lib/ui/map/tile_settings.dart`, `app/lib/ui/map/tile_freshness.dart`, `app/lib/ui/map/tile_cache.dart`, `app/lib/ui/map/map_tiles.dart`.

## 9. Overpass API (setup only)

| Item | Value |
| --- | --- |
| Address | `https://overpass-api.de/api/interpreter` |
| Method | One `GET`, with the query in the `data` parameter |
| Headers | `User-Agent: AV-Disaster-Response/<version> (campus building import)` |
| When | Only when you select **Import buildings from OpenStreetMap** in the setup wizard's buildings step |
| What is sent | The corner coordinates of the campus area chosen in the setup wizard's campus step, at most 0.1 degrees on a side (about 11 km), asking for buildings with their names, short codes and outlines |

Source in code: `app/lib/services/osm/overpass_client.dart`, `app/lib/services/setup_service.dart`.

## 10. IEEE MAC vendor lists

| File | Address |
| --- | --- |
| `oui.csv` (MA-L) | `https://standards-oui.ieee.org/oui/oui.csv` |
| `mam.csv` (MA-M) | `https://standards-oui.ieee.org/oui28/mam.csv` |
| `oui36.csv` (MA-S) | `https://standards-oui.ieee.org/oui36/oui36.csv` |
| `iab.csv` (IAB) | `https://standards-oui.ieee.org/iab/iab.csv` |

- Downloaded only when you select **Download vendor list from IEEE** on the **Network** screen, or run `dart run adr_netscan:fetch_oui` from `packages/adr_netscan`. The app never downloads them on its own. One selection downloads all four files.
- A download and a vendor list file load never run at the same time.
- One `GET` a file over HTTPS, with `User-Agent: AV-Disaster-Response/<version> (MAC vendor list download)`. When a file saved by an earlier download is still on this PC, its saved `ETag` is sent as `If-None-Match`; an unchanged file gets HTTP 304 and is not downloaded again. A file loaded with **Load from file**, or deleted, is fetched in full. `fetch_oui` keeps no `ETag`.
- Redirects are not followed. No credentials are sent.
- Files over 32 MB, files that are not UTF-8 and files without the IEEE header row are refused. A good file replaces the old one in one step.

Source in code: `packages/adr_netscan/lib/src/oui/oui_downloader.dart`, `packages/adr_netscan/bin/fetch_oui.dart`, `app/lib/services/scan_service.dart`.

## 11. Demo mode

Demo mode connects only to the mock servers on this PC (`http://127.0.0.1:8700` by default) and refuses any address that is not loopback. It reads the fictional campus with `GET /_control/campus` and then polls the four mock sources with the calls above. It adds no ping source and refuses sweeps. Map tiles, the Overpass import and the IEEE download still work when you use them.

Source in code: `app/lib/state/demo_mode.dart`.

## What the app does not send

- Telemetry, analytics, usage data or crash reports.
- Update checks.
- Messages. The app drafts them; the commander copies and sends them with their own tools.
- Any request to a vendor system that changes inventory, devices, schedules or configuration.

Opening the map credit link hands the `https` address to Windows, which opens it in your default browser. The app itself sends nothing.

Source in code: `app/lib/ui/map/map_links.dart`.

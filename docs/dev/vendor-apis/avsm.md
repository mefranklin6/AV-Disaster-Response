# AV-System-Metrics v2 API server (AVSM)

Back to the [vendor API reference](../vendor-apis.md).

**Confidence: High.** This page comes from the server's own OpenAPI 3.1 document and from the `avsm_client` source. Both were read on branch `monitoring_dashboard` at commit `7c4d45199a42184fd9e55286dbbd2625b6b92bf9`, the commit `adr_sources` pins.

**Live testing:** the self-hosted AVSM server is available for testing during development. Live verification of this adapter is in progress; no results are recorded yet. Until then, the adapter is tested against the AVSM mock server.

**Rule for adapters:** use `avsm_client`. Don't hand-roll HTTP for AVSM. The client already handles RFC 9457 errors, `Retry-After`, SSE parsing, stream resume and CA trust.

## Base URL

- Built-in TLS: `https://avsm.tallowmere.example:8443` (default port 8443).
- Behind a TLS reverse proxy: `https://avsm.tallowmere.example` (server setting `TLS_MODE=off`).
- Parse what the user types with `ServerAddress.parse(input)`. It rejects user-info, query and fragment, and keeps a path prefix if the server sits under one.
- `ServerAddress.isInsecure(uri)` is true for plain `http` to anything but loopback. Refuse such an address outside development.

## Authentication

- **Every `/api/v1` route:** `Authorization: Bearer <token>`.
- **Creating a token:** an AVSM admin runs `avsm-api token create --name "<app>"` on the server. A token can be revoked on its own, and it stops working within 30 seconds of revocation.
- **Token format:** printable ASCII, 32 to 512 characters. `ServerAddress.tokenProblem(token)` returns a message for people, or null.
- **Session cookies:** `POST /auth/login` sets the `__Host-avsm_session` cookie. It is for apps served by the AVSM server itself, and **ADR must not use it.** ADR uses a token only, so it never sends a `POST`. The AVSM entry in the `ReadOnlyHttpClient` allow-list is **empty**.
- The server answers `401` when the header is missing or malformed. It sends `WWW-Authenticate: Bearer realm="avsm-api"` with it.
- The server answers `403 forbidden` for an invalid or revoked token, or for a caller outside `API_ALLOWED_NET`.
- Use a dedicated token named for ADR, such as `--name "AV-Disaster-Response <host>"`, so that it can be revoked on its own.

## Endpoints we call

| Endpoint | Purpose | `avsm_client` call |
| --- | --- | --- |
| `GET /health` (no auth) | Server and database up or down | `AvsmClient.health()` returns `bool` |
| `GET /api/v1/info` | Server time, monitor state, TLS expiry | `AvsmClient.info()` returns `ServerInfo` |
| `GET /api/v1/status/clients` | Every room: presence, device counts, attention count | `statusClients()` returns `StatusClients`; also used by `LiveStatusSync` |
| `GET /api/v1/status/clients/{clientname}` | One room's devices, attention items and recent events | `statusClient(name)`, or `LiveStatusSync.openRoom(name)` |
| `GET /api/v1/status/attention` | Every open attention item | `statusAttention()`; also used by `LiveStatusSync` |
| `GET /api/v1/stream` | Server-Sent Events with every change | `openStream(lastEventId:, clients:)`; also used by `LiveStatusSync` |

The live status endpoints take **no query parameters**, and the server rejects unknown parameters with `400`. URL-encode `{clientname}`: a `/` goes as `%2F`. The client does this for you.

All timestamps are RFC 3339 UTC with exactly six fractional digits, such as `2026-11-11T00:22:09.709041Z`.

### `GET /api/v1/status/clients`

```json
{
  "server_time": "2026-11-11T00:22:09.709041Z",
  "monitor": { "state": "live", "since": "2026-11-10T08:00:02.120000Z", "rooms": 412 },
  "stream_position": "3f9a1c07b2d4-18342",
  "clients": [
    {
      "clientname": "SCI-101",
      "contract": 1,
      "presence": {
        "state": "online",
        "last_seen_at": "2026-11-11T00:21:40.002000Z",
        "last_heartbeat_at": "2026-11-11T00:21:40.002000Z",
        "heartbeat_interval_seconds": 60,
        "interval_source": "declared",
        "offline_after_seconds": 180
      },
      "system_power": { "state": "Started", "since": "2026-11-10T14:00:03.000000Z", "source": "event" },
      "main_source": { "state": "Lectern PC", "since": "2026-11-10T14:00:09.000000Z", "source": "event" },
      "devices": { "total": 3, "connected": 2, "disconnected": 1 },
      "attention_count": 1,
      "client_version": "extron-python/2.2.0",
      "program_start": "2026-11-10T08:00:00.000000Z",
      "status_at": "2026-11-11T00:21:40.002000Z"
    }
  ]
}
```

- `clientname` is the room's name as the control program reports it. Feed it to the room-matching pipeline.
- The list leaves out the synthetic client `AVSM-System`. It includes rooms that reported within `STATUS_LOOKBACK_DAYS` (default 30).
- The list holds device **counts** only, not each device's state.

### `GET /api/v1/status/clients/{clientname}`

```json
{
  "server_time": "2026-11-11T00:22:09.709041Z",
  "monitor": { "state": "live", "since": "2026-11-10T08:00:02.120000Z", "rooms": 412 },
  "stream_position": "3f9a1c07b2d4-18342",
  "client": { "clientname": "SCI-101", "contract": 1, "presence": { "state": "online", "last_seen_at": "2026-11-11T00:21:40.002000Z", "last_heartbeat_at": "2026-11-11T00:21:40.002000Z", "heartbeat_interval_seconds": 60, "interval_source": "declared", "offline_after_seconds": 180 }, "system_power": null, "main_source": null, "devices": { "total": 1, "connected": 0, "disconnected": 1 }, "attention_count": 1, "client_version": "extron-python/2.2.0", "program_start": "2026-11-10T08:00:00.000000Z", "status_at": "2026-11-11T00:21:40.002000Z" },
  "devices": [
    {
      "name": "Projector 1",
      "connection": { "state": "Disconnected", "since": "2026-11-11T00:12:31.500000Z", "source": "event" },
      "power": { "state": "Started", "since": "2026-11-10T14:00:05.000000Z", "source": "event" },
      "changes_in_window": 1,
      "in_snapshot": true
    }
  ],
  "attention": [
    {
      "id": "device_disconnected/SCI-101/Projector%201",
      "kind": "device_disconnected",
      "clientname": "SCI-101",
      "device": "Projector 1",
      "opened_at": "2026-11-11T00:12:32.004000Z",
      "updated_at": "2026-11-11T00:12:32.004000Z",
      "summary": "Projector 1 in SCI-101 is Disconnected.",
      "facts": { "state": "Disconnected", "since": "2026-11-11T00:12:31.500000Z", "source": "event" }
    }
  ],
  "recent_events": [],
  "recent_records": []
}
```

- A `404` means the server has no live status for that room.
- `devices[].name` is the event metric name the control program uses, such as `Projector 1`. It is not a hostname, model or MAC.

### `GET /api/v1/status/attention`

```json
{
  "server_time": "2026-11-11T00:22:09.709041Z",
  "monitor": { "state": "live", "since": "2026-11-10T08:00:02.120000Z", "rooms": 412 },
  "stream_position": "3f9a1c07b2d4-18342",
  "attention": [
    {
      "id": "room_offline/LIB-210",
      "kind": "room_offline",
      "clientname": "LIB-210",
      "device": null,
      "opened_at": "2026-11-11T00:05:11.000000Z",
      "updated_at": "2026-11-11T00:05:11.000000Z",
      "summary": "LIB-210 has not reported for more than 15 minutes. It reports every 5 minutes.",
      "facts": { "last_seen_at": "2026-11-10T23:50:09.870000Z", "offline_after_seconds": 900, "heartbeat_interval_seconds": 300, "interval_source": "declared" }
    }
  ]
}
```

- `kind` is one of `room_offline`, `device_disconnected`, `device_repeated_changes` or `room_repeatedly_offline`.
- `id` stays the same while the item is open: `<kind>/<clientname>[/<device>]`, URL-encoded.
- `summary` is for people. **Don't parse it.** Use `facts`.

### `GET /api/v1/stream` (Server-Sent Events)

- Query `last_event_id=<stream_position>` resumes exactly after a snapshot. A `Last-Event-ID` header takes precedence over it.
- An optional repeated `client=<name>` filter is available. ADR doesn't need it.
- The server sends `retry: 5000` at the start and a `: keep-alive` comment every 15 seconds. Treat 30 seconds of silence as a dropped connection.
- Each message has an `id` (its stream position), an `event` type, and one line of JSON `data`:

| `event` | `data` | Sent when |
| --- | --- | --- |
| `event` | `Event` | A contract 1 non-heartbeat event arrives. |
| `record` | `Record` | A contract 2 record arrives. |
| `device` | `{clientname, device: DeviceStatus, removed?}` | A device's connection or power changes, or a device leaves the room's heartbeat status. |
| `client` | `ClientStatus` | A room's presence, counts, power, attention count or status details change. |
| `attention` | `{op: opened/updated/closed, item: AttentionItem}` | An attention item changes. |
| `monitor` | `MonitorInfo` | The live status engine starts reconnecting to its database, or is live again. |
| `reset` | `{reason: reloaded/resume_unavailable}` | The stream cannot continue from the client's position. Reload every snapshot. |

- The server keeps the most recent 10,000 messages. An older position, or one from before a server restart, gets `reset` first.
- The stream ends within a minute of the token being revoked. Reconnecting then gets `401` or `403`.

## Using `avsm_client`

```dart
import 'package:avsm_client/avsm_client.dart';

final client = AvsmClient(
  baseUrl: ServerAddress.parse(userInput),
  token: tokenFromSecureStorage,  // never logged; ApiException never contains it
  httpClient: readOnlyIoClient,   // see "TLS trust" below
  timeout: const Duration(seconds: 30),
);
final sync = LiveStatusSync(client); // silenceLimit 30 s, retry 1, 2, 5, 10, 20, 30 s
await sync.start();                  // loads both snapshots, then follows the stream
sync.changes.listen((_) {
  // sync.clients:      Map<String, ClientStatus>, keyed by clientname
  // sync.attention:    Map<String, AttentionItem>, keyed by id
  // sync.link:         LinkState.connecting / live / reconnecting / signedOut / stopped
  // sync.monitor:      MonitorInfo? (state starting / live / reconnecting)
  // sync.lastHeardAt:  DateTime? of the last message or keep-alive
  // sync.error:        ApiException? (latest failure)
});
// Per-device detail on demand only:
final detail = await sync.openRoom('SCI-101'); // RoomDetail.devices: Map<String, DeviceStatus>
sync.closeRoom('SCI-101');
await sync.dispose();
client.close();
```

### Classes and members an adapter uses

| Class or member | Use |
| --- | --- |
| `AvsmClient({required Uri baseUrl, String? token, http.Client? httpClient, CaCertificate? trustedCa, Duration timeout = 30 s, ...})` | The constructor. `token` is mutable, for rotation. |
| `AvsmClient.health()`, `.info()` | For `testConnection()`. |
| `LiveStatusSync(source)` | Keeps `clients` and `attention` current. |
| `.start()`, `.dispose()`, `.reload()` | Lifecycle. `reload()` is for a person's "refresh". |
| `.openRoom(name)`, `.closeRoom(name)` | Detail for one room. |
| `ClientStatus` | `.clientName`, `.presence` (`.state`, `.lastSeenAt`, `.offlineAfterSeconds`), `.devices` (`DeviceCounts`: `total`, `connected`, `disconnected`), `.attentionCount`, `.systemPower` (`StateValue?`). |
| `DeviceStatus` | `.name`, `.connection` (`StateValue?`: `state`, `since`, `source`), `.power`, `.changesInWindow`, `.inSnapshot`. |
| `AttentionItem` | `.id`, `.kind` (constants in `AttentionKind`), `.clientName`, `.device`, `.facts` (`AttentionFacts`). |
| `ApiException` | `.kind` (`ApiErrorKind`), `.statusCode`, `.retryAfter`, `.needsSignIn`. Its `message` and `detail` never contain the token. |
| `CaCertificate.parse(pem)`, `.sha256Fingerprint` | Trusting a private CA. |
| `AvsmClient.downloadCa(baseUrl)` | Fetches `/ca.crt` **without verifying TLS**. See below. |

### What the client already handles

- **Retries.** `429` with `Retry-After` of 60 seconds or less is waited out and retried up to 3 times. Longer waits are lockouts and are not retried.
- **Redirects** are never followed, so the token never reaches another host.
- **The stream.** `LiveStatusSync` reconnects with backoff, resumes from the last `id`, and reloads the snapshots on `reset`.
- **Sign-in failures.** `needsSignIn` errors move `sync.link` to `signedOut`, and the sync stops retrying.

### Constraints for the adapter

- **Concurrency cap of 3.** At most 3 requests per token and client address may be in progress at once. Open streams don't count. `start()` and `reload()` run 2 requests at once (clients and attention). `reload()` also reloads **every open room at the same time**. Keep at most **one** room open, and don't issue other AVSM calls while a reload runs. Otherwise requests get `429` with `Retry-After: 1` and burn their retries.
- **Wrapping `http.Client`.** `ReadOnlyHttpClient` must pass through `http.AbortableRequest` and must stream the response body unbuffered. `openStream` relies on both. A wrapper that buffers the body breaks SSE.
- **`trustedCa` is ignored when `httpClient` is given.** The adapter builds its own `IOClient` around `HttpClient(context: SecurityContext(withTrustedRoots: true)..setTrustedCertificatesBytes(pem))`, the same as `avsm_client`'s `platform_io.dart`. It then wraps that in `ReadOnlyHttpClient` and passes it as `httpClient`.
- **Never call** `login`, `logout` or `changePassword`. They `POST`, and the allow-list blocks them.

### TLS trust

`avsm_client` gives **CA trust**, not leaf-certificate pinning. It has two parts:

1. `CaCertificate`: trust a private CA, such as the one AVSM generates with `TLS_MODE=self-signed`, in addition to the system roots.
2. `sha256Fingerprint`: shown to a person, who compares it with the fingerprint in the server log (`docker compose logs avsm-api | grep fingerprint`).

`AvsmClient.downloadCa` deliberately skips certificate checks to fetch `/ca.crt`. That is a narrow exception to ADR's "TLS is always verified" rule. Offer it only behind an explicit "compare this fingerprint" step, or have the user import the CA file through `file_selector` instead. If ADR wants fingerprint pinning of a self-signed leaf certificate, `adr_sources` must implement it. Accept a certificate in `badCertificateCallback` only when its SHA-256 matches the pinned value. `avsm_client` doesn't do this.

## Online and offline

| Reading | ADR state |
| --- | --- |
| `presence.state == "online"` | Room Online |
| `presence.state == "offline"` | Room Offline: nothing received for longer than `offline_after_seconds`. |
| `presence.state == "no_heartbeats"` | Room Unknown. It never sent a heartbeat, so it cannot be called offline. |
| `DeviceStatus.connection.state == "Connected"` | Device Online |
| `DeviceStatus.connection.state == "Disconnected"` | Device Offline |
| `DeviceStatus.connection == null` | Device Unknown |
| `monitor.state` is `starting` or `reconnecting` | Freshness warning. While reconnecting, AVSM does not re-evaluate presence, so rooms keep their last state. Mark AVSM readings stale, and Unknown once they pass the staleness threshold. |
| `sync.link` is `signedOut`, or `reconnecting` for longer than the staleness threshold | Every AVSM identity is **Unknown**. |
| `503 unavailable` with `Retry-After: 5` | The server is still loading state after starting. Unknown until it loads. |

- `power` (`Started` or `Stopped`) is device or system power. **It is not connectivity.** Don't map `Stopped` to Offline.
- Per-device states for the whole campus: `status/clients` only has counts. The `device_disconnected` attention items name each disconnected device (`clientname` plus `device`), and that is enough for detection.
- Per-room device lists (including connected devices) need one `status/clients/{clientname}` call per room. Make that call on demand only, such as when the commander opens a room.
- **Unverified:** whether a `device_disconnected` item opens immediately, or only after a delay, is not stated in the spec. Compare `opened_at` with `facts.since` on the live server.

## What AVSM does not provide

- **Device IP address and MAC address: never.** The spec says: "The source IP address of devices is never exposed."
- **Device model and firmware: not in live status.** Rooms on ingest contract v2 may declare `make` and `model` per device in their manifest (`Ingest_Contract_v2.md`, both optional), and `GET /api/v1/runs` returns each run's `subjects`. The `Run.subjects` schema only promises `id`, `kind`, `label` and `main`, so whether `make` and `model` come through is unverified. There is no firmware field. Exposing model and firmware in live status is a candidate upstream change (plan, "What I need from the user", item 5).
- **Hostnames: none.** Match on `clientname`, the room name.

## Rate limits

| Limit | Value | Answer |
| --- | --- | --- |
| Rate | About 10 requests per second per token and client IP, bursts of 40 | `429`, `Retry-After` usually 1 |
| Concurrency | 3 requests in progress per token and client IP (streams excluded) | `429`, `Retry-After: 1` |
| Streams | 5 open per token and client IP, 200 per server | `429`, `Retry-After: 5` |
| Failed-authentication lockout | 10 failures in 5 minutes block failing requests from that address for 15 minutes | `429`, `Retry-After` up to 900 |
| Query time | 20 seconds | `503 unavailable` |

ADR opens **one** stream per configured AVSM server.

## Confidence and unknowns

| Item | Status | How to verify |
| --- | --- | --- |
| Endpoints, fields, limits and SSE behaviour | High (spec at the pinned commit) | Re-read `openapi.yaml` when the pin changes. |
| `avsm_client` API | High (source at the pinned commit) | Same. |
| How soon a `device_disconnected` item opens | Unknown | Compare `opened_at` with `facts.since` on the live server. |
| `make` and `model` in `/api/v1/runs` subjects | Unknown | Call `/api/v1/runs?client=<v2 room>` on a contract v2 room. |
| `clientname` naming habits | Campus-specific | Run the matching tester on the live room list. |

## Sources

- OpenAPI spec: [`Self_Hosted/api/openapi.yaml`](https://github.com/mefranklin6/AV-System-Metrics/blob/monitoring_dashboard/Self_Hosted/api/openapi.yaml) (MIT).
- Client: [`packages/avsm_client/lib/src/`](https://github.com/mefranklin6/AV-System-Metrics/tree/monitoring_dashboard/packages/avsm_client/lib/src): `client.dart`, `live_status.dart`, `models.dart`, `sse.dart`, `ca_certificate.dart`, `platform_io.dart`, `address.dart`, `errors.dart`.
- Manifest fields: [`Ingest_Contract_v2.md`](https://github.com/mefranklin6/AV-System-Metrics/blob/monitoring_dashboard/Ingest_Contract_v2.md).

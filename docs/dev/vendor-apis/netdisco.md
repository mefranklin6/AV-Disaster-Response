# NetDisco

Back to the [vendor API reference](../vendor-apis.md).

**Confidence: Medium.** The endpoints, authentication and parameters come from NetDisco's wiki and its source code (BSD-3-Clause), read at release 2.122001 (2026-12-16). JSON shapes for search results are inferred from the code that serializes them, not from a captured response.

**Live testing:** none. This source is built from vendor docs and tested against mock servers only.

## Base URL

- Form: `https://netdisco.tallowmere.example`. NetDisco can also run under a path prefix (the `path` setting), such as `https://tools.tallowmere.example/netdisco`. Keep any prefix the user enters.
- Multi-tenant installs prefix tenant routes with `/t/<tenant>`, such as `/t/campus/api/v1/...`. Authentication and keys always come from the default tenant.
- Every live install serves its own documentation:
  - `GET /swagger-ui`: interactive docs.
  - `GET /swagger.json`: the OpenAPI 2.0 spec for that exact version.

  Use them to verify this page against a real install.
- **Always send `Accept: application/json`.** Before 2.102000, an `/api/` request without it could get HTML.

## Authentication

NetDisco API keys belong to a **user**, and each user has **one** current key. Expired or not, the same user and key are shared by every client that signs in as that user. Give ADR its own NetDisco user.

### Option A (preferred): a key issued by the NetDisco admin

| Key type | How to get it | Lifetime |
| --- | --- | --- |
| Session key | The admin runs `netdisco-do getapikey -e <user>`. | `api_token_lifetime`, default 3,600 seconds from issue. Using the key does not extend it. |
| Permanent key (2.100000 and later) | `allow_permanent_tokens: true` in `deployment.yml`, then `netdisco-do getapikey -e <user> -p permanent`. | Does not expire. |

For a permanent key, also ask for a `token_acl`: a managed host-group ACL that limits the key to the commander PC's address.

### Option B: sign in with a username and password

```http
POST /login HTTP/1.1
Host: netdisco.tallowmere.example
Accept: application/json
Authorization: Basic c3ZjLWFkcjpzZWNyZXQ=
```

```json
{ "api_key": "9d8ff4b68dbedb804c90e9b375eea48a", "permanent": false }
```

- On success, `api_key` is returned. `permanent` is only present in 2.100000 and later.
- If the user's key is still valid, `POST /login` returns that same key and resets its timer. A session key therefore stays alive when the adapter signs in again before 3,600 seconds pass. Sign in again every 45 minutes, and on any `401`.
- Failure: `401` with `{"error": "authentication failed"}`.
- `POST /login` is on the NetDisco `ReadOnlyHttpClient` allow-list. It writes a login record to NetDisco's user log and updates the user's `last_on` field. That is login bookkeeping, not a change to network data.

### Sending the key

```http
GET /api/v1/search/node?q=10.40.11.15 HTTP/1.1
Accept: application/json
Authorization: 9d8ff4b68dbedb804c90e9b375eea48a
```

- Send the **bare key** for compatibility with every version.
- Recent versions also accept `Authorization: Apikey <key>` and `Authorization: Bearer <key>`. The server strips `^(Apikey|Bearer) `.
- **Unauthorized answers:**
  - 2.109002 and later: `401` or `403` with a JSON `{"error": "..."}` body. `403` with `insufficient role for this endpoint` means the key is valid but the user lacks the role the route needs.
  - Older versions: a `302` to `/login`, or the HTML login page.
- **Adapter rule:** don't follow redirects. Treat any `3xx`, any HTML, or a non-JSON body as "not authenticated", then sign in again (Option B) or report the key as expired (Option A).

### Do not call `/logout`

`GET /logout` **destroys the user's API key** on the server. It is a state-changing `GET`, so a method check alone won't catch it. `ReadOnlyHttpClient` must deny the path `/logout` (and `/t/<tenant>/logout`) for this adapter. Calling it would also break any other client using the same NetDisco user.

### Least privilege

- A plain NetDisco user is enough: not `admin` and not `port_control`. NetDisco grants the `api` role to any user with a valid key. Every read endpoint below needs only that role.
- Admin users also get `api_admin`, which unlocks write endpoints. Don't use one.
- If the site uses `no_auth`, `trust_remote_user` or `trust_x_remote_user`, that identity overrides keys. Note it in the setup guide.

## Endpoints we call

Every endpoint here is a `GET`. Other methods on these paths write data (`PUT .../nodes`, `PUT .../arps`, `DELETE .../jobs`, `POST /api/v1/queue/jobs`), and `ReadOnlyHttpClient` blocks them by method.

### Device search: `GET /api/v1/search/device`

| Parameter | Meaning |
| --- | --- |
| `q` | Partial match on contact, serial, chassis ID, location, name, description, DNS or any IP alias. |
| `name`, `location`, `dns`, `description` | Partial matches. |
| `ip` | IP or prefix the device has an interface in, such as `10.40.0.0/16`. |
| `mac` | The device's MAC or any interface MAC. |
| `model`, `os`, `os_ver`, `vendor` | Exact matches. |
| `layers` | The OSI layer the device must support. |
| `matchall` | Every filter except `q` must match. |
| `fields` (2.102000 and later) | Comma-separated columns. The default is `ip,dns,name,location,model,os_ver,serial,chassis_id`. `all` means every column except `snmp_comm`. |
| `limit`, `offset` (2.102000 and later) | Paging. Both are required when no `q` and no filter are given. |

```json
[
  { "ip": "10.40.0.2", "dns": "sci-idf1-sw1.net.tallowmere.example", "name": "sci-idf1-sw1", "location": "Science Hall IDF 1", "model": "EX-48P", "os_ver": "17.9.4", "serial": "XYZ0000001", "chassis_id": "00:11:22:00:00:01" }
]
```

- The response is an array. An empty result is `[]`.
- Use: list the switches once per inventory refresh, such as with `?ip=<AV subnet>`. Paging needs 2.102000 or later. On older versions, use `q`.

### Node search: `GET /api/v1/search/node`

| Parameter | Default | Meaning |
| --- | --- | --- |
| `q` | (required) | MAC, IP, or hostname without the domain suffix. |
| `partial` | `false` | Partial match. Keep it `false`. |
| `deviceports` | `true` | Include switch ports that **are** this MAC. Set it to `false`. |
| `port_context` | `false` | Add topology context (uplink, neighbor, LAG, node count) to each sighting. Recent versions only. |
| `archived` | `false` | Include inactive (archived) records. |
| `daterange` | all time | `YYYY-MM-DD to YYYY-MM-DD`. |

The response shape depends on what `q` matched. The shape below is inferred from `Search/Node.pm` and the layout hook in `Web.pm`, which serializes the template's result sets as arrays of row hashes.

**`q` is an IP or hostname** (no MAC sightings): the response has `macs`, a list of `node_ip` rows.

```json
{
  "macs": [
    {
      "mac": "00:05:a6:12:34:56",
      "ip": "10.40.11.15",
      "dns": "sci-101-ipcp.av.tallowmere.example",
      "active": true,
      "time_first": "2026-08-20 07:58:10.112233",
      "time_last": "2026-12-23 09:50:02.445566",
      "router_ip": "10.40.0.1",
      "router_name": "sci-core-rtr1",
      "vrf": ""
    }
  ]
}
```

**`q` is a MAC:** the response has `ips` (`node_ip` rows), `sightings` (`node` rows: where a switch learned the MAC), and `ports`, `wireless` and `netbios`.

```json
{
  "ips": [ { "mac": "00:05:a6:12:34:56", "ip": "10.40.11.15", "active": true, "time_last": "2026-12-23 09:50:02.445566" } ],
  "sightings": [
    {
      "mac": "00:05:a6:12:34:56",
      "switch": "10.40.0.2",
      "port": "GigabitEthernet1/0/14",
      "vlan": "231",
      "active": true,
      "time_first": "2026-08-20 07:58:10.112233",
      "time_recent": "2026-12-23 09:20:00.000000",
      "time_last": "2026-12-23 09:50:00.000000",
      "time_first_stamp": "2026-08-20 07:58",
      "time_last_stamp": "2026-12-23 09:50",
      "device": { "dns": "sci-idf1-sw1.net.tallowmere.example", "name": "sci-idf1-sw1" }
    }
  ],
  "ports": [],
  "wireless": [],
  "netbios": []
}
```

**No match:** `[]`.

### Device, port and node objects

| Endpoint | Returns |
| --- | --- |
| `GET /api/v1/object/device/{ip}` | One device row: `ip`, `dns`, `name`, `location`, `model`, `vendor`, `os`, `os_ver`, `serial`, `mac`, `uptime`, `last_discover`, `last_macsuck`, `last_arpnip`, `poe`, and more. |
| `GET /api/v1/object/device/{ip}/ports` | Every port row of a switch. |
| `GET /api/v1/object/device/{ip}/port/{port}` | One port row: `ip`, `port`, `descr`, `name` (the port description), `up` (operational status), `up_admin`, `speed`, `duplex`, `vlan`, `pvid`, `mac`, `remote_ip`, `remote_port`, `remote_type`, `remote_id`, `is_uplink`, `lastchange`. |
| `GET /api/v1/object/device/{ip}/nodes?active_only=true&include=ips` | Every MAC learned on the switch, each with its `ips` when `include=ips`. `include` needs 2.109002 or later. |
| `GET /api/v1/object/vlan/{vlan}/nodes?active_only=true&include=ips` | Every MAC seen in a VLAN, with its IPs. **The best bulk call when AV gear lives on dedicated VLANs.** |

- `{ip}` is the device's canonical IP. Find it with device search.
- `{port}` is the port name, such as `GigabitEthernet1/0/14`. Port names contain `/`. Percent-encode the name; the server URL-decodes it (2.102000 and later).
- Port `up` holds operational-status strings, such as `up`, `down` or `lowerLayerDown`.

```json
[
  {
    "mac": "00:05:a6:12:34:56",
    "switch": "10.40.0.2",
    "port": "GigabitEthernet1/0/14",
    "vlan": "231",
    "active": true,
    "time_first": "2026-08-20 07:58:10.112233",
    "time_recent": "2026-12-23 09:20:00.000000",
    "time_last": "2026-12-23 09:50:00.000000",
    "ips": [ { "mac": "00:05:a6:12:34:56", "ip": "10.40.11.15", "dns": "sci-101-ipcp.av.tallowmere.example", "active": true, "time_last": "2026-12-23 09:50:02.445566" } ]
  }
]
```

## Resolving IP to MAC to switch port

This is the wiki's documented two-step lookup.

1. **IP to MAC:** `GET /api/v1/search/node?q=10.40.11.15&deviceports=false`. Take `macs[].mac`. Prefer `active: true` and the newest `time_last`. One IP can have several MACs over time (DHCP, replaced hardware), so keep them all as candidates.
2. **MAC to port:** `GET /api/v1/search/node?q=00:05:a6:12:34:56&deviceports=false`. Take `sightings[]` (`switch`, `port`, `vlan`).
   - A MAC is learned on every switch along its path, including uplinks. Pick the **edge** port: prefer `active: true` and the newest `time_last`.
   - Drop sightings on uplinks. With `port_context=true` the sighting says so. Otherwise fetch `/object/device/{switch}/port/{port}` and drop ports with `is_uplink: true` or a `remote_ip`.
3. **Bulk (preferred during inventory):** one `GET /api/v1/object/vlan/{vlan}/nodes?include=ips` per AV VLAN, or `/object/device/{ip}/nodes?include=ips` per access switch. This gives MAC, IP, switch and port in one call per VLAN or switch instead of two calls per device.

Normalize MACs before comparing them. NetDisco stores them as Postgres `macaddr` and prints lowercase colon form (**Assumed**, verify).

## Online and offline

NetDisco is an **inventory and topology** source, not a live monitor.

- Node rows change when NetDisco polls the switch forwarding tables (`macsuck`) and the router ARP tables (`arpnip`). Both run on the schedule in the site's `deployment.yml`, typically hourly (**Assumed**, check the site's `schedule`). `active: true` means the MAC was present at the last poll.
- Port `up` reflects the last discover or `macsuck`, not now.

Use NetDisco for MAC, IP, switch, port, VLAN and vendor. Use its state only as a **supporting hint**, never as a primary Online or Offline reading:

- An edge port with `up: "down"`, or a node whose `time_last` is older than two polls, is worth showing in the device detail.
- A NetDisco failure makes its *enrichment* stale, not any device Offline.

## Rate limits and load

- None are documented. NetDisco runs SQL per request, and node searches can be heavy.
- **Assumed** policy:
  - At most 2 requests in flight.
  - Refresh the bulk inventory every few hours, or on demand.
  - During an incident, look up single nodes only for devices that have no MAC yet.
  - Cache the IP-to-MAC and MAC-to-port answers in the local database with their `time_last`.

## Version differences that matter

| Version | Change | Impact on the adapter |
| --- | --- | --- |
| 2.042000 (2019) | API authentication and Swagger UI. | Minimum version for any of this. |
| 2.061001 | Job queue API. | Write endpoints exist; never call them. |
| 2.100000 | Permanent tokens; `Bearer` accepted. | Option A with a permanent key needs this. |
| 2.102000 | `/api/v1/search/device` gains `fields`, `limit` and `offset`. `/api/` answers JSON without an `Accept` header. Port names are URL-decoded. | Below this, search devices with `q`, and always send `Accept`. |
| 2.105003 | Fixes node search returning `null` instead of data (#1649). | On older versions, treat `null` as "no data", not "no match". |
| 2.109000 | **Security:** the device API returned the stored SNMP community in the device object; fixed. Also an SQL injection in `fields`; fixed. | Recommend 2.109000 or later. Never persist or log unknown fields from device objects. |
| 2.109002 | `include=` on the nodes endpoints. JSON `401`/`403` instead of redirects. The nodes endpoints honour `active_only`. | The bulk-with-IPs call needs this. Older versions need separate lookups. |

The adapter's `testConnection()` cannot read a version number from a documented endpoint. **Assumed** approach: try `include=ips` once. On a `400 Bad include` or a missing `ips` key, fall back to the per-node search.

## Confidence and unknowns

| Item | Status | How to verify |
| --- | --- | --- |
| Login, key header and `/logout` behaviour | High (source) | `GET /swagger.json` on the site's install. |
| Endpoint paths and parameters | High (source and wiki) | Same. |
| Exact search response shapes (nesting of `device.dns`, timestamp format, MAC case) | Medium (inferred from serialization code) | Capture one redacted response of each kind on a test install. |
| Timestamp time zone | Unknown | Postgres `timestamp` without zone, probably server local time. Compare one with the NetDisco web UI. |
| Default `macsuck` and `arpnip` schedule | Unknown per site | Read the site's `deployment.yml` `schedule`. |

## Sources

- NetDisco wiki, API page: <https://github.com/netdisco/netdisco/wiki/API>
- NetDisco source at 2.122001 (BSD-3-Clause):
  - [`Web/AuthN.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/Web/AuthN.pm): login, logout and token check.
  - [`Web/Auth/Provider/DBIC.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/Web/Auth/Provider/DBIC.pm): token prefixes and lifetime.
  - [`DB/Result/Virtual/UserRole.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/DB/Result/Virtual/UserRole.pm): the `api` role.
  - [`Web/Plugin/Search/Node.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/Web/Plugin/Search/Node.pm) and [`Search/Device.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/Web/Plugin/Search/Device.pm).
  - [`Web/API/Objects.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/Web/API/Objects.pm).
  - [`Web.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/Web.pm): JSON serialization of search results.
  - [`DB/Result/Node.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/DB/Result/Node.pm), [`NodeIp.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/DB/Result/NodeIp.pm), [`DevicePort.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/DB/Result/DevicePort.pm), [`Device.pm`](https://github.com/netdisco/netdisco/blob/master/lib/App/Netdisco/DB/Result/Device.pm): columns.
  - [`Changes`](https://github.com/netdisco/netdisco/blob/master/Changes): version history.
- Swagger discussion (2019): <https://sourceforge.net/p/netdisco/mailman/message/36675589/>

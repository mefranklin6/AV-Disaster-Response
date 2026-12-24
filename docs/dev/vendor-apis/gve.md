# Extron GlobalViewer Enterprise (GVE)

Back to the [vendor API reference](../vendor-apis.md).

**Confidence: Medium.** The core endpoints and fields are **High**: the maintainer's earlier script used them against a live GVE server. Extron publishes no API reference that we could find. Every other field comes from one third-party open-source client and is unverified.

**Live testing:** a live GVE server with a read-only account is available for testing during development. Live verification of this adapter is in progress; no results are recorded yet. Run the [live-verify checklist](../../data-sources.md#live-verify-checklist) and record the outcome here. Until then, the adapter is tested against the GVE mock server, and anything marked *Observed* or *Assumed* on this page is a hypothesis.

## Labels used on this page

| Label | Meaning |
| --- | --- |
| **Confirmed** | Used by the maintainer's own script ([GVE_Tools `main.py`][gve-tools]) against a live GVE server. |
| **Observed** | Read by a third-party open-source GVE client ([source][third-party]). Not checked by us. |
| **Assumed** | Our proposal where nothing public exists. Verify it on a live system. |

Example JSON on this page is illustrative. The field names carry the information; the values are made up for a fictional campus.

## Base URL

- Form: `https://gve.tallowmere.example`. The API lives under `{base}/GVE/api/`. **Confirmed.**
- GVE_Tools appends `:443` (`{base}:443/GVE/api/...`). The port is optional with `https`.
- Let the user enter only the server root. The adapter appends `/GVE/api/`.
- TLS: many GVE servers present an internal-CA or self-signed certificate. **Assumed.** The adapter supports campus CA import or certificate fingerprint pinning, as the plan requires. There is no "ignore certificate errors" switch.

## Authentication

### Sign in

```http
POST /GVE/api/auth HTTP/1.1
Host: gve.tallowmere.example
Content-Type: application/x-www-form-urlencoded
Accept: application/json

UserName=svc-adr-readonly&Password=<secret>
```

- Form fields `UserName` and `Password`, form-encoded. **Confirmed** (GVE_Tools sends `data={...}` with `requests`).
- The third-party client sends the same two keys as JSON (`Content-Type: application/json`, body `{"UserName": "...", "Password": "..."}`). **Observed.** So the server probably accepts both. Use form encoding, the confirmed form.
- Success: HTTP `200`, and the server sets a session cookie. **Confirmed** (GVE_Tools checks `status_code != 200` and then reuses the `requests.Session` cookie jar).
- **Cookie name: unknown.** Don't depend on it. Keep every `Set-Cookie` from the auth response in a per-adapter cookie jar and send the cookies back on each read. The mock server should use a made-up cookie name so that the adapter can't hard-code one.
- **Failure behaviour: unknown.** GVE_Tools only knows "not 200". A server might answer `401`, a redirect to a login page, or `200` with an error body. **Assumed** adapter rule: sign-in succeeded only when the next `GET /GVE/api/rooms` returns `200` with JSON that has a `Rooms` array. Anything else (`401`, `403`, a `3xx`, HTML, or JSON without `Rooms`) means "not authenticated".
- Session lifetime: unknown. **Assumed:** re-authenticate once when a read gets an auth failure (see above), then retry that read once. If that fails too, report `authenticated: false` and leave its devices **Unknown**.
- Lockout: GVE accounts may be directory accounts, whose lockout policy belongs to the campus. **Assumed.** After a rejected password, don't retry the same password automatically. Wait for the user to re-enter it, or back off for at least 15 minutes.
- `POST /GVE/api/auth` is the only non-GET call this adapter may make. It is on the `ReadOnlyHttpClient` allow-list.

### Sign out

No logout endpoint appears in any public source. **Don't call one.** Drop the cookie jar when the adapter stops. If a live system shows a logout route, document it here before using it.

## Endpoints we call

All are `GET` with the session cookie and `Accept: application/json`. No paging or filter parameters have been observed: each call returns the full list. **Confirmed** for the three core lists.

| Endpoint | Top-level key | Use | Status |
| --- | --- | --- | --- |
| `/GVE/api/rooms` | `Rooms` | Room names and IDs | Confirmed |
| `/GVE/api/devices` | `Devices` | Device type and live connection state | Confirmed |
| `/GVE/api/controllers` | `Controllers` | Controller online state, IP, MAC, model, firmware | Confirmed (IP and online flag); Observed (the rest) |
| `/GVE/api/locations` | `Locations` | Location tree (campus, building) for building matching | Observed, optional |
| `/GVE/api/locations/treeview` | `Locations` | The same tree with rooms nested | Observed, optional |
| `/GVE/api/devices/model/{ModelId}` | `Model` | Device model name | Observed, optional |
| `/GVE/api/devices/manufacturer/{ManufacturerId}` | `Manufacturer` | Device manufacturer name | Observed, optional |

Call the optional model and manufacturer endpoints only once per distinct ID, then cache the result for the session. They are lookups, not status.

### `GET /GVE/api/rooms`

```json
{
  "Rooms": [
    {
      "RoomId": 1042,
      "RoomName": "SCI 101",
      "LocationId": 17,
      "Category": "Classroom",
      "Status": "Active"
    }
  ]
}
```

| Field | Status | Notes |
| --- | --- | --- |
| `RoomId` | Confirmed | Join key with devices and controllers. The type (int or GUID string) is not confirmed: store it as a string. |
| `RoomName` | Confirmed | Free text set by the GVE admin. Feed it to the room-matching pipeline. |
| `LocationId` | Observed | Parent location, usually a building. |
| `Category`, `Status` | Observed | Values unknown. Don't filter on them until verified. |

### `GET /GVE/api/devices`

```json
{
  "Devices": [
    {
      "DeviceId": 88213,
      "RoomId": 1042,
      "ControllerId": 5531,
      "ModelId": 311,
      "DeviceName": "ExampleVendor - PJ-9000 v1.02 (Serial)",
      "DeviceType": "Video_Projector",
      "Status": "Active",
      "ControllerPortType": "Serial",
      "ControllerPortNumber": 1,
      "LiveStatus": {
        "Connection": "Disconnected",
        "Power": "On",
        "DeviceStatus": "Normal",
        "LampHours": 1820,
        "MaxLampHours": 20000,
        "OperationHours": 6100,
        "FilterHours": 400,
        "MaxFilterHours": 5000
      }
    }
  ]
}
```

| Field | Status | Notes |
| --- | --- | --- |
| `DeviceType` | Confirmed | Values seen in a real config: `Video_Projector`, `Switcher`, `Scaler`, `Matrix_Switcher`. The setting "Device types to watch" (GVE_Tools' `Device_Types`) filters on this. |
| `Status` | Confirmed | `"Active"` means monitored. Other values are unknown. |
| `LiveStatus.Connection` | Confirmed | `"Connected"` or `"Disconnected"`. Other values are possible but unseen. |
| `RoomId` | Confirmed | |
| `DeviceId`, `ControllerId`, `ModelId` | Observed | `ControllerId` links a device to its controller. |
| `DeviceName` | Observed | The third-party client parses it as `Manufacturer - Model vFirmware (...)`. That format is **not** guaranteed. Show it as-is and don't parse firmware out of it in v1. |
| `ControllerPortType`, `ControllerPortNumber` | Observed | How the device connects to the controller, such as a serial or IR port. |
| `LiveStatus.Power`, `.DeviceStatus`, lamp and filter hours | Observed | Value sets unknown. Show them as raw text; don't drive status from them in v1. |

**Not available:** device IP address and device MAC address. GVE_Tools notes that "IP address of devices connected to processors are not provided by GVE". **Confirmed** by the maintainer. NetDisco or a ping sweep can supply them.

### `GET /GVE/api/controllers`

```json
{
  "Controllers": [
    {
      "ControllerId": 5531,
      "ControllerName": "SCI-101-IPCP",
      "Status": "Active",
      "RoomId": 1042,
      "IsOnline": false,
      "NetworkSettings": {
        "IPAddress": "10.40.11.15",
        "HostName": "sci-101-ipcp",
        "GatewayIPAddress": "10.40.11.1",
        "SubnetMask": "255.255.255.0",
        "IsDhcpEnabled": false
      },
      "MacAddress": "00-05-A6-12-34-56",
      "ControllerType": "ControlProcessor",
      "ModelName": "IPCP Pro 250",
      "PartNumber": "60-0000-01",
      "FirmwareVersion": "3.11.0003-b001"
    }
  ]
}
```

| Field | Status | Notes |
| --- | --- | --- |
| `RoomId` | Confirmed | |
| `IsOnline` | Confirmed | Boolean. |
| `NetworkSettings.IPAddress` | Confirmed | |
| `ControllerId`, `ControllerName`, `Status` | Observed | |
| `NetworkSettings.HostName`, `.GatewayIPAddress`, `.SubnetMask`, `.IsDhcpEnabled` | Observed | |
| `MacAddress` | Observed | Separator and case unknown. Normalize before de-duplication. |
| `ModelName`, `PartNumber`, `FirmwareVersion`, `ControllerType` | Observed | Supports the "same model or firmware" pattern hint for controllers. |

### `GET /GVE/api/locations` (optional)

```json
{
  "Locations": [
    { "LocationId": 3, "LocationName": "Main Campus", "ParentLocationId": null, "Status": "Active" },
    { "LocationId": 17, "LocationName": "Science Hall", "ParentLocationId": 3, "Status": "Active" }
  ]
}
```

**Observed.** The third-party client treats the room's location as the building and that location's parent as the campus. The tree depth is set by each GVE admin, so treat location names as alias candidates for the review queue, not as fact.

### Model and manufacturer lookups (optional)

```json
{ "Model": { "ModelId": 311, "ModelName": "PJ-9000", "ManufacturerId": 12 } }
```

```json
{ "Manufacturer": { "ManufacturerId": 12, "ManufacturerName": "ExampleVendor" } }
```

**Observed.** This is the only structured source of device model we know of. There is no structured device firmware field.

## Online and offline

| Reading | ADR state |
| --- | --- |
| Device `Status != "Active"` | Not tracked. Skip it, as GVE_Tools does. |
| Device `LiveStatus.Connection == "Connected"` | Online |
| Device `LiveStatus.Connection == "Disconnected"` | Offline |
| Device `LiveStatus` missing, or another value | Unknown |
| Controller `IsOnline == true` | Online |
| Controller `IsOnline == false` | Offline |
| Controller `IsOnline` missing | Unknown |
| Auth fails, the server is unreachable, or a list is missing its top-level key | Every GVE identity is **Unknown**, never Offline |

**Assumed, verify live:** when a controller is offline, GVE cannot poll the devices behind it, so their `LiveStatus` is probably stale. Proposed rule: a device whose `ControllerId` belongs to an offline controller is **Unknown** with the reason "controller offline". The controller itself carries the Offline state. GVE_Tools counted both, so confirm what GVE actually reports before deciding.

## Rate limits and polling

- No rate limits are documented. **Assumed** policy:
  - One request at a time.
  - Sign in once per session.
  - Poll every 2 minutes normally and every 30 seconds during an incident (the app's defaults; both are settings).
  - Fetch the optional lookups once per session.
- The lists are unpaged, so a large estate returns large bodies. Use a timeout of 60 seconds or more for `/devices`.

## Confidence and unknowns

| Item | Status | How to verify on a live system |
| --- | --- | --- |
| Endpoint paths, `Rooms`/`Devices`/`Controllers` keys, the fields GVE_Tools used | High | Used live by GVE_Tools, not yet by this adapter. Re-check on the current GVE version. |
| Login accepts JSON as well as a form | Medium | Send both against a test account. Expect `200` for each. |
| Response to a failed login | Unknown | Use a wrong password **once** on a test account. Record the status code, headers and body shape. |
| Session cookie name, lifetime and idle timeout | Unknown | Inspect `Set-Cookie`. Poll `/rooms` hourly until it fails. |
| Logout endpoint | Unknown | Ask Extron, or watch the browser's network tab while signing out of the GVE web UI. Don't call it until it is documented here. |
| Observed fields (device, controller, location, model, manufacturer) | Medium | Save one redacted record of each type and compare the field names with this page. |
| `Status` and `LiveStatus` value sets | Unknown | Count the distinct values across the whole estate. |
| Devices behind an offline controller | Unknown | Unplug a lab controller, then read `/devices` for its room. |
| ID types (int or string) | Unknown | Look at the raw JSON. The adapter stores IDs as strings either way. |
| Paging on large estates | Unknown | Compare the record count with the GVE UI totals. |
| API version differences across GVE releases | Unknown | Record the GVE version from the GVE web UI's About page with each verification. |

## Sources

- Maintainer's earlier script, which used these endpoints against a live server: [GVE_Tools `main.py`][gve-tools] and [`Config.json.example`](https://github.com/mefranklin6/GVE_Tools/blob/main/Config.json.example) (MIT).
- Third-party open-source GVE client, for the *Observed* fields: [`scheduler_tasks.py`][third-party], [`authentication.py`](https://github.com/itsliammai/UofM-AV-Devices-Tool/blob/main/backend/devices/core/authentication.py), [`utils.py`](https://github.com/itsliammai/UofM-AV-Devices-Tool/blob/main/backend/devices/utils.py).
- Extron's product pages mention "a custom REST API" for reporting but publish no endpoint reference. The pages also blocked automated fetches when we tried: [GlobalViewer Enterprise](https://www.extron.com/product/software/globalviewerentprt).

[gve-tools]: https://github.com/mefranklin6/GVE_Tools/blob/main/main.py
[third-party]: https://github.com/itsliammai/UofM-AV-Devices-Tool/blob/main/backend/devices/core/scheduler_tasks.py

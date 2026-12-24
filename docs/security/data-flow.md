# Data flow

This page shows where AV-Disaster-Response gets its data, where it keeps it, and where it goes. The diagram has a text equivalent below it.

For the exact requests, see [Network calls](network-calls.md). For what is stored and for how long, see [Data inventory](data-inventory.md).

## Diagram

```mermaid
flowchart LR
  subgraph Campus["Campus systems (read only)"]
    GVE["Extron GVE"]
    AVSM["AV-System-Metrics"]
    ND["NetDisco"]
    ASTRA["Astra Schedule 8"]
    HOSTS["Hosts in configured subnets"]
    DNS["Campus DNS"]
  end

  subgraph Public["Public services (no credentials)"]
    OSM["OpenStreetMap tiles<br/>or campus tile server"]
    OVP["Overpass API<br/>(setup only)"]
    IEEE["IEEE vendor lists<br/>(user-started)"]
  end

  subgraph PC["Commander's PC, Windows user profile"]
    FILES["Schedule CSV / ICS files"]
    subgraph App["AV-Disaster-Response"]
      ADAPT["Source adapters<br/>ReadOnlyHttpClient"]
      SCAN["Ping, ARP, reverse DNS"]
      CORE["Merge, match, fuse,<br/>detect, prioritise, plan"]
      UI["Screens"]
    end
    SEC[("flutter_secure_storage.dat<br/>DPAPI")]
    DB[("adr_local.db<br/>SQLite3 Multiple Ciphers")]
    TILES[("tile_cache")]
    OUI[("oui folder")]
    OUT["Files the commander saves:<br/>config export, after-action report"]
    CLIP["Clipboard"]
  end

  GVE -- "rooms, devices, controllers" --> ADAPT
  AVSM -- "room and device status, events" --> ADAPT
  ND -- "IP to MAC, switch ports" --> ADAPT
  ASTRA -- "today's bookings, no names" --> ADAPT
  FILES -- "bookings, names dropped" --> ADAPT
  HOSTS -- "echo replies, ARP" --> SCAN
  DNS -- "PTR names" --> SCAN
  SEC -- "source secret, DB key" --> ADAPT
  ADAPT -- "sign-in, read requests" --> Campus
  ADAPT --> CORE
  SCAN --> CORE
  CORE <--> DB
  CORE --> UI
  OSM -- "tile images" --> TILES
  TILES --> UI
  OVP -- "building outlines" --> CORE
  IEEE -- "CSV files" --> OUI
  OUI --> SCAN
  UI -- "drafted messages" --> CLIP
  UI --> OUT
```

## Text equivalent

### Into the app

1. **Extron GVE** sends room, device and controller lists after the app signs in. The password comes from secure storage.
2. **AV-System-Metrics** sends room and device status over a live event stream, authorised by a bearer token from secure storage.
3. **NetDisco** sends IP-to-MAC mappings, switch ports and DNS names for the subnets, VLANs and addresses the source names. The API key or password comes from secure storage.
4. **Astra Schedule 8** sends today's room bookings, and once a day the day before for bookings that run past midnight: time, room, activity type, event type and headcount. The query never asks for person fields.
5. **Schedule files** (CSV or ICS) chosen by the commander are read from disk. Only room, time, event type and headcount are kept; names, titles and descriptions are dropped as the file is parsed.
6. **Hosts in configured subnets** answer pings, and hosts on the PC's own subnet answer ARP. **Campus DNS** answers reverse lookups during a sweep.
7. **Public services**, carrying no credentials:
   - map tile images from OpenStreetMap or the campus tile server, while a map is on screen;
   - building outlines from the Overpass API, only when the commander imports them during setup;
   - IEEE MAC vendor lists, only when the commander downloads them.

### Inside the app

1. Adapters send requests through `ReadOnlyHttpClient`, which allows only reads and the listed sign-in endpoints.
2. The core merges identities from every source into one device list, matches devices to rooms and buildings, fuses status, detects incidents, ranks rooms by schedule and plans technician routes.
3. Everything is saved in the encrypted database `adr_local.db`. Its key and the source secrets are in `flutter_secure_storage.dat`, encrypted with DPAPI for the Windows user.
4. Map tiles are cached in `tile_cache` and vendor lists in `oui`, both in the app data folder. Neither holds credentials.

### Out of the app

1. **To vendor systems:** only sign-in requests and reads. Nothing that changes data. NetDisco gets one sign-out in login mode, to revoke the key the app obtained.
2. **To the clipboard:** drafted messages, when the commander copies them. The commander sends them with their own tools.
3. **To files the commander saves:** a configuration export without secrets, and an after-action report in Markdown or CSV.
4. **Windows notifications:** source names and counts only, such as "41 devices offline in 3 buildings".
5. Nothing else. No telemetry, no update checks, no messages sent on the commander's behalf.

## Trust boundaries

| Boundary | What crosses it | Control |
| --- | --- | --- |
| PC and campus systems | Sign-in and read requests out; inventory, status and bookings in | `ReadOnlyHttpClient`, TLS always verified, per-source secrets |
| PC and public services | Tile, Overpass and vendor-list requests out; images, outlines and CSV in | HTTPS only, no credentials, response checks |
| PC and local network | ICMP echo, ARP and DNS | Rate limits, user-started sweeps, sign-off prompt |
| App and files | Schedule files, imported configuration and vendor lists in; exports out | Parsers that drop person data, size limits, no secrets in exports |
| App and the Windows user profile | Database, secrets file, caches | Encryption at rest for the database and secrets |

Source in code: `packages/adr_sources/lib/src/`, `packages/adr_netscan/lib/src/`, `app/lib/services/`, `app/lib/data/`, `app/lib/secrets/`.

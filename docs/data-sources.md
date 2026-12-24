# Data sources

This guide covers each v1 data source: how well it is tested, what it reads, its settings and the account it needs. Add sources in the setup wizard (step 4) or in **Settings > Data sources**.

Examples use Tallowmere University, the fictional campus from the mock servers.

## Test status

| Source | Kind | Test status |
| --- | --- | --- |
| [Extron GVE](#extron-gve) | Devices | Available for live testing; live verification in progress |
| [AV-System-Metrics](#av-system-metrics) | Devices | Available for live testing; live verification in progress |
| [NetDisco](#netdisco) | Devices (enrichment) | Built from vendor docs; tested against mock servers only |
| [Astra Schedule 8](#astra-schedule-8) | Schedule | Built from vendor docs; tested against mock servers only |
| [Ping and subnet scan](#ping-and-subnet-scan) | Devices | Tested on a developer PC against loopback and fakes; not yet run on a live campus subnet |
| [CSV and ICS schedule files](#csv-and-ics-schedule-files) | Schedule | Fully testable with files |

During development, only Extron GVE and AV-System-Metrics are available for live testing. A source counts as live-tested only once its live checks have been run and recorded, such as the [GVE live-verify checklist](#live-verify-checklist). For GVE and AV-System-Metrics that work is in progress; until it is recorded, they are tested against the fake servers in `tools/mock_servers`, like NetDisco and Astra.

"Tested against mock servers only" means the adapter follows the vendor's public documentation and passes tests against the fake servers. It has not been run against a real server. Expect to adjust settings, and please report what you find.

## Rules for every source

### Read-only

The app only reads. Every request to a source's server passes through one HTTP client that allows `GET` and `HEAD`, plus each source's own sign-in request. It blocks any path that names a destructive action, such as reboot, delete or power, for every source. Settings, devices and schedules on your systems are never changed.

Signing out is allowed only when it ends the app's own session. A key or token you supplied is never revoked.

### Accounts and secrets

- Use a dedicated, read-only account for each source, named for this app, so it can be revoked on its own.
- Passwords, tokens and keys are saved in the app's secure storage file under your Windows profile, encrypted with Windows DPAPI so that only your Windows account can read it. It is not Windows Credential Manager. They never go into the configuration, logs, exports or error messages.
- Server addresses must not contain a user name, password or token. The form refuses an address with `user:pass@`, or with anything after `?` or `#`.
- A saved secret is sent only to the server it was entered for. Changing a source's address clears its secret until you enter it again.

For a checklist to hand to the teams who create the accounts, see [service-accounts.md](security/service-accounts.md). Every request the app sends is listed in [network-calls.md](security/network-calls.md).

### TLS

Certificates are always verified. There is no option to ignore certificate errors.

Each HTTPS source has **Certificate settings (optional)**:

- **Campus certificate authority (PEM):** paste the CA certificate as PEM text. It is trusted in addition to the Windows trust store. Use this for an internal CA, or for the CA that AV-System-Metrics creates in self-signed mode. Option key: `caCertificatePem`.
- **Pinned certificate fingerprints (SHA-256):** one per line. A certificate is accepted only when normal checks fail and its SHA-256 fingerprint matches. Use this for a device or server with a self-signed certificate. Option key: `tlsPinnedSha256`.

Neither value is a secret.

### What Unknown means

When a source cannot be read, its devices read **Unknown**, never Offline. This happens when:

- the server can't be reached, times out or answers with a server error,
- the sign-in or token is rejected,
- the answer can't be read, or a live link goes stale.

The Status screen names the failing source. Devices that another working source also reports keep that source's reading. A failing schedule source keeps the bookings it supplied earlier today.

### Option keys

The settings on each form are stored as option keys in the source's configuration. The keys are listed below so you can review an exported configuration or set an option that has no field on the form, such as Astra's `pageSize`. To change one, export the configuration from **Settings > Data and privacy**, edit it, and import it again. The import shows a preview first. Exports never contain secrets.

### Polling

Each kind of source has its own interval, normally and during an incident. Change them in **Settings > Polling**.

| Source | Normal | During an incident |
| --- | --- | --- |
| GVE | 2 min | 30 s |
| AV-System-Metrics | 1 min (live updates in between) | 15 s |
| NetDisco | 10 min | 2 min |
| Ping | 5 min | 1 min |
| Astra Schedule 8 | 30 min | 10 min |
| Schedule file | 1 hour | 1 hour |

## Extron GVE

**Test status:** available for live testing; live verification in progress. Results are recorded against the [live-verify checklist](#live-verify-checklist) below. Until then, the adapter is tested against the GVE mock server.

Reads rooms, devices and controllers from Extron GlobalViewer Enterprise, with each device's live connection state.

### What it reads

| Request | Why |
| --- | --- |
| `POST /GVE/api/auth` | Sign in with form fields `UserName` and `Password`. The only non-`GET` request. |
| `GET /GVE/api/rooms` | Room names |
| `GET /GVE/api/devices` | Devices, type and live connection state |
| `GET /GVE/api/controllers` | Controllers: online state, IP, MAC, model and firmware |
| `GET /GVE/api/devices/model/{id}` and `/devices/manufacturer/{id}` | Model and maker names, once per ID, at most 100 per poll. Only with **Look up device models** on. |

Requests go one at a time. The session cookies stay in memory only. GVE has no documented sign-out, so the app never calls one.

### Settings

| Field | Option key | Default | Notes |
| --- | --- | --- | --- |
| Server address | (address) | | The server root, such as `https://gve.tallowmere.example`. A trailing `/GVE/api` is accepted. |
| GVE user name | `username` | | Required. |
| GVE password | (secret) | | Saved in secure storage. |
| Device types to include | `deviceTypes` | all | GVE device types, such as `Video_Projector`. |
| Rooms to leave out | `ignoreRooms` | none | GVE room names. Case, spaces, hyphens and underscores are ignored. |
| Report controllers as devices | `includeControllers` | on | Controllers are always read, because their state decides whether their devices can be read. |
| Look up device models | `lookupModels` | on | Turn off if the server does not offer the model lookups. |

### How states are read

- Device `Connected` is Online, `Disconnected` is Offline, anything else is Unknown.
- Controller online is Online, offline is Offline.
- A device behind an offline controller is **Unknown**. GVE reads devices through their controller, so its last reading is stale. The controller carries the Offline state.
- Devices whose GVE status is not `Active` are not tracked.

### Account

- Use a read-only GVE service account.
- GVE accounts may be directory accounts with a lockout policy. After GVE rejects a password, the app does not send that password again on its own for 15 minutes. **Test connection** is turned off after a rejected sign-in until you change the user name or password.

### Live-verify checklist

Run these once against your GVE server with the read-only account, and record the GVE version from its About page.

1. **Test connection** with the right password. It reads Connected.
2. Test with a wrong password **once**. It reads Sign-in rejected. Don't test again until you fix the password: every rejected sign-in counts toward the account's lockout.
3. If the server answers a read with a redirect (`3xx`) or an HTML page, the app treats that as "not signed in", never as data. It signs in once more and retries once. A second refusal reads Sign-in rejected.
4. Compare the device and room counts with the GVE web UI.
5. If the **Rooms & devices** screen shows no model names, turn **Look up device models** off and check that polls still succeed.
6. Unplug a lab controller. Its devices should read Unknown and the controller Offline.
7. Leave the app polling for a few hours. Polls should keep succeeding as the session expires and is renewed.

## AV-System-Metrics

**Test status:** available for live testing; live verification in progress. Until results are recorded, the adapter is tested against the AV-System-Metrics mock server.

Reads room presence and device state from an AV-System-Metrics v2 server, with live updates over a server-sent event stream.

### What it reads

| Request | Why |
| --- | --- |
| `GET /health`, `GET /api/v1/info` | Connection test |
| `GET /api/v1/status/clients` | Every room's presence and device counts |
| `GET /api/v1/status/attention` | Open attention items, which name each disconnected device |
| `GET /api/v1/status/clients/{clientname}` | One room's device detail. Only with **Read every room's device detail** on. |
| `GET /api/v1/stream` | Live updates |

The app uses an API token only. It never calls the server's `/auth/...` sign-in paths, and it never sends a `POST`. It keeps at most 3 requests in flight, the server's limit per token.

### Settings

| Field | Option key | Default | Notes |
| --- | --- | --- | --- |
| Server address | (address) | | Such as `https://avsm.tallowmere.example:8443`, or the reverse proxy address. |
| API token | (secret) | | Saved in secure storage. |
| Client names are control processor hostnames | `clientNamesAreHostnames` | off | Turn on when AVSM clients are named after the control processor's hostname, so devices de-duplicate with other sources. |
| Read every room's device detail on each poll | `loadRoomDetails` | off | One request per room, spaced out. Names connected devices too. Meant for small installations. |
| Seconds without fresh status before readings count as unknown | `staleAfterSeconds` | 180 | |

### How states are read

- Room presence online or offline, and each device `Connected` or `Disconnected`.
- Without room detail, a device appears once an attention item has named it, and stays tracked after that.
- A room that stops reporting cannot vouch for its devices. A device it last reported `Connected` reads Unknown at once. A device it last reported `Disconnected` stays Offline until that reading is older than the stale time (default 3 minutes), then reads Unknown, so a silent room never keeps devices Offline.
- If the live stream drops, the source reads Degraded at once. After the stale time with no fresh status, its devices read Unknown.
- A missing API token reads **Misconfigured**, not Sign-in rejected: enter the token in setup.

### Account

- An AVSM admin creates a token for this app on the server: `avsm-api token create --name "AV-Disaster-Response <PC name>"`. It can be revoked on its own.
- If the server limits callers by network (`API_ALLOWED_NET`), add the commander PC's address.
- If the server runs in self-signed mode, paste its CA certificate into **Campus certificate authority (PEM)**.

## NetDisco

**Test status:** built from vendor docs; tested against mock servers only.

NetDisco fills in what the AV systems don't know: MAC addresses for devices on routed subnets, the switch port each device is patched into, and DNS names. It is an inventory, not a live monitor, so it never reports a device Offline.

### What it reads

Every request is a `GET`, plus `POST /login` in login mode. Every query is bounded by your settings; the app never lists the whole network.

| Request | Why |
| --- | --- |
| `GET /api/v1/search/device?ip=<subnet>` | Network switches with an interface in each subnet, paged |
| `GET /api/v1/object/device/{ip}/nodes` | Nodes learned on those switches, when no VLANs are set |
| `GET /api/v1/object/vlan/{vlan}/nodes` | Nodes in each AV VLAN, one call per VLAN |
| `GET /api/v1/object/device/{ip}` | A switch's name |
| `GET /api/v1/search/node?q=...` | Look up one IP or MAC |
| `GET /api/v1/object/device/{ip}/port/{port}` | Skip uplink ports when placing a MAC |

The app also asks NetDisco for MAC addresses with `GET /api/v1/search/node`:

- for any device another source knows only by IP;
- after a subnet sweep you start, for the hosts whose MAC address ARP did not find. It asks about at most 512 hosts a sweep, 64 per lookup.

### Signing in

There are two modes.

- **API key from the NetDisco admin** (`authMode: apiKey`, the default). The admin runs `netdisco-do getapikey -e <user>`, or adds `-p permanent` for a key that does not expire (NetDisco 2.100000 and later, with `allow_permanent_tokens: true` in its `deployment.yml`). The app sends the key and **never signs out**, because NetDisco's `/logout` would destroy your key. A session key expires after an hour by default, so prefer a permanent key, and ask the admin to limit it to the commander PC's address with a `token_acl`.
- **User name and password** (`authMode: login`). The app signs in with `POST /login`, renews the session every 45 minutes, and signs out with `GET /logout` when it stops. If NetDisco returns the user's permanent key, the app does not sign out.

**In login mode, use a NetDisco user that only this app uses.** NetDisco gives each user one key at a time. Signing in as a user that someone else is already signed in as can return that same key, and the app's sign-out would then revoke it for them too.

### Settings

| Field | Option key | Default | Notes |
| --- | --- | --- | --- |
| Server address | (address) | | Such as `https://netdisco.tallowmere.example`. Keep any path prefix. |
| Sign-in | `authMode` | `apiKey` | `apiKey` or `login`. |
| API key, or user name and password | (secret) | | Saved in secure storage. |
| Subnets to read | `subnets` | none | AV subnets, such as `10.40.11.0/24`. None larger than a /16. |
| VLANs to read | `vlans` | none | AV VLANs. Fewer requests than reading each switch. |
| Tenant | `tenant` | none | Only for multi-tenant servers. Calls go to `/t/<tenant>/api/v1`. |
| Report recently seen devices as online | `reportOnline` | off | See below. |
| Include network switches as devices | `includeSwitches` | off | |
| | `ips`, `macs` | none | Addresses looked up on every poll, 64 at most together. |
| | `freshnessMinutes` | 120 | How recent a sighting must be for `reportOnline`. |
| | `pageSize` | 100 | Rows per device-search page, 10 to 1000. |
| | `maxConcurrentRequests` | 2 | 1 to 4. NetDisco runs database queries for each request. |
| | `maxRequestsPerPoll` | 200 | 10 to 5000. A poll that reaches it stops and reports partial data. |
| | `timestampsUtc` | off | NetDisco prints times with no time zone. Off reads them as this PC's local time. Turn on if your NetDisco server stores UTC. |

With no subnets, VLANs, IPs or MACs, a poll reads nothing, and NetDisco only answers the app's MAC lookups.

### Online and offline

NetDisco's data is as old as its last switch poll, usually an hour. A device that lost power a minute ago still looks active there.

- With **Report recently seen devices as online** off (the default), NetDisco reports no state at all. It cannot contradict a live source during an outage.
- With it on, a device that is active and was seen within `freshnessMinutes` is Online. Anything else is Unknown.
- NetDisco never reports a device Offline.

### Account

- A plain NetDisco user is enough. It needs the `api` role, which every user with a valid key gets. Don't use an `admin` or `port_control` user: admin keys can call write endpoints.
- If your site uses `no_auth`, `trust_remote_user` or `trust_x_remote_user`, that identity overrides keys. Check with the NetDisco admin.

## Astra Schedule 8

**Test status:** built from vendor docs; tested against mock servers only.

Reads today's room bookings from Ad Astra's Astra Schedule 8.

### What it reads

| Request | Why |
| --- | --- |
| `POST ~api/logon` or `POST Logon.ashx` | Sign in with a JSON user name and password. The only non-`GET` request. |
| `GET ~api/calendar/calendarList` | One day of bookings, and a one-row query to confirm the session |

The app asks only for start, end, building, room, activity type, event type, state and headcount. It never requests instructor, customer, contact or title fields, and drops any column the server sends unasked. Astra's Entity API (`~api/entity`), which can change data, is blocked outright. So are paths that name instructors, people, customers or contacts.

Astra has no documented sign-out. The app drops its session cookies when it stops.

### Settings

| Field | Option key | Default | Notes |
| --- | --- | --- | --- |
| Server address | (address) | | The instance URL with its folder, such as `https://schedule.tallowmere.example/Astra/`. |
| Astra user name | `username` | | Required. |
| Astra password | (secret) | | Saved in secure storage. |
| Sign-in method | `signInPath` | `~api/logon` | Choose `Logon.ashx` for older servers. |
| Activity types to read | `activityTypeCodes` | `1, 2` | `1` is a class section, `2` an event. Some sites may also need `130` (ad hoc reservations). |
| Event states to keep | `eventStates` | all | Such as `Scheduled`. |
| | `pageSize` | 5000 | Rows per request. |
| | `userAgent` | `AV-Disaster-Response/<version>` | Set only if sign-in succeeds but every query is sent back to the sign-in page. Some ASP.NET servers treat an unknown User-Agent as a client without cookies. |

### Limits to know

- **Time zone.** Astra gives times as campus wall-clock time with no time zone. The app reads them as this PC's local time, so **the commander PC must be set to the campus time zone.**
- **Event states.** `eventStates` filters events only (activity type 2). Class sections are always kept, whatever their state.
- **Overnight bookings.** Astra returns bookings by start date. Once a day the app also reads the day before and keeps only the bookings that run past midnight, so an overnight booking is not missed. No Astra option is needed.
- **Large days.** If Astra has more rows for the day than the app read (10 pages of `pageSize`), the app shows a warning. Rows are never dropped silently.
- **Astra down.** The app keeps the bookings it read earlier today, even across a restart, and Rooms & devices says the priorities use the schedule as of that read.

### Account

- Ask the Astra admin for a dedicated **local** account. Sites that use single sign-on need a non-SSO account for the API.
- Give it the narrowest role Astra offers. Astra's API does not limit calls by role, so the read-only rule is enforced by the app, but a narrow role limits harm if the account is ever used in the web UI.
- After Astra rejects a password, the app waits 30 minutes before trying the same password again, in case the account has a lockout policy.

## Ping and subnet scan

**Test status:** tested on a developer PC against loopback and fakes; not yet run on a live campus subnet.

The app pings the hosts in a saved network baseline, which finds devices that no other source knows.

> **Get sign-off from your network and security teams before you sweep or ping.** Pinging many hosts can look like a scan to an intrusion detection system. Sweep only the subnets they approve.

### How it works

It performs the following:

1. On the **Network** screen, you add your AV subnets and confirm the sign-off.
2. You start a sweep. By default it pings at most 50 addresses a second, with at most 32 pings in flight. You can change both on the **Network** screen (**Requests per second**, up to 200, and **Pings at once**, up to 64); they are saved on this PC. Subnets larger than a /20 need an extra confirmation, and nothing larger than a /16 is allowed.
3. For each host that answers, it looks up the MAC address, the hostname (reverse DNS) and the maker (the MAC vendor list). MAC addresses come from ARP on this PC's own subnet. For other hosts they come from the [NetDisco](#netdisco) source, when one is set up and turned on, for at most 512 hosts a sweep. Without NetDisco their MAC addresses are unknown, and the Network screen says so. The hosts-found table marks each MAC address that came from NetDisco.
4. You save the result as a baseline, and later compare new sweeps with it. **Ignore** on a comparison row hides that difference for that baseline. It is saved on this PC and lasts across sweeps until you choose **Stop ignoring**, or **Stop ignoring all**.
5. Under **Ping monitoring**, you turn on **Monitor these hosts by ping** for the baseline. The ping source then pings its hosts on every poll, except hosts you retired and hosts another source already covers.

No administrator rights are needed. Demo mode refuses sweeps and ping sources.

### Settings

| Field | Option key | Default |
| --- | --- | --- |
| Baseline to ping | `baselineId` | the first saved baseline |
| Gateway address to check first | `gatewayIp` | this PC's default gateway |
| Missed polls before a host reads Offline | `missThreshold` | 2 |
| Pings in flight at once | `concurrency` | 32 |
| Pings per second | `packetsPerSecond` | 50 |
| Ping timeout in milliseconds | `timeoutMs` | 1000 |
| | `allSilentMinimumHosts` | 3 |

### Online, Offline and Unknown

- A host is Offline only after `missThreshold` polls in a row without a reply.
- Before each poll the app pings the gateway. If the gateway is silent, or this PC has no network, every host reads Unknown and the source reads Degraded. A local network problem is never reported as a campus outage.
- If your gateway doesn't answer ping, set `gatewayIp` to an address that does, such as a core switch.
- With no gateway to check, a poll where none of at least `allSilentMinimumHosts` hosts answers is treated the same way.

### MAC vendor list

The maker of a device comes from the first digits of its MAC address, using the IEEE MAC registry. The registry is **not bundled** with the app. Choose **Download vendor list from IEEE** on the **Network** screen to fetch the four IEEE files over HTTPS, or **Load from file** to use files you downloaded yourself. The app never downloads them on its own. See [tools/oui/README.md](../tools/oui/README.md).

## CSV and ICS schedule files

**Test status:** fully testable with files. The CSV presets for vendor exports are unverified guesses.

Reads today's bookings from a schedule export: a CSV file, or an iCalendar (ICS) file. The file can be on this PC or a shared drive. The app reads it again every hour. As with Astra, bookings from the day before that run past midnight are kept.

Only the room, start, end, event type and headcount are kept. Every other column or property is dropped before anything is stored, shown or logged.

### Settings

| Field | Option key | Notes |
| --- | --- | --- |
| Schedule file | `path` | Such as `C:\Schedules\today.csv`. |
| File type | `format` | `csv` or `ics`. Blank decides from the extension: `.ics` and `.ical` are ICS, anything else CSV. |
| Column mapping | `csvMapping` | CSV only. Set on the form. |
| | `csvPreset` | CSV only. A preset used when no mapping is saved. |
| Use CATEGORIES as the event type | `useCategories` | ICS only. On by default. |

### CSV column mapping

Choose the file, then **Read columns**. The app guesses the mapping from the header row and shows a preview.

| Field | Required | Notes |
| --- | --- | --- |
| Location | Yes, or Building and Room | The whole room name, such as `SCI 124` or `Science Hall - 124`. |
| Building and Room | Yes, or Location | Joined as `<building> <room>`. |
| Date | When Start and End hold only a time | |
| Start, End | Yes | A date and time, a time only, or minutes after midnight (such as `480`). |
| Event type | No | Such as Class, Exam or Meeting. |
| Headcount | No | A whole number. |

- **Presets:** Generic, 25Live report export, 25Live Publisher CSV and Astra report export. The vendor presets are unverified guesses at header names. Check the mapping in the preview.
- **Formats:** month-first dates such as `1/25/2027`, ISO dates, and 12-hour or 24-hour times such as `8:00 AM`, `08:00` or `0800`. Day-first dates are offered when the file needs them.
- **Encoding:** UTF-8, with or without a byte-order mark, or Windows-1252 (Excel's "CSV"). Comma, semicolon and tab delimiters all work.
- **Names:** columns that may hold names, such as `Instructor`, `Organizer` or `Event Name`, are listed in the preview under **Not imported**: "These columns may contain names and will not be imported".
- **Not supported:** rows that describe a repeating meeting pattern (such as `MWF 9:00`) instead of one occurrence. The import flags them.
- The preview, and every read after setup, accepts files up to 20 MB.

### ICS fields

Read from each event: `LOCATION`, `DTSTART`, `DTEND` or `DURATION`, `RRULE`, `RDATE`, `EXDATE`, `RECURRENCE-ID`, `STATUS`, and `CATEGORIES` when the switch is on. `UID` is kept only as a hash, to pair changed instances with their series.

Never read: `SUMMARY`, `DESCRIPTION`, `COMMENT`, `ORGANIZER`, `ATTENDEE`, `CONTACT`, `URL`, `ATTACH` and every `X-` property.

- Recurring events are expanded for the day, with changed and excluded instances applied.
- Cancelled events and all-day events are skipped.
- Times in UTC (`Z`) are exact. Times with a `TZID`, and floating times, are read as this PC's local time. **The commander PC must be set to the campus time zone.**

## Building alias CSV

A local file, not a data source. Import it in **Settings > Room matching > Import aliases from CSV**. The app reads it once when you import it and makes no network calls.

The file:

- Comma, tab or semicolon separated. UTF-8, UTF-16 with a byte order mark (Excel "Unicode Text"), or Windows-1252. Up to 4 MB, 1,000,000 characters and 5,000 rows.
- Blank lines and lines starting with `#` are skipped. Quoted cells may hold separators.
- Header names ignore case, spaces, `_` and `-`:
  - `ID` or `Building ID`: the building's ID.
  - `Name` or `Building name`: its full name.
  - `Building` or `Bldg`: its ID, acronym or full name.
  - `Acronym`, `Code`, `Building code`, `Abbreviation` or `Short name`: its acronym.
  - `Alias`, `Aliases`, `AKA`, `Other names` or `Alternate names`, optionally numbered (`Alias 2`): aliases. There may be several alias columns.
- Other columns are ignored. The preview names them but never shows their values.
- Without a header, column 1 names the building, column 2 is its acronym, and every further column holds aliases. The separator is the one whose first column names your buildings, so a comma-separated file can hold several aliases separated by semicolons in one cell.
- Several aliases in one cell are separated by `;` or `|` (only `|` in a semicolon-separated file).

For example:

```csv
Building,Acronym,Aliases
Science Hall,SCI,Science; SCNC
Alder Library,LIB,Library | Alder
```

What the import does:

- Rows are matched to the buildings you already set up, by ID, acronym or name. Case, spaces and punctuation do not matter.
- An acronym is set only if the building has none; otherwise it is added as an alias.
- A spelling the building already has is skipped. A spelling that already names another building is skipped and listed as a problem.
- Aliases need at least one letter A to Z or digit; room matching ignores other characters.
- Rows that match no building are listed. No buildings are created.
- Nothing is saved until you choose **Apply** in the preview.

## Planned sources

These sources are planned but not in v1:

- **Crestron XiO Cloud**
- **Q-SYS Reflect**
- **25Live.** Schedule exports from 25Live already work through [CSV and ICS schedule files](#csv-and-ics-schedule-files).

To write an adapter for one of them, see [Adding a source](adding-a-source.md).

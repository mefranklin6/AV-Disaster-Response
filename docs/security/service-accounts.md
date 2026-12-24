# Service accounts

AV-Disaster-Response reads from campus systems with accounts the campus creates for it. Give each source its own least-privilege account, so a stolen credential reads only what the app reads and can be revoked without breaking anything else.

Where the credentials live: see [Data inventory](data-inventory.md#secrets). What each account is used for: see [Network calls](network-calls.md).

## General rules

1. **One account per source, used only by ADR.** Name it so it is obvious, such as `svc-adr-readonly`. Don't reuse a person's account or an account another tool uses.
2. **Read-only role.** Ask for the narrowest role that can read what the table below lists. Never an administrator.
3. **Restrict by address where the system can.** Limit the account or token to the commander PC's address.
4. **Non-expiring passwords only if campus policy allows.** If the password expires, the source stops working during the next outage. Put the rotation date in the incident runbook.
5. **Lockout.** The app does not resend a rejected password for 15 minutes (GVE) or 30 minutes (Astra), but a directory lockout policy still applies. Prefer local (non-directory) accounts where the system offers them.
6. **Revoke when the PC or commander changes.** Then use **Delete all local data** on the old PC.

## Per source

| Source | Account type | Needs to read | Must not have | Test status |
| --- | --- | --- | --- | --- |
| Extron GVE | GVE user with user name and password | Rooms, devices, controllers; optionally device models and manufacturers | Any role that can change rooms, devices, schedules or settings, or control devices | Available for live testing; live verification in progress |
| AV-System-Metrics | API token | Status (`/api/v1/status/*`, `/api/v1/stream`, `/api/v1/info`) | Use of a person's session; any write | Available for live testing; live verification in progress |
| NetDisco | Dedicated NetDisco user with an API key, or user name and password | Device search, node search, device, port and VLAN node lists | `admin` or `port_control` roles | Built from vendor docs; tested against mock servers only |
| Astra Schedule 8 | Local (non-SSO) Astra user | Calendar list for room bookings | Any role beyond the narrowest available | Built from vendor docs; tested against mock servers only |
| Ping monitoring and sweeps | None | Not applicable | Not applicable | Tested on a developer PC against loopback and fakes; not yet run on a live campus subnet |
| Schedule files | Windows file access of the commander | The chosen CSV or ICS file | Not applicable | Fully testable with files |

### Extron GVE

- Ask the GVE administrator for a user whose role can only view rooms and devices. GVE's role names depend on the version and on campus setup.
- The app signs in with `POST /GVE/api/auth` and reads with the session cookie. GVE has no documented sign-out, so the session is dropped when the app closes.
- If GVE is linked to the campus directory, the account's lockout policy is the directory's.

Source in code: `packages/adr_sources/lib/src/gve/gve_source.dart`. Vendor notes: `docs/dev/vendor-apis/gve.md`.

### AV-System-Metrics

- An AVSM administrator creates a dedicated token on the server, named for ADR so it can be revoked on its own:

  ```sh
  avsm-api token create --name "AV-Disaster-Response <host>"
  ```

- Limit callers to the commander PC with the server's `API_ALLOWED_NET` setting where possible.
- The app sends the token as `Authorization: Bearer <token>` and never signs in with a user name and password. Every `/auth/...` path is denied in the app.
- A revoked token stops working within 30 seconds. An open event stream ends within a minute, and the app then reports the sign-in as rejected.

Source in code: `packages/adr_sources/lib/src/avsm/avsm_source.dart`. Vendor notes: `docs/dev/vendor-apis/avsm.md`.

### NetDisco

- Create a dedicated NetDisco user for ADR. NetDisco gives each user one API key, shared by every client that signs in as that user, so a shared user lets other tools invalidate ADR's key, and the reverse.
- A plain user is enough. NetDisco grants the `api` role to any user with a valid key, and every endpoint the app reads needs only that role. Don't use an admin user: it also gets `api_admin`, which unlocks write endpoints.
- **API key mode (default, preferred).** The NetDisco administrator issues the key with `netdisco-do getapikey -e <user>`. A session key lasts `api_token_lifetime` (default 3,600 seconds). A permanent key (NetDisco 2.100000 and later) does not expire; if you use one, also ask for a `token_acl` that limits it to the commander PC's address. The app never signs out in this mode, because the key belongs to you.
- **Login mode.** The app signs in with `POST /login` and HTTP Basic, again every 45 minutes, and signs out with one `GET /logout` when the source closes, revoking only the key it obtained. It does not sign out when NetDisco says the key is permanent.
- Built from vendor docs; tested against mock servers only.

Source in code: `packages/adr_sources/lib/src/netdisco/netdisco_source.dart`, `packages/adr_sources/lib/src/netdisco/netdisco_config.dart`. Vendor notes: `docs/dev/vendor-apis/netdisco.md`.

### Astra Schedule 8

- Ask the Astra administrator for a **local** (non-SSO) account. Sites where people sign in with SSO need one for the API.
- Ask for the narrowest role Astra offers. The vendor says the API does not limit calls by role: after sign-in, an account can use every API feature, including the Entity API, which can change schedule data. The role still limits damage if the account is used in the web interface.
- The app guards against writes itself: every call is a `GET` except the sign-in `POST`, and the Entity API and person record types are denied for every method.
- The app never asks for person fields. Check that the account cannot see more than room bookings if Astra allows that restriction.
- Built from vendor docs; tested against mock servers only.

Source in code: `packages/adr_sources/lib/src/astra/astra_source.dart`, `packages/adr_sources/lib/src/astra/astra_api.dart`. Vendor notes: `docs/dev/vendor-apis/astra-schedule-8.md`.

### Ping monitoring and sweeps

No account. ICMP and ARP need no administrator rights on Windows. Sweeps need sign-off from the network and security team before the first one; the app asks for that confirmation and saves its date.

### Map tiles, Overpass and IEEE downloads

No account. These are public services. The tile settings refuse addresses that carry a key or token.

## Checklist for the deploying campus

- [ ] A dedicated account or token exists for each configured source.
- [ ] Each account has the narrowest role that reads what the table lists.
- [ ] Address restrictions are set where the system supports them (AVSM `API_ALLOWED_NET`, NetDisco `token_acl`).
- [ ] Password expiry and rotation are recorded in the incident runbook.
- [ ] The network and security team have signed off on sweeps and ping monitoring.
- [ ] Someone knows how to revoke each credential if the commander PC is lost.

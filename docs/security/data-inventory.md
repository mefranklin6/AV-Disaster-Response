# Data inventory

This page lists every item AV-Disaster-Response stores, where, whether it is encrypted, how long it is kept and how it is deleted.

All app files live in the app data folder of the signed-in Windows user:

```text
%APPDATA%\AV-Disaster-Response contributors\AV Disaster Response\
```

`%APPDATA%` is the roaming profile folder. On a domain that uses roaming profiles or folder redirection, Windows copies this folder to a file server. Check this with your desktop team before you deploy.

The app does not send stored data anywhere. See [Network calls](network-calls.md).

Source in code: `app/lib/data/app_paths.dart`, `app/windows/runner/Runner.rc` (company and product names).

## Summary

| Item | Location | Encrypted | Kept for | Deleted by |
| --- | --- | --- | --- | --- |
| Source secrets | `flutter_secure_storage.dat` | Yes, DPAPI | Until changed or deleted | Replacing it, removing the source, or **Delete all local data** |
| Database key | `flutter_secure_storage.dat` | Yes, DPAPI | Life of the database | **Delete all local data** |
| Configuration | `adr_local.db` | Yes, ChaCha20-Poly1305 | Until changed | **Delete all local data** |
| Devices and fused status | `adr_local.db` | Yes | Until the device is removed | **Delete all local data** |
| Observations | `adr_local.db` | Yes | Latest per identity; dropped 30 days after it was read (setting) | Retention, **Delete all local data** |
| Source health | `adr_local.db` | Yes | Latest per source | **Delete all local data** |
| Network baselines | `adr_local.db` | Yes | Until the baseline is deleted | Deleting the baseline, **Delete all local data** |
| Schedule entries | `adr_local.db` | Yes | 2 days (setting) | Retention, **Delete all local data** |
| Review decisions | `adr_local.db` | Yes | Until changed | **Delete all local data** |
| Incidents and plans | `adr_local.db` | Yes | Open: always. Closed: 730 days (setting) | Retention, **Delete incident** in History (closed incidents only), **Delete all local data** |
| Message templates | `adr_local.db` | Yes | Until changed | **Delete all local data** |
| Preferences | `adr_local.db` | Yes | Until changed | **Delete all local data** |
| Map tiles | `tile_cache\` | No | Server cache lifetime; 200 MB cap | Eviction, **Delete saved tiles**, **Delete all local data** |
| IEEE vendor lists | `oui\` | No | Until replaced | **Delete all local data** |
| Instance lock | `instance.lock` (empty) | No | Locked while the app runs; the empty file stays | Not needed; holds no data |
| Files the commander saves | Where the commander chooses | No | The commander's choice | The commander |

Retention periods are the defaults in **Settings > Data and privacy**. Each must be at least 1 day. The app prunes at start-up and every six hours.

Source in code: `packages/adr_core/lib/src/model/settings/retention_settings.dart`, `app/lib/data/encrypted_store.dart`, `app/lib/state/app_services.dart`.

## Secrets

| Entry | Holds |
| --- | --- |
| `adr.db.key` | The database key: 256 random bits from `Random.secure()`, hex encoded. |
| `adr.source.<sourceId>` | One source's secret: the GVE or Astra password, the AVSM API token, or for NetDisco either the API key or JSON with a user name and password. |

How they are stored:

1. The app uses `flutter_secure_storage` 11 with `useBackwardCompatibility: false`.
2. On Windows that keeps every entry in one file, `flutter_secure_storage.dat`, in the app data folder. It is **not** Windows Credential Manager.
3. The whole file is encrypted with DPAPI (`CryptProtectData`), bound to the signed-in Windows user. Another Windows user, or a copy of the file on another PC or account, cannot read it.
4. Any program running as the same Windows user can decrypt it, as it could read Credential Manager.

Rules the code keeps:

- Secrets never go into configuration, the database, exports, `toString()` or error messages. A source's configuration holds only the entry name (`secretRef`). Option keys that look secret are dropped.
- Each adapter can read only its own `adr.source.<sourceId>` entry.
- Changing a source's address or kind, or importing a configuration that does, clears its secret until it is entered again.
- User names for GVE and Astra are not secret and are kept in the source's configuration. The NetDisco login user name is kept with its password in secure storage.

Session data obtained at sign-in (GVE and Astra cookies, the NetDisco session key) is kept in memory only and is gone when the app closes.

Source in code: `app/lib/secrets/secure_secret_store.dart`, `app/lib/secrets/secret_store.dart`, `app/lib/data/database_key.dart`, `app/lib/services/source_registry.dart`, `packages/adr_core/lib/src/model/source.dart`, `packages/adr_sources/lib/src/netdisco/netdisco_config.dart`, `packages/adr_sources/lib/src/gve/gve_cookie_jar.dart`.

## Database

`adr_local.db` uses SQLite3 Multiple Ciphers with the `chacha20` cipher (ChaCha20-Poly1305), pinned in the code. The key comes from secure storage and is applied before any other statement. The app refuses to open a plain file, a file the key does not open, or a database written by a newer version. Pages written to the journal and WAL files are encrypted too.

| Table | What a row holds |
| --- | --- |
| `config` | The configuration: campus, buildings, rooms, sources (addresses, options, secret references), settings, technicians, subnets, latest baselines. |
| `devices` | One device: its identities from each source (name, IP, MAC, hostname, manufacturer, model, firmware, type, room hint) and the commander's flags. |
| `observations` | The latest reading of each identity from each source. |
| `fused_statuses` | The fused status of each device. |
| `source_health` | The latest health of each source. Messages pass through `Redaction.redactText`. |
| `baselines` | Every version of each network baseline: IP, MAC, hostname, vendor, first and last seen. |
| `schedule_entries` | Schedule entries per day: source, location text, room, start, end, event type, headcount. No names. |
| `review_decisions` | The commander's review decisions: manual links, splits and room assignments. |
| `incidents` | Incidents: times, trigger, affected devices, timeline, room work with short notes, technicians. |
| `incident_plans` | The current and previous dispatch plan of each incident. |
| `message_templates` | Message templates. |
| `meta` | Preference groups: display, desktop and review-queue settings, map tile settings, the time of the sweep sign-off, when the vendor list was last saved and whether it was downloaded or loaded from a file, the sweep rate and pings at once, the comparison differences ignored for each baseline (IP addresses, MAC addresses and hostnames from the sweep), and the `ETag` of each IEEE vendor list file. |

Personal data in the database:

- **Schedules:** none. Instructor, organizer and other person fields are never requested from Astra and are dropped from CSV and ICS files as they are parsed.
- **Technicians:** a label for each technician, chosen by the commander. Use a call sign such as "Tech 1" or a first name, not a full name.
- **Room notes:** short free text the commander types, meant for notes such as "Locked, key requested". Keep names out of them.

Source in code: `app/lib/data/database/tables.dart`, `app/lib/data/database_key.dart`, `packages/adr_core/lib/src/model/schedule.dart`, `packages/adr_core/lib/src/model/technician.dart`.

## Map tile cache

- Folder `tile_cache\`. Each tile is a file named by the SHA-256 of its address, so the address is not written to disk. `index.json` holds each tile's size, last use, expiry, `ETag` and `Last-Modified`.
- Public map images only. No credentials.
- Not encrypted.
- Kept while the server's `Cache-Control` or `Expires` allows, or 7 days. Least recently used tiles go when the folder passes 200 MB.
- In demo mode tiles are kept in memory only.
- **Delete saved tiles** in **Map > Map tiles** empties the folder. **Delete all local data** removes it.

Source in code: `app/lib/ui/map/tile_cache.dart`, `app/lib/ui/map/tile_freshness.dart`, `app/lib/ui/map/map_tiles.dart`, `app/lib/ui/map/tile_settings_dialog.dart`, `app/lib/data/app_paths.dart`.

## IEEE vendor lists

- Folder `oui\`: `oui.csv`, `mam.csv`, `oui36.csv`, `iab.csv`.
- Public data downloaded from the IEEE when the commander asks, or imported from a file. Not encrypted.
- A new file replaces the old one in one step.

Source in code: `packages/adr_netscan/lib/src/oui/oui_downloader.dart`, `app/lib/services/scan_service.dart`.

## Files the commander saves

| File | Contents | Secrets |
| --- | --- | --- |
| Configuration export (`.json`) | Campus, buildings, rooms, sources (address, options, secret reference), settings, technicians, subnets and, by choice, baselines | None. Secret-looking options are stripped; secrets are never in the configuration. |
| After-action report (`.md` or `.csv`) | Incident times, timeline, rooms, technician labels, counts | None. CSV cells that could run as spreadsheet formulas get a leading apostrophe. |

These files are not encrypted. They hold room names and, in a configuration export, server addresses and subnets. Store them as campus policy requires.

Source in code: `app/lib/state/app_config_state.dart`, `packages/adr_core/lib/src/model/app_config.dart`, `packages/adr_core/lib/src/comms/after_action_report.dart`.

## Logs

The app writes no log files. Errors are reported to the Flutter debug console, which a Windows release build does not show or keep. Messages shown to the commander, and source health messages stored in the database, pass through `Redaction.redactText`, which masks passwords, tokens, `Authorization` and cookie headers, and user names and passwords in URLs.

Source in code: `app/lib/state/app_services.dart`, `app/lib/data/local_store.dart`, `packages/adr_core/lib/src/model/redaction.dart`.

## Outside the app folder

- **Clipboard.** Drafted messages and links go to the Windows clipboard when the commander copies them. Windows clipboard history or cloud clipboard, if turned on, may keep them.
- **Notifications.** Windows keeps toast notifications in the notification centre. They hold source names and counts only.
- **Launch at login.** When turned on, the app registers itself for the signed-in user in the Windows startup list.

Source in code: `app/lib/services/desktop/desktop_integration.dart`, `app/lib/services/desktop/windows_desktop_integration.dart`.

## Delete all local data

**Settings > Data and privacy > Delete all local data** performs the following:

1. Closes the database.
2. Deletes `adr_local.db` and its journal files.
3. Deletes the `oui` folder.
4. Deletes the `tile_cache` folder.
5. Deletes the database key and every secure storage entry whose name starts with `adr.`.
6. Reports anything it could not delete.
7. Starts the app again, which opens the setup wizard.

The app is then as if newly installed. `flutter_secure_storage.dat`, without the app's entries, and the empty `instance.lock` stay in the app data folder. The app ships as a zip with no installer, so removing the app's folder does not touch the app data folder. To remove everything, run **Delete all local data** first, then delete the app data folder.

Source in code: `app/lib/data/app_paths.dart`, `app/lib/ui/screens/settings/data_section.dart`.

## Demo mode

Demo mode keeps everything in memory, including the mock servers' published test credentials. Nothing is written to the database or to secure storage.

Source in code: `app/lib/state/demo_mode.dart`.

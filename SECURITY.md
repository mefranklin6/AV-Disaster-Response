# Security policy

## Supported versions

| Version | Supported |
| --- | --- |
| Latest release | Yes |
| Older releases | No. Update to the latest release. |
| `main` branch | Best effort |

## Report a vulnerability

Please report privately. Don't open a public issue, discussion or pull request.

> **Placeholder:** the project's public repository address is not published yet. Replace `<repository URL>` below when it is.

1. Open the **Security** tab of the repository at `<repository URL>`.
2. Select **Report a vulnerability** (GitHub private vulnerability reporting).
3. Describe the issue, the affected version, and the steps to reproduce it.

Don't include real passwords, API tokens, hostnames or schedule data from your campus. Use the mock servers in `tools/mock_servers` to reproduce, if you can.

## Scope

In scope:

- The Windows app in `app/`.
- The packages in `packages/`, including the `fetch_oui` tool in `packages/adr_netscan`.
- The release files: the zip, the SBOM, the license report and the checksums.
- The CI and release workflows in `.github/`, and the scripts in `tool/` that they run.

Out of scope:

- Flaws in the vendor systems the app reads from, such as Extron GVE, NetDisco or Astra Schedule. Report those to the vendor.
- `tools/mock_servers`. It is a development tool and is never shipped.
- Attacks that need code already running as the commander's Windows user.

## What the app does and doesn't do

The app does:

- Send only read requests to the data sources the user configures, plus sign-in where a source needs it. In NetDisco login mode it also signs out once, revoking only the key it obtained. v1 never changes inventory, devices, schedules or settings on a vendor system.
- Ping the subnets the user sweeps, only when the user starts a sweep, and the hosts of a saved baseline when the user adds ping monitoring.
- Download map tiles while a map is on screen, building outlines from the Overpass API during setup, and the IEEE MAC vendor lists when the user asks. These public services get no credentials. Map tiles can be turned off.
- Keep its data on the local PC, in a database encrypted with SQLite3 Multiple Ciphers (ChaCha20-Poly1305).
- Keep secrets and the database key in `flutter_secure_storage`. On Windows that is one file in the user's app data folder, encrypted with DPAPI for the signed-in Windows user. It is not Windows Credential Manager.
- Verify TLS certificates every time. A campus CA or a pinned certificate fingerprint can be added. Certificate errors can't be ignored.
- Drop instructor and organizer names when it reads a schedule.

The app doesn't:

- Send telemetry, analytics or crash reports.
- Check for updates.
- Send messages. It drafts them, and the commander copies and sends them.
- Put secrets in config files, the database, logs or exports.

Every outbound call is listed in [docs/security/network-calls.md](docs/security/network-calls.md). The threat model, data flow, data inventory and service-account guidance are in [docs/security/](docs/security/).

## What to expect

This project is maintained by volunteers, so these are targets rather than guarantees:

- Acknowledgement within 5 business days.
- An initial assessment within 14 days.
- A fix, or a plan for one, agreed with you before anything is made public.
- Credit in the advisory, if you want it.

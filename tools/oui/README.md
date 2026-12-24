# OUI vendor list

AV-Disaster-Response names the maker of a device from the first digits of its MAC address, using the IEEE MAC registry. The registry files are not stored in this repository. Download them with the `fetch_oui` tool, or with **Download vendor list from IEEE** on the app's **Network** screen.

## Download

Run from `packages/adr_netscan`:

```sh
dart run adr_netscan:fetch_oui <output-folder>             # all four registries
dart run adr_netscan:fetch_oui <output-folder> --mal-only  # oui.csv only
```

It performs the following:

1. Downloads each file over HTTPS from `standards-oui.ieee.org` with an identifying User-Agent.
2. Refuses files over 32 MB, and files without the IEEE header row.
3. Parses the file, then replaces the old copy in one step, so a failed download never leaves a partial file.

| File | Registry | Prefix |
| --- | --- | --- |
| `oui.csv` | MA-L | 24 bits |
| `mam.csv` | MA-M | 28 bits |
| `oui36.csv` | MA-S | 36 bits |
| `iab.csv` | IAB (legacy) | 36 bits |

`oui.csv` alone is enough for most devices. The other three name the real holder of blocks that IEEE subdivides.

## Use the files in the app

On the **Network** screen, choose **Load from file** under **MAC vendor list** and pick each downloaded file. The app checks it and keeps a copy in its own data folder. This is useful when the commander PC cannot reach `standards-oui.ieee.org`.

## Notes

- This is a manual, user-started download. The app never fetches the registry on its own. The call is listed in `docs/security/network-calls.md`.
- Redistribution terms are not confirmed, so the files are not bundled. See `docs/dev/vendor-apis/ieee-oui.md`.

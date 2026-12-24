# IEEE OUI registry (MAC vendor lookup)

Back to the [vendor API reference](../vendor-apis.md).

**Confidence: High** for file format and size, measured on 2026-12-23. **Medium** for redistribution terms, so the files are not bundled; see "Can we bundle it?" below.

**Live testing:** files downloaded and parsed on 2026-12-23.

## Files

| Registry | URL | Prefix length | Rows (2026-12-23) | Size |
| --- | --- | --- | --- | --- |
| MA-L (OUI) | `https://standards-oui.ieee.org/oui/oui.csv` | 24 bits, 6 hex digits | 40,780 | 3.9 MB |
| MA-M | `https://standards-oui.ieee.org/oui28/mam.csv` | 28 bits, 7 hex digits | 6,758 | 0.77 MB |
| MA-S (OUI-36) | `https://standards-oui.ieee.org/oui36/oui36.csv` | 36 bits, 9 hex digits | 7,369 | 0.69 MB |
| IAB (legacy) | `https://standards-oui.ieee.org/iab/iab.csv` | 36 bits, 9 hex digits | 4,575 | 0.38 MB |
| CID | `https://standards-oui.ieee.org/cid/cid.csv` | Company IDs, **not used in MAC addresses** | 233 | 21 KB |

Use MA-L, MA-M, MA-S and IAB. Skip CID.

## Format

```csv
Registry,Assignment,Organization Name,Organization Address
MA-L,00005A,Example Networks Inc.,100 Example Way Springfield ZZ US 00000
MA-M,70B3D5A,Example Sensors Ltd,1 Sample Street Exampletown ZZ 00000
```

The rows above are illustrative.

- **Header:** `Registry,Assignment,Organization Name,Organization Address`, identical in all five files.
- **Encoding:** UTF-8, no BOM, CRLF line endings. Quoting follows RFC 4180: names and addresses with commas are quoted. No field spans lines (checked on 2026-12-23).
- **`Assignment`:** uppercase hex with no separators: 6 digits (MA-L), 7 (MA-M) or 9 (MA-S and IAB).
- **Private assignments:** `Organization Name` is `Private`, with an empty address. 107 MA-L, 78 MA-M and 33 MA-S rows on 2026-12-23.
- **Parent blocks:** MA-L blocks that IEEE subdivides into MA-M and MA-S (446 rows) are listed as `IEEE Registration Authority`, such as `70B3D5` and `8C1F64`.

## Lookup rules

1. Normalize the MAC to 12 uppercase hex digits.
2. If the **locally administered** bit is set (the second-lowest bit of the first octet, so the first octet's second hex digit is 2, 6, A or E), report "Randomized or locally administered". Don't look it up.
3. Match the **longest prefix first**: 9 digits (MA-S, IAB), then 7 (MA-M), then 6 (MA-L). A MAC under `70B3D5` must resolve to its MA-M or MA-S holder, not to "IEEE Registration Authority".
4. Return `Organization Name` only. ADR does not need addresses.

## Downloading

- Nothing is bundled. The commander downloads the files when they choose, with **Download vendor list from IEEE** on the Network screen, or loads files downloaded elsewhere with **Load from file**. ADR never fetches the registry on its own. The call is listed in `docs/security/network-calls.md`.
- Developers can fetch the same files with `dart run adr_netscan:fetch_oui <folder>`, run from `packages/adr_netscan`. See `tools/oui/README.md`.
- `OuiDownloader` sends one HTTPS `GET` per file with an identifying User-Agent, follows no redirects and sends no credentials. It is one of two HTTP calls that do not go through `ReadOnlyHttpClient` (the other is the map tile fetcher), because it is not a data source; both are recorded under [accepted exceptions](../../security/network-calls.md#accepted-exceptions).
- Each file is size-limited (32 MB), its header row is checked, it is parsed before it is kept, and it replaces the old file atomically.
- The server returned `Last-Modified` and an `ETag`, and the file changed the same day. `OuiDownloader` supports a conditional `GET` (`If-None-Match`). The app keeps each file's `ETag` and sends it on the next download, so unchanged files are not fetched again (HTTP 304). A file loaded from disk or deleted is fetched in full. `fetch_oui` keeps no `ETag`.
- A custom User-Agent and curl's default both worked on 2026-12-23. Other projects report IEEE rejecting some automated clients, which we could not confirm.

## Can we bundle it?

**Decision: not bundled.** The registry is downloaded by the user, from IEEE, when they ask. Written confirmation from the IEEE Registration Authority is still pending. If IEEE confirms that redistribution is fine, a trimmed table could be bundled later.

The evidence:

- **For:** Debian's `ieee-data` package records the IEEE statement:

  > IEEE does not assert any copyright in the OUI Public Listing or attempt to restrict distribution of the listing in any way.

  It adds that the IEEE RA "strongly encourage[s] those who use the list to obtain it directly from IEEE (and to update it on a regular basis) to ensure the integrity of the information". Debian marks the license "other" (copyright 2014, IEEE), and the FSF Free Software Directory lists `ieee-data` the same way. Debian redistributes the data, and so, as far as we know, do Wireshark's `manuf` file and Nmap's MAC prefix list. We did not re-check those two for this page.
- **Against:** the IEEE download pages and the RA FAQ we could read state **no license** today. Some open-source projects decline to ship a copy for that reason, and one claims IEEE "has said it does not authorise redistribution" but cites no source. We found no current IEEE page that repeats the Debian-recorded statement or that forbids redistribution.

Downloading on request matches IEEE's request that users obtain the list from IEEE and keep it current, and it needs no answer from IEEE.

If the maintainer later bundles a table:

1. Bundle a **derived, minimized** table containing only the `Registry`, `Assignment` and `Organization Name` columns from MA-L, MA-M, MA-S and IAB, with the download date.
2. Add a `NOTICE` entry naming the source URLs and date, quoting the IEEE statement recorded by Debian, and saying users can refresh the table from IEEE.
3. Track it in the third-party notices by hand. The table is data, not code, so `tool/check_licenses.dart` doesn't see it.
4. Record IEEE's written answer on this page first.

## Sources

- Files: <https://standards-oui.ieee.org/oui/oui.csv>, <https://standards-oui.ieee.org/oui28/mam.csv>, <https://standards-oui.ieee.org/oui36/oui36.csv>, <https://standards-oui.ieee.org/iab/iab.csv>, <https://standards-oui.ieee.org/cid/cid.csv>
- IEEE RA FAQ (no licensing statement found): <https://standards.ieee.org/faqs/regauth>
- Debian `ieee-data` copyright file: <https://metadata.ftp-master.debian.org/changelogs/main/i/ieee-data/testing_copyright>
- FSF Free Software Directory, `ieee-data`: <https://directory.fsf.org/wiki/Ieee-data> (timed out when fetched; quoted from search results)
- A project that declines to bundle: <https://docs.rs/rune-macaddr/latest/rune_macaddr/>

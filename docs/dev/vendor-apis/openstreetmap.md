# OpenStreetMap: Overpass and map tiles

Back to the [vendor API reference](../vendor-apis.md).

**Confidence: High** for the tile policy and the Overpass query language. **Medium** for the Overpass public-instance policy, because FOSSGIS publishes the authoritative terms on its own site and the numbers have changed over time.

**Live testing:** read-only public services. Building import is a one-time setup step. Tiles load during normal map viewing.

## Overpass API: building outlines

### When ADR calls it

Only in the setup wizard, when the user imports buildings for the campus area, plus a manual "re-import" button. **Never** on a schedule or at start-up. The result is stored in the local database, so the map works without Overpass afterwards.

### Endpoint

- Default: `https://overpass-api.de/api/interpreter` (FOSSGIS main instance). **Make it a setting**, so a campus can point at its own or a commercial instance.
- Send the query as **`GET ?data=<URL-encoded query>`**. Overpass also accepts `POST`. `GET` keeps Overpass inside `ReadOnlyHttpClient`'s GET-only rule with no allow-list entry. A campus-sized query stays far below URL length limits.
- Status: `GET https://overpass-api.de/api/status` shows the caller's slots and rate limit as plain text.

### Step 1: find candidate campus areas

```text
[out:json][timeout:30];
nwr["amenity"~"^(university|college)$"]({{south}},{{west}},{{north}},{{east}});
out tags center;
```

The user picks one element. Keep its `type` and `id`.

### Step 2: buildings inside the chosen campus outline

```text
[out:json][timeout:90];
way(123456789);            // or: rel(123456789); the campus element from step 1
map_to_area->.campus;
(
  way["building"](area.campus);
  relation["building"]["type"="multipolygon"](area.campus);
);
out tags geom;
```

`map_to_area` only works when Overpass has generated an area for that element. For ways, that normally needs a `name` tag. If step 2 returns no elements, fall back to the bounding-box query below, using the campus element's `bounds`. Or pass its outline as a `poly:"lat lon lat lon ..."` filter.

### Alternative: buildings in a bounding box

Use this when the campus has no `amenity=university` outline, or the outline misses outlying buildings.

```text
[out:json][timeout:90];
(
  way["building"]({{south}},{{west}},{{north}},{{east}});
  relation["building"]["type"="multipolygon"]({{south}},{{west}},{{north}},{{east}});
);
out tags geom;
```

Keep the box small: one campus, never a city. Show its size in km² before sending.

### Response (trimmed)

```json
{
  "version": 0.6,
  "generator": "Overpass API",
  "osm3s": { "timestamp_osm_base": "2026-12-23T16:00:00Z", "copyright": "The data included in this document is from www.openstreetmap.org. The data is made available under ODbL." },
  "elements": [
    {
      "type": "way",
      "id": 100000001,
      "bounds": { "minlat": 40.0001, "minlon": -105.0004, "maxlat": 40.0006, "maxlon": -104.9998 },
      "geometry": [ { "lat": 40.0001, "lon": -105.0004 }, { "lat": 40.0006, "lon": -105.0004 }, { "lat": 40.0006, "lon": -104.9998 }, { "lat": 40.0001, "lon": -104.9998 }, { "lat": 40.0001, "lon": -105.0004 } ],
      "tags": { "building": "university", "name": "Science Hall", "ref": "SCI", "building:levels": "4", "addr:street": "Campus Drive" }
    },
    {
      "type": "relation",
      "id": 200000001,
      "bounds": { "minlat": 40.0010, "minlon": -105.0020, "maxlat": 40.0018, "maxlon": -105.0010 },
      "members": [
        { "type": "way", "ref": 100000010, "role": "outer", "geometry": [ { "lat": 40.0010, "lon": -105.0020 } ] },
        { "type": "way", "ref": 100000011, "role": "inner", "geometry": [ { "lat": 40.0013, "lon": -105.0016 } ] }
      ],
      "tags": { "type": "multipolygon", "building": "yes", "name": "Library", "ref": "LIB" }
    }
  ]
}
```

### Tags we keep

| Tag | Use |
| --- | --- |
| `name` | Building name. Becomes an alias. |
| `ref` | Building code or acronym, where mapped. Seeds the alias table. Often missing: never require it. |
| `short_name`, `alt_name`, `official_name` | Extra alias candidates. |
| `building` | Its value (`yes`, `university` and so on) is informational. |
| `addr:*` | Optional, for display. |
| Geometry | Outline for the map. Its centroid is the default entrance point until the user moves it. |

- **Relations:** assemble the outer and inner rings from `members[].geometry` by `role`. Ignore other members.
- **Unnamed buildings** go to the review queue unlabeled. The user can name, merge or delete them.

### Usage policy

- The FOSSGIS public instance asks for **at most about 10,000 queries and about 1 GB per day** per user, as a rough guideline. Requests beyond the user's slots get **`429`**. A request waits up to 15 seconds for a slot before it is dropped.
- The FOSSGIS-run instance is meant for the OSM community. Apps that use it as a production back end are discouraged. ADR's use, a single one-time setup query by a person, is the low-volume interactive use it allows. Never poll it.
- The server blocks repeats of an identical request within a short time. Don't auto-retry the same query in a loop. On `429` or `504`, tell the user and offer "try again" after a delay.
- Send an identifying User-Agent (see below). The OSM wiki lists other public instances, some of which require one.
- Use `[timeout:90]` or less, and a client timeout slightly above it.

### License

OSM data is **ODbL 1.0**.

- ADR shows "© OpenStreetMap contributors" wherever imported outlines appear, including the outline-only offline map.
- ADR keeps the attribution in any config export that contains building geometry.
- Exported outlines form a derivative database. If a campus *publicly* redistributes it, ODbL share-alike applies. Note this in the export dialog.

## Map tiles

### Endpoint and request rules

- Default tile URL: `https://tile.openstreetmap.org/{z}/{x}/{y}.png`, HTTPS only. Make the tile server a setting.
- **User-Agent:** a distinct, stable string that names the app, such as `AV-Disaster-Response/1.0 (+https://github.com/<org>/AV-Disaster-Response)`.
  - Never use the library's default User-Agent, and never impersonate a browser.
  - Update the version number as needed, but don't change the product name.
- **Referer:** native apps must **not** send one.
- **Attribution:** "© OpenStreetMap contributors", clearly visible, normally bottom right. Never hidden behind a toggle. Link it to <https://www.openstreetmap.org/copyright>.

### Caching

- Honour `Cache-Control`, `Expires` and `ETag`.
- If the cache cannot read those headers, keep each tile for **at least 7 days**.
- Revalidate expired tiles with `If-None-Match` or `If-Modified-Since`.
- Never send `Cache-Control: no-cache` or `Pragma: no-cache` by default.
- Keep a cache large enough that panning back and forth doesn't re-download tiles. Use a disk cache sized for one campus at the zooms people use.

### Prohibited

- Fetching tiles the user is not viewing: pre-seeding areas or zoom levels, building tile archives, or a headless "warm the cache" job.
- A "download for offline" feature. Offline use of `tile.openstreetmap.org` is not permitted.

**Consequence for ADR.** The offline map is the locally stored **building outlines without tiles**. Tiles already in the cache from normal viewing may still be shown when they are within their cache lifetime. ADR never fetches tiles ahead of time to make offline viewing possible. A campus that wants real offline basemaps configures its own tile server, or one that permits prefetching.

### Load

The policy sets no thread cap. Keep to browser-like behaviour: at most about 2 to 6 connections, and preferably HTTP/2 multiplexing. Viewing becomes the only tile traffic.

## Confidence and unknowns

| Item | Status | Note |
| --- | --- | --- |
| Tile policy requirements | High | Re-read the policy before each release; it changes without notice. |
| Overpass query language | High | |
| Overpass public-instance numbers | Medium | The authoritative FOSSGIS terms are on fossgis.de; check them before release. |
| Campuses mapped with `amenity=university` and `ref` on buildings | Varies by campus | The bounding-box fallback and the review queue cover the gaps. |

## Sources

- OSM tile usage policy: <https://operations.osmfoundation.org/policies/tiles/>
- Overpass user manual, "Commons" (usage guidelines, 429, slots): <https://dev.overpass-api.de/overpass-doc/en/preface/commons.html>
- OSM wiki, Overpass API (public instances and their policies): <https://wiki.openstreetmap.org/wiki/Overpass_API>
- FOSSGIS server terms (authoritative, not fetched): <https://www.fossgis.de/arbeitsgruppen/osm-server/nutzungsbedingungen/>, referenced from <https://wiki.openstreetmap.org/wiki/FOSSGIS/Server/Policy>
- OSM copyright and attribution: <https://www.openstreetmap.org/copyright>

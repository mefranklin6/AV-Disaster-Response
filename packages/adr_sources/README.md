# adr_sources

Read-only adapters that bring device and schedule data into AV-Disaster-Response. Each one implements adr_core's `DeviceSource` or `ScheduleSource`.

## Read-only by construction

Every adapter sends HTTP through `ReadOnlyHttpClient`. It performs the following before a request leaves the PC:

1. Allows `GET` and `HEAD`. Any other method throws `ReadOnlyViolation`, unless it exactly matches the adapter's `AllowedWrite` entry for a vendor login, such as `POST /GVE/api/auth`.
2. Requires `https`. Plain `http` is allowed only to loopback, and only with `allowInsecureLoopback`, for the mock servers.
3. Sets the `User-Agent` to `AV-Disaster-Response/<version>` and applies a per-request timeout.
4. Checks every redirect hop the same way, and drops credentials when a redirect leaves the original origin.

`getJson`, `getJsonObject` and `getJsonList` turn failures into typed errors:

- Network errors, timeouts and 5xx become `SourceUnreachableException`.
- 401 and 403 become `SourceAuthException`.
- Bad JSON and other statuses become `SourceProtocolException`.

Messages name the host and path only, never headers, bodies or query strings.

## Layout

```text
lib/
  adr_sources.dart     the only import you need
  src/
    http/              ReadOnlyHttpClient, AllowedWrite, JSON helpers
    gve/               Extron GVE
    avsm/              AV-System-Metrics v2 (through avsm_client)
    netdisco/          NetDisco
    astra/             Astra Schedule 8
    schedule_files/    CSV and ICS schedule import
test/
  http/                read-only client and JSON helper tests
```

Each adapter folder has a barrel, such as `src/gve/gve.dart`, that `adr_sources.dart` already exports. Add adapter files to the folder and export them from its barrel.

## Test

From this folder:

```sh
dart analyze
dart test
```

The tests use in-process fakes and `tools/mock_servers`. They never contact a real system.

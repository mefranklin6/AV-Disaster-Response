# Adding a data source

This guide is for developers adding a new adapter, such as Crestron XiO Cloud or Q-SYS Reflect. Read [CLAUDE.md](../CLAUDE.md) first: its rules on read-only access, person names, secrets and Unknown states apply to every adapter.

Use the Extron GVE adapter as the template. It is small, signs in with a session cookie, and has options, a mock and tests:

| Part | GVE example |
| --- | --- |
| Vendor API page | `docs/dev/vendor-apis/gve.md` |
| Options | `packages/adr_sources/lib/src/gve/gve_options.dart` |
| Adapter | `packages/adr_sources/lib/src/gve/gve_source.dart` |
| Pure mapping (no I/O) | `packages/adr_sources/lib/src/gve/gve_inventory.dart` |
| Mock server | `tools/mock_servers/lib/src/sources/gve.dart` |
| Tests | `packages/adr_sources/test/gve/` |

For a schedule source, use Astra Schedule 8 (`src/astra/`) instead.

## The interfaces

An adapter implements one of two interfaces from `adr_core` (`packages/adr_core/lib/src/sources/`):

- **`DeviceSource`** reports devices and their state: `testConnection()`, `poll()`, `watch()` for sources that can push live updates (or `null`), and `close()`.
- **`ScheduleSource`** reports room bookings: `testConnection()`, `entriesFor(day)` and `close()`.

Each adapter has a factory with the shape `(SourceConfig config, SecretResolver secrets)`, so the app's source registry can build it.

## What a new source touches

Most of the work is in `adr_sources`, the mock servers and the app. A new source also needs one small registration in `adr_core`: a `SourceKind` value and its default polling intervals. Nothing else in `adr_core` has to change: matching, fusion, detection, priorities and dispatch work the same for every source. (A new device source's names rank after GVE, AV-System-Metrics, NetDisco and ping when the app picks a device's display name; change `_kindRank` in `packages/adr_core/lib/src/dedupe/device_merger.dart` only if that order is wrong for it.)

## Steps

It performs the following:

1. **Write the vendor page.** Add `docs/dev/vendor-apis/<source>.md` with the endpoints you call, sign-in, state mapping, rate limits and a "Confidence and unknowns" table. Add a row to the summary and the allow-list table in `docs/dev/vendor-apis.md`. The adapter and the mock both build from this page.
2. **Register the kind in `adr_core`.** Add a `SourceKind` constant in `packages/adr_core/lib/src/model/source.dart`, with `providesDevices` or `providesSchedule`, and add it to `SourceKind.values`. Add its normal and incident intervals to `PollingSettings.defaultNormalIntervals` and `defaultIncidentIntervals` in `packages/adr_core/lib/src/model/settings/polling_settings.dart`.
3. **Write the adapter.** Create `packages/adr_sources/lib/src/<source>/` with a barrel file, and export the barrel from `lib/adr_sources.dart`.
4. **Write the mock.** Add a `MockSource` in `tools/mock_servers/lib/src/sources/<source>.dart`, a `CampusSource` value, and one line in `allMockSources()`.
5. **Write the tests.** Unit tests for options and mapping, and tests against the mock.
6. **Wire it into the app.** Add the factory to the registry in `SourceRegistry` (`app/lib/services/source_registry.dart`), the form fields to `app/lib/ui/screens/setup_wizard/steps/source_form.dart`, and a demo source to `app/lib/state/demo_mode.dart`. Add the kind to `kindDescription` and `testingStatusSpec` in `app/lib/ui/screens/setup_wizard/wizard_common.dart`. The wizard offers every `SourceKind`, and a kind missing from those two reads "Not supported in this version".
7. **Document it.** Add a section to [data-sources.md](data-sources.md), a row to the README's source table, and every outbound call to `docs/security/network-calls.md`. State the test status honestly, and use the same words in the wizard's testing status.

## Read-only HTTP

Send every request through `ReadOnlyHttpClient` (`packages/adr_sources/lib/src/http/read_only_http_client.dart`). Never create a bare `http.Client` for vendor calls.

```dart
final client = ReadOnlyHttpClient(
  inner: TlsTrust.fromConfig(config).createInnerClient(),
  allowedWrites: [AllowedWrite('POST', '/api/session')], // sign-in only
  deniedPaths: [DeniedPath(r'(^|/)logout/*$', 'revokes the user key')],
  allowInsecureLoopback: allowInsecureLoopback, // mock servers only
  sourceId: config.id,
);
client.checkAllowed('GET', firstUrl); // fail early on a bad address
```

The client:

- allows `GET` and `HEAD`, and nothing else unless the method and path exactly match an `AllowedWrite`;
- refuses every path in `deniedPaths`, whatever the method, and a built-in list of paths that name destructive actions (delete, reboot, power and so on);
- requires `https`, and allows plain `http` only to loopback when `allowInsecureLoopback` is set;
- checks every redirect hop, and drops credentials when a redirect leaves the server;
- sets the `User-Agent` and a timeout.

Rules for the lists:

- **Allow-list:** only the vendor's sign-in request, and sign-out only when it ends the app's own session. Keep it empty if the source uses a token.
- **Deny-list:** any path that changes state, even on a `GET`. NetDisco's `GET /logout` destroys the user's API key, so the NetDisco adapter denies it on the polling client. If a sign-out would revoke a credential the user supplied, deny it.

Use `getJson`, `getJsonObject` or `getJsonList` from `src/http/json_http.dart`. They turn failures into the right exception types.

## Configuration and secrets

- Read non-secret settings from `SourceConfig.options`. Give each option key a named constant with a doc comment, and validate it in one place (see `GveOptions.fromConfig`).
- Read the secret through the `SecretResolver` from `config.secretRef`, just before use. Never store it in options: `SourceConfig` drops option keys that look secret, such as `password`, `token` or `apiKey`.
- Never put a secret in a URL, a log line, an exception message or `toString()`. Session cookies and keys count as secrets.
- Read TLS trust with `TlsTrust.fromConfig(config)`. It handles the `caCertificatePem` and `tlsPinnedSha256` options. Never add a way to skip certificate checks.
- The constructor must not throw for a bad configuration. Keep the error: `testConnection()` reports it as `misconfigured`, and `poll()` throws it.

## Health and Unknown

A source that fails must never make devices look Offline. The app turns a failed poll into Unknown for every device that only that source reports.

| Situation | What the adapter does | Status |
| --- | --- | --- |
| Can't connect, timeout, 5xx | Throw `SourceUnreachableException` | `unreachable` |
| Sign-in or token rejected | Throw `SourceAuthException` | `authFailed` |
| Answer can't be read | Throw `SourceProtocolException` | `degraded` |
| Bad settings, missing secret | Throw `SourceConfigException` | `misconfigured` |
| Some data read, some not | Return the snapshot with a `degraded` health | `degraded` |

Also:

- Treat a `3xx` to a login page, or an HTML body where JSON was expected, as "not signed in", never as data.
- `testConnection()` never throws. It returns a `SourceHealth` with a short, safe message.
- Messages name the host and path only, never headers, bodies or query strings.
- Map a device to Offline only when the vendor clearly says it is unreachable. When the vendor has no current reading, use Unknown.
- Don't retry a rejected password on a timer. Directory accounts lock. See `GveSource.rejectedPasswordBackoff`.

## Schedules and person names

A schedule adapter requests only the fields it needs: room, start, end, event type and headcount. Use an allow-list of fields, drop any column the server sends unasked, and never request instructor, organizer, contact or title fields. `ScheduleEntry` has no field for them. The Astra adapter checks its field list against a person-field pattern and refuses to start if one matches.

## The mock server

Each mock implements `MockSource` (`tools/mock_servers/lib/src/server/mock_source.dart`):

- `mountPrefix`, such as `/xio`, and `fakeCredentials`, which the CLI prints.
- `build(sim)` returns a handler. Read device state from the simulation on every request, so responses follow the scenario.
- The host wraps every mock in outage handling, so a mock never simulates its own `503` or timeout.
- Use made-up cookie names and IDs, so the adapter cannot hard-code them.
- Reproduce each documented failure mode, such as a failed sign-in or an expired session.
- Answer writes with `405`. Counting them, as the NetDisco mock does (`NetdiscoMockState.writeAttempts`), lets tests prove the adapter never sends one.

Everything in the mock comes from the fictional Tallowmere University campus. Never use real institution names, hosts or addresses.

## Tests

From `packages/adr_sources`:

```sh
dart test test/gve
```

Cover at least:

- options: defaults, wrong types, the error messages;
- mapping from vendor records to identities and observations, as pure functions;
- against the mock: a healthy poll, a failed sign-in, an expired session, the source going down (`source-down` scenario), and recovery;
- read-only: record every request (see `RecordingClient` in `test/gve/gve_mock_test.dart`) and check that only `GET` and the allow-listed sign-in were sent;
- no secret in any exception message, health message or `toString()`.

Then run `dart analyze` and `dart format` on the package. If you add a dependency, check its license first: CI runs `dart run tool/check_licenses.dart` and fails on anything but MIT, BSD, Apache-2.0, Zlib, ISC or public domain.

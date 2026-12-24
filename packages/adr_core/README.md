# adr_core

The domain logic of AV-Disaster-Response, in pure Dart. Everything here runs and tests without Flutter, and the app is a thin UI over it.

## What it holds

- **Models.** Campus, buildings, rooms, data sources, device identities, observations, devices, schedules, priorities, network baselines, incidents, technicians and settings. They are immutable, with hand-written JSON.
- **`AppConfig`.** The unit of config export and import. An export never contains secrets.
- **Source interfaces.** Every adapter implements `DeviceSource` or `ScheduleSource`. Secrets come through a `SecretResolver`, and errors are `SourceException`s with safe messages.
- **Logic areas.** Matching, de-duplication, status fusion, incident detection, priority, dispatch and comms.

## Layout

```text
lib/
  adr_core.dart        the only import you need
  src/
    model/             value types, settings, AppConfig, Redaction
    sources/           DeviceSource, ScheduleSource, SecretResolver, SourceException
    matching/ dedupe/ fusion/ detection/ priority/ dispatch/ comms/
                       one library per area; each exports its own files
    version.dart       app version and User-Agent
test/
  model/               JSON round trips, room-number order, normalizers,
                       settings validation, secret stripping
```

To add code to an area, put the files in that area's folder and export them from its barrel, such as `src/fusion/fusion.dart`. `lib/adr_core.dart` already exports every barrel.

## Rules the model enforces

- **No secrets.** `SourceConfig` keeps a secure storage reference (`secretRef`) and drops option keys that look secret, such as `password`, `token` or `apiKey`. `Redaction` masks secrets in log lines.
- **No people.** `ScheduleEntry` has no instructor, organizer or title fields.
- **Forward-compatible files.** Unknown source kinds round-trip by name, and unknown enum values fall back to a safe default. A newer config schema is refused with a clear message.
- **UTC timestamps.** JSON holds UTC with a `Z` suffix, decoded values are UTC, and equality compares instants. Call `toLocal()` before asking which day something falls on.

## Test

From this folder:

```sh
dart analyze
dart test
```

/// Domain logic for AV-Disaster-Response, in pure Dart.
///
/// It holds the following:
/// 1. The domain model: campus, buildings, rooms, sources, devices,
///    schedules, incidents, technicians, settings and [AppConfig].
/// 2. The interfaces every data-source adapter implements
///    ([DeviceSource], [ScheduleSource], [SecretResolver]) and the
///    [SourceException] hierarchy.
/// 3. One library per logic area: matching, dedupe, fusion, detection,
///    priority, dispatch and comms.
library;

export 'src/comms/comms.dart';
export 'src/dedupe/dedupe.dart';
export 'src/detection/detection.dart';
export 'src/dispatch/dispatch.dart';
export 'src/fusion/fusion.dart';
export 'src/matching/matching.dart';
export 'src/model/model.dart';
export 'src/priority/priority.dart';
export 'src/sources/sources.dart';
export 'src/version.dart';

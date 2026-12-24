/// Read-only data-source adapters for AV-Disaster-Response.
///
/// Every adapter implements adr_core's `DeviceSource` or `ScheduleSource`
/// and sends HTTP requests only through [ReadOnlyHttpClient].
library;

export 'src/astra/astra.dart';
export 'src/avsm/avsm.dart';
export 'src/gve/gve.dart';
export 'src/http/http.dart';
export 'src/netdisco/netdisco.dart';
export 'src/schedule_files/schedule_files.dart';
export 'src/tls/tls_trust.dart';

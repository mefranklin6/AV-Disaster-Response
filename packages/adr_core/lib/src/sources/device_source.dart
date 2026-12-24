import '../model/observation.dart';
import '../model/source.dart';
import 'secret_resolver.dart';

/// A read-only connection to one system that reports AV devices, such as
/// GVE, AV-System-Metrics, NetDisco or a ping sweep.
///
/// Implementations never change state on the vendor system. HTTP adapters
/// send every request through adr_sources' `ReadOnlyHttpClient`.
abstract interface class DeviceSource {
  /// The `SourceConfig.id` this adapter was built from.
  String get id;

  /// The kind of system.
  SourceKind get kind;

  /// Checks the source can be reached and the credentials work.
  ///
  /// Never throws: failures come back as a [SourceHealth] with a safe
  /// message.
  Future<SourceHealth> testConnection();

  /// Reads the current inventory and status.
  ///
  /// Throws a `SourceException` when no usable data could be read. A
  /// partial read may return a snapshot whose health is
  /// [SourceStatus.degraded].
  Future<SourceSnapshot> poll();

  /// Live updates, for sources that can push (such as AV-System-Metrics
  /// over SSE). Returns `null` when the source can only be polled.
  ///
  /// Each event is a full snapshot or a snapshot of only the devices that
  /// changed; consumers merge by identity key. Errors are reported as
  /// `SourceException`s on the stream.
  Stream<SourceSnapshot>? watch();

  /// Releases connections and timers. The source is unusable afterwards.
  Future<void> close();
}

/// Builds a [DeviceSource] for a configuration; used by the app's source
/// registry.
typedef DeviceSourceFactory = DeviceSource Function(
  SourceConfig config,
  SecretResolver secrets,
);

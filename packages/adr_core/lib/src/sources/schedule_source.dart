import '../model/schedule.dart';
import '../model/source.dart';
import 'secret_resolver.dart';

/// A read-only connection to one schedule system, such as Astra Schedule or
/// an imported CSV or ICS file.
///
/// Implementations drop every person field (instructor, organizer, contact,
/// event title) while parsing; see `ScheduleEntry`.
abstract interface class ScheduleSource {
  /// The `SourceConfig.id` this adapter was built from.
  String get id;

  /// Checks the source can be read. Never throws.
  Future<SourceHealth> testConnection();

  /// The bookings that overlap the local calendar day containing [day].
  ///
  /// Throws a `SourceException` when the schedule could not be read.
  Future<List<ScheduleEntry>> entriesFor(DateTime day);

  /// Releases resources. The source is unusable afterwards.
  Future<void> close();
}

/// Builds a [ScheduleSource] for a configuration.
typedef ScheduleSourceFactory = ScheduleSource Function(
  SourceConfig config,
  SecretResolver secrets,
);

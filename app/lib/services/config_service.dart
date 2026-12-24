import 'dart:async';

import 'package:adr_core/adr_core.dart';

import '../data/local_store.dart';

/// Holds the current [AppConfig], saves it to the [LocalStore] and tells
/// every service when it changes.
///
/// Services read [current] whenever they need settings, so a change applies
/// on their next step; services that hold timers or sources listen to
/// [changes] to rebuild them.
final class ConfigService {
  /// Creates the service over [store], starting from [initial] until
  /// [load] runs.
  ConfigService(this._store, {AppConfig? initial})
    : _current = initial ?? AppConfig();

  final LocalStore _store;
  AppConfig _current;
  final StreamController<AppConfig> _changes =
      StreamController<AppConfig>.broadcast(sync: true);

  /// The configuration in use.
  AppConfig get current => _current;

  /// Every saved configuration, as it is saved.
  Stream<AppConfig> get changes => _changes.stream;

  /// Loads the stored configuration, if any. Throws [FormatException] when
  /// it was written by a newer app version.
  Future<AppConfig> load() async {
    final stored = await _store.loadConfig();
    if (stored != null) _current = stored;
    return _current;
  }

  /// Validates and saves [next]. Returns the validation issues; when there
  /// are any, nothing is saved unless [force] is set.
  ///
  /// [force] exists for the setup wizard, which saves a configuration
  /// part-way through; the status board shows the remaining issues.
  Future<List<ValidationIssue>> save(
    AppConfig next, {
    bool force = false,
  }) async {
    final issues = next.validate();
    if (issues.isNotEmpty && !force) return issues;
    await _store.saveConfig(next);
    _current = next;
    if (!_changes.isClosed) _changes.add(next);
    return issues;
  }

  /// Applies [change] to the current configuration and saves the result
  /// even when it has validation issues (see [save]).
  Future<List<ValidationIssue>> update(
    AppConfig Function(AppConfig current) change,
  ) => save(change(_current), force: true);

  /// Stops sending [changes].
  Future<void> dispose() => _changes.close();
}

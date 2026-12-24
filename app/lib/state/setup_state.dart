import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:flutter/foundation.dart';

import '../services/config_service.dart';
import '../services/osm/overpass_client.dart';
import '../services/setup_service.dart';

/// The setup wizard and source settings: campus, buildings from
/// OpenStreetMap, sources with connection tests, and proposed rooms.
///
/// Secrets typed into the wizard are passed straight to [SetupService],
/// which writes them to secure storage. This state never keeps them.
class SetupState extends ChangeNotifier {
  /// Creates the state.
  SetupState({required this._setup, required this._config}) {
    _sub = _config.changes.listen((_) => _notify());
  }

  final SetupService _setup;
  final ConfigService _config;
  StreamSubscription<AppConfig>? _sub;
  OsmImportResult? _osm;
  final Map<String, SourceHealth> _tests = {};
  final Set<String> _testing = {};
  bool _fetching = false;
  String? _lastError;
  bool _disposed = false;

  /// Whether the wizard still has to run (no campus is set).
  bool get isFirstRun => _setup.isFirstRun;

  /// The configuration in use.
  AppConfig get config => _config.current;

  /// Whether a building fetch is running.
  bool get fetchingBuildings => _fetching;

  /// The buildings fetched from OpenStreetMap, not yet imported.
  OsmImportResult? get fetchedBuildings => _osm;

  /// The last connection test of each source, keyed by source ID.
  Map<String, SourceHealth> get testResults => Map.unmodifiable(_tests);

  /// Whether source [id] is being tested.
  bool isTesting(String id) => _testing.contains(id);

  /// What went wrong in the last failed action, in plain language.
  String? get lastError => _lastError;

  /// Sets the campus name, map centre and shop locations.
  Future<void> setCampus(Campus campus) => _setup.setCampus(campus);

  /// Fetches named buildings inside [bounds] from OpenStreetMap.
  Future<void> fetchBuildings(GeoBounds bounds) async {
    final problem = bounds.problem;
    if (problem != null) {
      _lastError = problem;
      _notify();
      return;
    }
    _fetching = true;
    _lastError = null;
    _notify();
    try {
      _osm = await _setup.fetchBuildings(bounds);
    } on SourceException catch (e) {
      _lastError = e.message;
    } on Object {
      _lastError = 'OpenStreetMap buildings could not be fetched.';
    } finally {
      _fetching = false;
      _notify();
    }
  }

  /// Adds [chosen] buildings. Returns how many were new.
  Future<int> importBuildings(Iterable<Building> chosen) =>
      _setup.importBuildings(chosen);

  /// Rooms that devices and the schedule name but the configuration lacks.
  List<RoomProposal> roomProposals() => _setup.roomProposals();

  /// Adds the rooms of [chosen] proposals. Returns how many were added.
  Future<int> acceptProposals(Iterable<RoomProposal> chosen) =>
      _setup.acceptProposals(chosen);

  /// Tests [source] without saving it; [secret] stays in memory for the
  /// test only.
  Future<SourceHealth> testSource(SourceConfig source, {String? secret}) async {
    _testing.add(source.id);
    _notify();
    try {
      final health = await _setup.testSource(source, secret: secret);
      _tests[source.id] = health;
      return health;
    } finally {
      _testing.remove(source.id);
      _notify();
    }
  }

  /// Saves [source]; [secret], when given, goes to secure storage.
  ///
  /// The source's last test result is dropped when the sign-in details
  /// change: a new [secret], or another kind, address, user name or
  /// sign-in option than the saved source. A "Sign-in rejected" therefore
  /// never outlives new sign-in details, and a rejection with unchanged
  /// details stays, so a rejected GVE sign-in is not tried again (an
  /// account can be locked by repeated failures). Pass [secretTested]
  /// when [secret] is the very secret of the last test, such as a form
  /// saved right after its own test, to keep that result.
  Future<void> saveSource(
    SourceConfig source, {
    String? secret,
    bool secretTested = false,
  }) async {
    final before = _config.current.sourceById(source.id);
    await _setup.saveSource(source, secret: secret);
    final changed =
        (secret != null && !secretTested) ||
        (before != null && signInChanged(before, source));
    if (changed && _tests.remove(source.id) != null) _notify();
  }

  /// Options that are part of a source's sign-in: the user name (GVE and
  /// Astra), NetDisco's sign-in mode and tenant, and Astra's sign-in path.
  static const Set<String> signInOptions = {
    'username',
    'authMode',
    'tenant',
    'signInPath',
  };

  /// Whether [after] signs in differently from [before]: another kind,
  /// address or sign-in option. The secret is compared by the caller.
  static bool signInChanged(SourceConfig before, SourceConfig after) =>
      before.kind != after.kind ||
      before.baseUrl != after.baseUrl ||
      signInOptions.any((k) => before.options[k] != after.options[k]);

  /// Removes source [id] and its saved secret.
  Future<void> removeSource(String id) async {
    await _setup.removeSource(id);
    _tests.remove(id);
    _notify();
  }

  /// Whether source [id] has a saved secret.
  Future<bool> hasSecret(String id) => _setup.hasSecret(id);

  /// Whether the saved secret would be sent with [source] as edited. False
  /// when the address or kind changed, so the form should ask again.
  bool savedSecretApplies(SourceConfig source) =>
      _setup.savedSecretApplies(source);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_sub?.cancel());
    super.dispose();
  }
}

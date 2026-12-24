import 'package:adr_core/adr_core.dart';

import '../secrets/secret_store.dart';
import 'config_service.dart';
import 'monitor_service.dart';
import 'osm/overpass_client.dart';
import 'schedule_service.dart';
import 'source_registry.dart';

/// Resolves one secret reference to a value held only in memory, and every
/// other reference through [fallback]. Lets a source be tested before its
/// secret is saved.
final class _OverrideResolver implements SecretResolver {
  _OverrideResolver(this.ref, this.value, this.fallback);

  final String ref;
  final String value;
  final SecretResolver fallback;

  @override
  Future<String?> read(String secretRef) =>
      secretRef == ref ? Future.value(value) : fallback.read(secretRef);

  @override
  String toString() => '_OverrideResolver($ref)';
}

/// First-run setup and the campus and source editing that follows it:
/// the campus, the OpenStreetMap building import, data sources with their
/// secrets, and room proposals from matching.
final class SetupService {
  /// Creates the service.
  SetupService({
    required this._config,
    required this._registry,
    required this._secrets,
    this._monitor,
    this._schedule,
    this._overpass,
  });

  final ConfigService _config;
  final SourceRegistry _registry;
  final SecretStore _secrets;
  final MonitorService? _monitor;
  final ScheduleService? _schedule;
  OverpassClient? _overpass;

  /// Whether the setup wizard still has to run (no campus is set).
  bool get isFirstRun => !_config.current.isConfigured;

  /// Sets the campus.
  Future<void> setCampus(Campus campus) =>
      _config.update((c) => c.copyWith(campus: campus));

  /// Fetches named buildings inside [bounds] from OpenStreetMap. Nothing is
  /// saved; pass the ones the commander keeps to [importBuildings].
  Future<OsmImportResult> fetchBuildings(GeoBounds bounds) =>
      (_overpass ??= OverpassClient()).fetchBuildings(bounds);

  /// Adds [chosen] buildings to the configuration. A building whose OSM ID
  /// is already present updates that building's outline, name and acronym
  /// and keeps its ID, entrance and aliases (merged). Others are added,
  /// with their IDs made unique. Returns how many were added.
  Future<int> importBuildings(Iterable<Building> chosen) async {
    var added = 0;
    await _config.update((c) {
      final buildings = [...c.buildings];
      final ids = {for (final b in buildings) b.id};
      for (final incoming in chosen) {
        final i = incoming.osmId == null
            ? -1
            : buildings.indexWhere((b) => b.osmId == incoming.osmId);
        if (i >= 0) {
          final old = buildings[i];
          buildings[i] = old.copyWith(
            name: incoming.name,
            acronym: incoming.acronym ?? old.acronym,
            outline: incoming.outline,
            aliases: {...old.aliases, ...incoming.aliases}.toList(),
          );
          continue;
        }
        var id = incoming.id;
        for (var n = 2; ids.contains(id); n++) {
          id = '${incoming.id}-$n';
        }
        ids.add(id);
        buildings.add(incoming.copyWith(id: id));
        added++;
      }
      return c.copyWith(buildings: buildings);
    });
    return added;
  }

  /// Rooms that device and schedule names point to but the configuration
  /// lacks, for the commander to accept.
  List<RoomProposal> roomProposals() => RoomProposals.merge([
    ...?_monitor?.latest?.proposals,
    ...?_schedule?.latest?.proposals,
  ], existing: _config.current.rooms);

  /// Adds the rooms of [chosen] proposals. Returns how many were added.
  Future<int> acceptProposals(Iterable<RoomProposal> chosen) async {
    var added = 0;
    await _config.update((c) {
      final ids = {for (final r in c.rooms) r.id};
      final rooms = [...c.rooms];
      for (final p in chosen) {
        if (c.buildingById(p.buildingId) == null) continue;
        var id = p.suggestedId;
        for (var n = 2; ids.contains(id); n++) {
          id = '${p.suggestedId}-$n';
        }
        ids.add(id);
        rooms.add(p.toRoom(id: id));
        added++;
      }
      return c.copyWith(rooms: rooms);
    });
    return added;
  }

  /// Tests [config] without saving it. [secret], when given, is used
  /// instead of the stored one and is held only in memory.
  ///
  /// Without [secret], the saved secret is used only when
  /// [savedSecretApplies]; otherwise the test runs without one.
  Future<SourceHealth> testSource(SourceConfig config, {String? secret}) {
    if (secret == null) {
      return _registry.testConnection(
        savedSecretApplies(config)
            ? config
            : config.copyWith(clearSecretRef: true),
      );
    }
    final ref = SecretKeys.source(config.id);
    return _registry.testConnection(
      config.copyWith(secretRef: ref),
      secrets: _OverrideResolver(ref, secret, _secrets),
    );
  }

  /// Whether the secret saved for [config]'s source may be sent with it:
  /// its reference is one of this app's entries and the saved source has
  /// the same ID, kind, address and reference. Changing a source's address
  /// therefore needs the secret entered again, so a saved password is
  /// never sent to a server it was not entered for.
  bool savedSecretApplies(SourceConfig config) {
    final ref = config.secretRef;
    if (ref == null || !SecretKeys.isOwned(ref)) return false;
    final saved = _config.current.sourceById(config.id);
    return saved != null &&
        saved.kind == config.kind &&
        saved.baseUrl == config.baseUrl &&
        saved.secretRef == ref;
  }

  /// Adds or replaces the source [config]. When [secret] is given it is
  /// written to secure storage under `SecretKeys.source(id)`, and the
  /// config points at it; the config itself never holds it. Without
  /// [secret], the saved secret is kept only when [savedSecretApplies];
  /// otherwise it is deleted and the source needs it entered again.
  Future<void> saveSource(SourceConfig config, {String? secret}) async {
    var saved = config;
    final ref = SecretKeys.source(config.id);
    if (secret != null) {
      await _secrets.write(ref, secret);
      saved = config.copyWith(secretRef: ref);
    } else if (!savedSecretApplies(config)) {
      saved = config.copyWith(clearSecretRef: true);
      final old = _config.current.sourceById(config.id)?.secretRef;
      if (old != null && SecretKeys.isOwned(old)) await _secrets.delete(old);
    }
    await _config.update((c) {
      final i = c.sources.indexWhere((s) => s.id == saved.id);
      final sources = [...c.sources];
      if (i >= 0) {
        sources[i] = saved;
      } else {
        sources.add(saved);
      }
      return c.copyWith(sources: sources);
    });
  }

  /// Removes source [id] and its secret.
  Future<void> removeSource(String id) async {
    final config = _config.current.sourceById(id);
    final ref = config?.secretRef;
    if (ref != null && SecretKeys.isOwned(ref)) await _secrets.delete(ref);
    await _config.update(
      (c) => c.copyWith(
        sources: [
          for (final s in c.sources)
            if (s.id != id) s,
        ],
      ),
    );
  }

  /// Whether source [id] has a secret stored.
  Future<bool> hasSecret(String id) async {
    final ref = _config.current.sourceById(id)?.secretRef;
    return ref != null && await _secrets.contains(ref);
  }

  /// Releases the Overpass client.
  void dispose() => _overpass?.close();
}

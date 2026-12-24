import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
// DriftRemoteException is only exported from the experimental remote library.
// ignore: experimental_member_use
import 'package:drift/remote.dart' show DriftRemoteException;
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../secrets/secret_store.dart';
import 'database/app_database.dart';
import 'database_key.dart';
import 'local_store.dart';
import 'store_errors.dart';

/// The [LocalStore] on disk: a drift database on SQLite3 Multiple Ciphers,
/// encrypted with a random 256-bit key from secure storage.
///
/// [open] performs the following:
/// 1. Gets the key from secure storage, or creates one for a new database.
///    An existing database whose key is gone is refused
///    ([StoreKeyMissingException]); a new key would never open it.
/// 2. Opens the file once with `package:sqlite3` on this isolate, applies
///    the key before any other statement, checks that the library really is
///    SQLite3 Multiple Ciphers (`sqlite3mc_version()` and `PRAGMA cipher`)
///    and that the key reads the file. Dart could otherwise have loaded a
///    system SQLite, which ignores `PRAGMA key` without an error.
/// 3. Opens drift in a background isolate with the same key applied first
///    on every connection, and runs migrations.
/// 4. Reads the first 16 bytes of the file. A plain SQLite file starts with
///    `SQLite format 3`; an encrypted one does not. If it is plain, the
///    store is closed and [StoreNotEncryptedException] is thrown.
final class EncryptedLocalStore implements LocalStore {
  EncryptedLocalStore._(this._db, this.file);

  /// The plain SQLite file header.
  static const List<int> plainHeader = [
    0x53, 0x51, 0x4c, 0x69, 0x74, 0x65, 0x20, 0x66, //
    0x6f, 0x72, 0x6d, 0x61, 0x74, 0x20, 0x33, 0x00,
  ];

  /// Opens (or creates) the encrypted database at [file].
  ///
  /// Set [background] to false to run drift on this isolate (tests).
  /// Throws a [LocalStoreException] when the database cannot be opened
  /// safely.
  static Future<EncryptedLocalStore> open({
    required File file,
    required SecretStore secrets,
    bool background = true,
  }) async {
    final exists = file.existsSync() && file.lengthSync() > 0;
    final String key;
    try {
      key = await DatabaseKey.obtain(secrets, databaseExists: exists);
    } on SecretStoreException {
      // Callers handle LocalStoreException; the secret store's message is
      // safe but does not say what it means for the database.
      throw const StoreOpenException(
        'Windows secure storage could not be read, so the database key is '
        'not available. Sign out of Windows and back in, then try again.',
      );
    }
    await file.parent.create(recursive: true);

    // Step 2: verify on this isolate, where the exceptions keep their types.
    final probe = _openRaw(file);
    try {
      DatabaseKey.apply(probe, key);
    } finally {
      probe.close();
    }

    void setup(sqlite.Database db) => DatabaseKey.apply(db, key);
    final executor = background
        ? NativeDatabase.createInBackground(file, setup: setup)
        : NativeDatabase(file, setup: setup);
    final db = AppDatabase(executor);
    try {
      // Opening runs the setup and the migrations.
      await db.customSelect('SELECT 1').get();
    } on LocalStoreException {
      await db.close();
      rethrow;
    } on Object catch (e) {
      await db.close();
      if (e is DriftRemoteException) {
        final cause = e.remoteCause;
        if (cause is LocalStoreException) throw cause;
      }
      if (e.toString().contains('StoreVersionException')) {
        throw const StoreVersionException(
          'The local database was written by a newer version of the app. '
          'Update the app.',
        );
      }
      throw const StoreOpenException('The local database could not be opened.');
    }

    if (isPlainSqliteFile(file)) {
      await db.close();
      throw const StoreNotEncryptedException(
        'The local database file is not encrypted. The app will not use it. '
        'Delete all local data to start over.',
      );
    }
    return EncryptedLocalStore._(db, file);
  }

  static sqlite.Database _openRaw(File file) {
    try {
      return sqlite.sqlite3.open(file.path);
    } on Object {
      throw const StoreOpenException(
        'The local database file could not be opened.',
      );
    }
  }

  /// Whether [file] starts with the plain (unencrypted) SQLite header.
  static bool isPlainSqliteFile(File file) {
    if (!file.existsSync()) return false;
    final handle = file.openSync();
    try {
      final head = handle.readSync(plainHeader.length);
      if (head.length < plainHeader.length) return false;
      for (var i = 0; i < plainHeader.length; i++) {
        if (head[i] != plainHeader[i]) return false;
      }
      return true;
    } finally {
      handle.closeSync();
    }
  }

  final AppDatabase _db;

  /// The database file.
  final File file;

  static int _ms(DateTime t) => t.toUtc().millisecondsSinceEpoch;
  static Object? _decode(String json) => jsonDecode(json);
  static String _encode(Object? value) => jsonEncode(value);

  @override
  Future<AppConfig?> loadConfig() async {
    final row = await (_db.select(
      _db.configTable,
    )..where((t) => t.id.equals(1))).getSingleOrNull();
    return row == null ? null : AppConfig.fromJson(_decode(row.json));
  }

  @override
  Future<void> saveConfig(AppConfig config) => _db
      .into(_db.configTable)
      .insertOnConflictUpdate(
        ConfigTableCompanion.insert(
          id: const Value(1),
          schemaVersion: AppConfig.currentSchemaVersion,
          json: _encode(config.toJson()),
          updatedAt: _ms(DateTime.now()),
        ),
      );

  @override
  Future<List<Device>> loadDevices() async => [
    for (final row in await _db.select(_db.deviceTable).get())
      Device.fromJson(_decode(row.json)),
  ];

  @override
  Future<void> saveDevices({
    Iterable<Device> upsert = const [],
    Iterable<String> delete = const [],
  }) => _db.transaction(() async {
    final ids = delete.toList();
    if (ids.isNotEmpty) {
      await (_db.delete(_db.deviceTable)..where((t) => t.id.isIn(ids))).go();
    }
    final now = _ms(DateTime.now());
    await _db.batch((b) {
      b.insertAllOnConflictUpdate(_db.deviceTable, [
        for (final d in upsert)
          DeviceTableCompanion.insert(
            id: d.id,
            json: _encode(d.toJson()),
            updatedAt: now,
          ),
      ]);
    });
  });

  @override
  Future<List<Observation>> loadObservations() async => [
    for (final row in await _db.select(_db.observationTable).get())
      Observation.fromJson(_decode(row.json)),
  ];

  @override
  Future<void> saveObservations(Iterable<Observation> observations) {
    final newest = <String, Observation>{};
    for (final o in observations) {
      final current = newest[o.key];
      if (current == null || o.observedAt.isAfter(current.observedAt)) {
        newest[o.key] = o;
      }
    }
    if (newest.isEmpty) return Future.value();
    return _db.batch((b) {
      for (final o in newest.values) {
        b.insert(
          _db.observationTable,
          ObservationTableCompanion.insert(
            identityKey: o.key,
            sourceId: o.sourceId,
            observedAt: _ms(o.observedAt),
            json: _encode(o.toJson()),
          ),
          // Keep the newer of the stored and the new reading.
          onConflict: DoUpdate<$ObservationTableTable, ObservationRow>(
            (_) => ObservationTableCompanion(
              sourceId: Value(o.sourceId),
              observedAt: Value(_ms(o.observedAt)),
              json: Value(_encode(o.toJson())),
            ),
            where: (old) =>
                old.observedAt.isSmallerOrEqualValue(_ms(o.observedAt)),
          ),
        );
      }
    });
  }

  @override
  Future<Map<String, FusedStatus>> loadStatuses() async => {
    for (final row in await _db.select(_db.statusTable).get())
      row.deviceId: FusedStatus.fromJson(_decode(row.json)),
  };

  @override
  Future<void> saveStatuses({
    Iterable<FusedStatus> upsert = const [],
    Iterable<String> delete = const [],
  }) => _db.transaction(() async {
    final ids = delete.toList();
    if (ids.isNotEmpty) {
      await (_db.delete(
        _db.statusTable,
      )..where((t) => t.deviceId.isIn(ids))).go();
    }
    await _db.batch((b) {
      b.insertAllOnConflictUpdate(_db.statusTable, [
        for (final s in upsert)
          StatusTableCompanion.insert(
            deviceId: s.deviceId,
            state: s.state.name,
            json: _encode(s.toJson()),
          ),
      ]);
    });
  });

  @override
  Future<Map<String, SourceHealth>> loadSourceHealth() async => {
    for (final row in await _db.select(_db.healthTable).get())
      row.sourceId: SourceHealth.fromJson(_decode(row.json)),
  };

  @override
  Future<void> saveSourceHealth(SourceHealth health) => _db
      .into(_db.healthTable)
      .insertOnConflictUpdate(
        HealthTableCompanion.insert(
          sourceId: health.sourceId,
          json: _encode(health.toJson()),
        ),
      );

  @override
  Future<void> deleteSourceHealth(String sourceId) => (_db.delete(
    _db.healthTable,
  )..where((t) => t.sourceId.equals(sourceId))).go();

  @override
  Future<List<NetworkBaseline>> loadBaselineVersions(String baselineId) async {
    final rows =
        await (_db.select(_db.baselineTable)
              ..where((t) => t.baselineId.equals(baselineId))
              ..orderBy([(t) => OrderingTerm.asc(t.version)]))
            .get();
    return [for (final r in rows) NetworkBaseline.fromJson(_decode(r.json))];
  }

  @override
  Future<void> saveBaselineVersion(NetworkBaseline baseline) => _db
      .into(_db.baselineTable)
      .insertOnConflictUpdate(
        BaselineTableCompanion.insert(
          baselineId: baseline.id,
          version: baseline.version,
          createdAt: _ms(baseline.createdAt),
          json: _encode(baseline.toJson()),
        ),
      );

  @override
  Future<void> deleteBaseline(String baselineId) => (_db.delete(
    _db.baselineTable,
  )..where((t) => t.baselineId.equals(baselineId))).go();

  @override
  Future<List<ScheduleEntry>> loadScheduleEntries(DateTime day) async {
    final rows =
        await (_db.select(_db.scheduleTable)
              ..where((t) => t.day.equals(localDayKey(day)))
              ..orderBy([(t) => OrderingTerm.asc(t.id)]))
            .get();
    return [for (final r in rows) ScheduleEntry.fromJson(_decode(r.json))];
  }

  @override
  Future<void> replaceScheduleEntries(
    DateTime day,
    String sourceId,
    List<ScheduleEntry> entries,
  ) => _db.transaction(() async {
    final key = localDayKey(day);
    await (_db.delete(
      _db.scheduleTable,
    )..where((t) => t.day.equals(key) & t.sourceId.equals(sourceId))).go();
    await _db.batch((b) {
      b.insertAll(_db.scheduleTable, [
        for (final e in entries)
          ScheduleTableCompanion.insert(
            day: key,
            sourceId: sourceId,
            json: _encode(e.toJson()),
          ),
      ]);
    });
  });

  @override
  Future<ReviewDecisions> loadDecisions() async {
    final rows = await (_db.select(
      _db.decisionTable,
    )..orderBy([(t) => OrderingTerm.asc(t.id)])).get();
    final links = <ManualLink>[];
    final splits = <ManualSplit>[];
    final rooms = <RoomAssignment>[];
    for (final row in rows) {
      final json = _decode(row.json);
      switch (row.kind) {
        case 'link':
          links.add(ManualLink.fromJson(json));
        case 'split':
          splits.add(ManualSplit.fromJson(json));
        case 'room':
          rooms.add(RoomAssignment.fromJson(json));
      }
    }
    return ReviewDecisions(links: links, splits: splits, rooms: rooms);
  }

  @override
  Future<void> saveDecisions(ReviewDecisions decisions) =>
      _db.transaction(() async {
        await _db.delete(_db.decisionTable).go();
        await _db.batch((b) {
          b.insertAll(_db.decisionTable, [
            for (final l in decisions.links)
              DecisionTableCompanion.insert(
                kind: 'link',
                json: _encode(l.toJson()),
              ),
            for (final s in decisions.splits)
              DecisionTableCompanion.insert(
                kind: 'split',
                json: _encode(s.toJson()),
              ),
            for (final r in decisions.rooms)
              DecisionTableCompanion.insert(
                kind: 'room',
                json: _encode(r.toJson()),
              ),
          ]);
        });
      });

  @override
  Future<List<Incident>> loadIncidents() async {
    final rows = await (_db.select(
      _db.incidentTable,
    )..orderBy([(t) => OrderingTerm.desc(t.openedAt)])).get();
    return [for (final r in rows) Incident.fromJson(_decode(r.json))];
  }

  @override
  Future<void> saveIncident(Incident incident) => _db
      .into(_db.incidentTable)
      .insertOnConflictUpdate(
        IncidentTableCompanion.insert(
          id: incident.id,
          state: incident.state.name,
          openedAt: _ms(incident.openedAt),
          closedAt: Value(
            incident.closedAt == null ? null : _ms(incident.closedAt!),
          ),
          json: _encode(incident.toJson()),
        ),
      );

  @override
  Future<IncidentPlans?> loadPlans(String incidentId) async {
    final row = await (_db.select(
      _db.planTable,
    )..where((t) => t.incidentId.equals(incidentId))).getSingleOrNull();
    if (row == null) return null;
    final previous = row.previousJson;
    return IncidentPlans(
      current: Plan.fromJson(_decode(row.json)),
      previous: previous == null ? null : Plan.fromJson(_decode(previous)),
    );
  }

  @override
  Future<void> savePlan(String incidentId, Plan plan) =>
      _db.transaction(() async {
        final old = await (_db.select(
          _db.planTable,
        )..where((t) => t.incidentId.equals(incidentId))).getSingleOrNull();
        await _db
            .into(_db.planTable)
            .insertOnConflictUpdate(
              PlanTableCompanion.insert(
                incidentId: incidentId,
                json: _encode(plan.toJson()),
                previousJson: Value(old?.json),
                updatedAt: _ms(DateTime.now()),
              ),
            );
      });

  @override
  Future<void> deleteIncident(String incidentId) => _db.transaction(() async {
    await (_db.delete(
      _db.planTable,
    )..where((t) => t.incidentId.equals(incidentId))).go();
    await (_db.delete(
      _db.incidentTable,
    )..where((t) => t.id.equals(incidentId))).go();
  });

  static const String _templatesSavedKey = 'templatesSaved';

  @override
  Future<List<MessageTemplate>?> loadTemplates() async {
    final saved = await (_db.select(
      _db.metaTable,
    )..where((t) => t.key.equals(_templatesSavedKey))).getSingleOrNull();
    if (saved == null) return null;
    final rows = await (_db.select(
      _db.templateTable,
    )..orderBy([(t) => OrderingTerm.asc(t.position)])).get();
    return [for (final r in rows) MessageTemplate.fromJson(_decode(r.json))];
  }

  @override
  Future<void> saveTemplates(List<MessageTemplate> templates) =>
      _db.transaction(() async {
        await _db.delete(_db.templateTable).go();
        await _db.batch((b) {
          b.insertAll(_db.templateTable, [
            for (var i = 0; i < templates.length; i++)
              TemplateTableCompanion.insert(
                id: templates[i].id,
                position: i,
                json: _encode(templates[i].toJson()),
              ),
          ]);
        });
        await _db
            .into(_db.metaTable)
            .insertOnConflictUpdate(
              MetaTableCompanion.insert(key: _templatesSavedKey, value: '1'),
            );
      });

  static const String _preferencePrefix = 'prefs.';

  @override
  Future<Map<String, Object?>?> loadPreferences(String key) async {
    final row = await (_db.select(
      _db.metaTable,
    )..where((t) => t.key.equals('$_preferencePrefix$key'))).getSingleOrNull();
    return row == null
        ? null
        : (_decode(row.value)! as Map).cast<String, Object?>();
  }

  @override
  Future<void> savePreferences(String key, Map<String, Object?> values) => _db
      .into(_db.metaTable)
      .insertOnConflictUpdate(
        MetaTableCompanion.insert(
          key: '$_preferencePrefix$key',
          value: _encode(values),
        ),
      );

  @override
  Future<PruneReport> prune(RetentionSettings retention, DateTime now) {
    final cut = RetentionCutoffs(retention, now);
    return _db.transaction(() async {
      final old =
          await (_db.select(_db.incidentTable)..where(
                (t) =>
                    t.closedAt.isNotNull() &
                    t.state.equals(IncidentState.closed.name) &
                    t.closedAt.isSmallerThanValue(
                      _ms(cut.closedIncidentsBefore),
                    ),
              ))
              .get();
      final ids = [for (final r in old) r.id];
      if (ids.isNotEmpty) {
        await (_db.delete(
          _db.planTable,
        )..where((t) => t.incidentId.isIn(ids))).go();
        await (_db.delete(
          _db.incidentTable,
        )..where((t) => t.id.isIn(ids))).go();
      }
      final observations =
          await (_db.delete(_db.observationTable)..where(
                (t) => t.observedAt.isSmallerThanValue(
                  _ms(cut.observationsBefore),
                ),
              ))
              .go();
      final schedule = await (_db.delete(
        _db.scheduleTable,
      )..where((t) => t.day.isSmallerThanValue(cut.scheduleDaysBefore))).go();
      return PruneReport(
        incidents: ids.length,
        observations: observations,
        scheduleEntries: schedule,
      );
    });
  }

  @override
  Future<void> close() => _db.close();
}

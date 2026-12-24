import 'package:drift/drift.dart';

import '../store_errors.dart';
import 'tables.dart';

part 'app_database.g.dart';

/// The drift database behind `EncryptedLocalStore`.
///
/// ## Migrations
///
/// The schema version is SQLite's `user_version`, which drift manages.
///
/// 1. Every schema change bumps [schemaVersion] by one and adds one step to
///    [migration]'s `onUpgrade`, guarded by `if (from < N)`, so a database
///    several versions old runs every step in order. Shipped steps are
///    never edited.
/// 2. Model changes inside the stored JSON usually need no migration: each
///    adr_core codec reads older shapes (missing fields take defaults), and
///    `AppConfig` carries its own `schemaVersion`.
/// 3. A database written by a newer app version (its `user_version` is
///    above [schemaVersion]) is refused with a [StoreVersionException]
///    rather than opened, so an older build can never damage newer data.
/// 4. Steps that rewrite data run inside drift's migration transaction, so a
///    failed step leaves the old schema in place.
@DriftDatabase(
  tables: [
    ConfigTable,
    DeviceTable,
    ObservationTable,
    StatusTable,
    HealthTable,
    BaselineTable,
    ScheduleTable,
    DecisionTable,
    IncidentTable,
    PlanTable,
    TemplateTable,
    MetaTable,
  ],
)
class AppDatabase extends _$AppDatabase {
  /// Opens the database on [executor]. Use `EncryptedLocalStore.open`,
  /// which applies the encryption key first.
  AppDatabase(super.executor);

  @override
  int get schemaVersion => 1;

  @override
  MigrationStrategy get migration => MigrationStrategy(
    onCreate: (m) => m.createAll(),
    onUpgrade: (m, from, to) async {
      if (from > to) {
        throw StoreVersionException(
          'The local database was written by a newer version of the app '
          '(schema $from; this version reads up to $to). Update the app.',
        );
      }
      // Future steps go here, oldest first:
      // if (from < 2) { await m.addColumn(...); }
    },
  );
}

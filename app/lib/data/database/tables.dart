import 'package:drift/drift.dart';

// The schema of the encrypted local database. Every record is the adr_core
// JSON of one model object; the other columns exist for lookups and
// retention pruning. Times are UTC milliseconds since the epoch.
//
// Changing a table here changes the schema: bump
// `AppDatabase.schemaVersion` and add a step to its migration (see the
// migration notes in app_database.dart).

/// The configuration: one row, ID 1.
@DataClassName('ConfigRow')
class ConfigTable extends Table {
  @override
  String get tableName => 'config';

  /// Always 1.
  IntColumn get id => integer()();

  /// `AppConfig.currentSchemaVersion` when it was written.
  IntColumn get schemaVersion => integer()();

  /// `AppConfig.toJson()`.
  TextColumn get json => text()();

  /// When it was saved.
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Canonical devices, with the commander's flags.
@DataClassName('DeviceRow')
class DeviceTable extends Table {
  @override
  String get tableName => 'devices';

  /// `Device.id`.
  TextColumn get id => text()();

  /// `Device.toJson()`.
  TextColumn get json => text()();

  /// When it was saved.
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// The latest observation of each identity.
@DataClassName('ObservationRow')
@TableIndex(name: 'observations_observed_at', columns: {#observedAt})
class ObservationTable extends Table {
  @override
  String get tableName => 'observations';

  /// `Observation.key` (`sourceId/nativeId`).
  TextColumn get identityKey => text()();

  /// The source.
  TextColumn get sourceId => text()();

  /// `Observation.observedAt`.
  IntColumn get observedAt => integer()();

  /// `Observation.toJson()`.
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {identityKey};
}

/// The latest fused status of each device.
@DataClassName('StatusRow')
class StatusTable extends Table {
  @override
  String get tableName => 'fused_statuses';

  /// `FusedStatus.deviceId`.
  TextColumn get deviceId => text()();

  /// `DeviceState.name`.
  TextColumn get state => text()();

  /// `FusedStatus.toJson()`.
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {deviceId};
}

/// The last health record of each source.
@DataClassName('HealthRow')
class HealthTable extends Table {
  @override
  String get tableName => 'source_health';

  /// `SourceHealth.sourceId`.
  TextColumn get sourceId => text()();

  /// `SourceHealth.toJson()`.
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {sourceId};
}

/// Every saved version of every network baseline.
@DataClassName('BaselineRow')
class BaselineTable extends Table {
  @override
  String get tableName => 'baselines';

  /// `NetworkBaseline.id`.
  TextColumn get baselineId => text()();

  /// `NetworkBaseline.version`.
  IntColumn get version => integer()();

  /// `NetworkBaseline.createdAt`.
  IntColumn get createdAt => integer()();

  /// `NetworkBaseline.toJson()`.
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {baselineId, version};
}

/// Schedule entries by local day. Entries carry no person fields.
@DataClassName('ScheduleRow')
@TableIndex(name: 'schedule_entries_day', columns: {#day})
class ScheduleTable extends Table {
  @override
  String get tableName => 'schedule_entries';

  /// Row ID.
  IntColumn get id => integer().autoIncrement()();

  /// Local day, `yyyy-MM-dd`.
  TextColumn get day => text()();

  /// The schedule source.
  TextColumn get sourceId => text()();

  /// `ScheduleEntry.toJson()`.
  TextColumn get json => text()();
}

/// Review-queue decisions: manual links, splits and room assignments.
@DataClassName('DecisionRow')
class DecisionTable extends Table {
  @override
  String get tableName => 'review_decisions';

  /// Row ID.
  IntColumn get id => integer().autoIncrement()();

  /// `link`, `split` or `room`.
  TextColumn get kind => text()();

  /// The decision's JSON.
  TextColumn get json => text()();
}

/// Incidents, including timeline, room work and technicians.
@DataClassName('IncidentRow')
class IncidentTable extends Table {
  @override
  String get tableName => 'incidents';

  /// `Incident.id`.
  TextColumn get id => text()();

  /// `IncidentState.name`.
  TextColumn get state => text()();

  /// `Incident.openedAt`.
  IntColumn get openedAt => integer()();

  /// `Incident.closedAt`.
  IntColumn get closedAt => integer().nullable()();

  /// `Incident.toJson()`.
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Each incident's current plan and the plan before it.
@DataClassName('PlanRow')
class PlanTable extends Table {
  @override
  String get tableName => 'incident_plans';

  /// The incident.
  TextColumn get incidentId => text()();

  /// The current `Plan.toJson()`.
  TextColumn get json => text()();

  /// The previous plan, if any.
  TextColumn get previousJson => text().nullable()();

  /// When the current plan was saved.
  IntColumn get updatedAt => integer()();

  @override
  Set<Column<Object>> get primaryKey => {incidentId};
}

/// Message templates, in display order.
@DataClassName('TemplateRow')
class TemplateTable extends Table {
  @override
  String get tableName => 'message_templates';

  /// `MessageTemplate.id`.
  TextColumn get id => text()();

  /// Display order.
  IntColumn get position => integer()();

  /// `MessageTemplate.toJson()`.
  TextColumn get json => text()();

  @override
  Set<Column<Object>> get primaryKey => {id};
}

/// Small facts about the database itself, such as whether templates were
/// ever saved.
@DataClassName('MetaRow')
class MetaTable extends Table {
  @override
  String get tableName => 'meta';

  /// The key.
  TextColumn get key => text()();

  /// The value.
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

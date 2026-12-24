// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_database.dart';

// ignore_for_file: type=lint
class $ConfigTableTable extends ConfigTable
    with TableInfo<$ConfigTableTable, ConfigRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ConfigTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _schemaVersionMeta = const VerificationMeta(
    'schemaVersion',
  );
  @override
  late final GeneratedColumn<int> schemaVersion = GeneratedColumn<int>(
    'schema_version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, schemaVersion, json, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'config';
  @override
  VerificationContext validateIntegrity(
    Insertable<ConfigRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('schema_version')) {
      context.handle(
        _schemaVersionMeta,
        schemaVersion.isAcceptableOrUnknown(
          data['schema_version']!,
          _schemaVersionMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_schemaVersionMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ConfigRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ConfigRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      schemaVersion: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}schema_version'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $ConfigTableTable createAlias(String alias) {
    return $ConfigTableTable(attachedDatabase, alias);
  }
}

class ConfigRow extends DataClass implements Insertable<ConfigRow> {
  /// Always 1.
  final int id;

  /// `AppConfig.currentSchemaVersion` when it was written.
  final int schemaVersion;

  /// `AppConfig.toJson()`.
  final String json;

  /// When it was saved.
  final int updatedAt;
  const ConfigRow({
    required this.id,
    required this.schemaVersion,
    required this.json,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['schema_version'] = Variable<int>(schemaVersion);
    map['json'] = Variable<String>(json);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  ConfigTableCompanion toCompanion(bool nullToAbsent) {
    return ConfigTableCompanion(
      id: Value(id),
      schemaVersion: Value(schemaVersion),
      json: Value(json),
      updatedAt: Value(updatedAt),
    );
  }

  factory ConfigRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ConfigRow(
      id: serializer.fromJson<int>(json['id']),
      schemaVersion: serializer.fromJson<int>(json['schemaVersion']),
      json: serializer.fromJson<String>(json['json']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'schemaVersion': serializer.toJson<int>(schemaVersion),
      'json': serializer.toJson<String>(json),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  ConfigRow copyWith({
    int? id,
    int? schemaVersion,
    String? json,
    int? updatedAt,
  }) => ConfigRow(
    id: id ?? this.id,
    schemaVersion: schemaVersion ?? this.schemaVersion,
    json: json ?? this.json,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  ConfigRow copyWithCompanion(ConfigTableCompanion data) {
    return ConfigRow(
      id: data.id.present ? data.id.value : this.id,
      schemaVersion: data.schemaVersion.present
          ? data.schemaVersion.value
          : this.schemaVersion,
      json: data.json.present ? data.json.value : this.json,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ConfigRow(')
          ..write('id: $id, ')
          ..write('schemaVersion: $schemaVersion, ')
          ..write('json: $json, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, schemaVersion, json, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ConfigRow &&
          other.id == this.id &&
          other.schemaVersion == this.schemaVersion &&
          other.json == this.json &&
          other.updatedAt == this.updatedAt);
}

class ConfigTableCompanion extends UpdateCompanion<ConfigRow> {
  final Value<int> id;
  final Value<int> schemaVersion;
  final Value<String> json;
  final Value<int> updatedAt;
  const ConfigTableCompanion({
    this.id = const Value.absent(),
    this.schemaVersion = const Value.absent(),
    this.json = const Value.absent(),
    this.updatedAt = const Value.absent(),
  });
  ConfigTableCompanion.insert({
    this.id = const Value.absent(),
    required int schemaVersion,
    required String json,
    required int updatedAt,
  }) : schemaVersion = Value(schemaVersion),
       json = Value(json),
       updatedAt = Value(updatedAt);
  static Insertable<ConfigRow> custom({
    Expression<int>? id,
    Expression<int>? schemaVersion,
    Expression<String>? json,
    Expression<int>? updatedAt,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (schemaVersion != null) 'schema_version': schemaVersion,
      if (json != null) 'json': json,
      if (updatedAt != null) 'updated_at': updatedAt,
    });
  }

  ConfigTableCompanion copyWith({
    Value<int>? id,
    Value<int>? schemaVersion,
    Value<String>? json,
    Value<int>? updatedAt,
  }) {
    return ConfigTableCompanion(
      id: id ?? this.id,
      schemaVersion: schemaVersion ?? this.schemaVersion,
      json: json ?? this.json,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (schemaVersion.present) {
      map['schema_version'] = Variable<int>(schemaVersion.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ConfigTableCompanion(')
          ..write('id: $id, ')
          ..write('schemaVersion: $schemaVersion, ')
          ..write('json: $json, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }
}

class $DeviceTableTable extends DeviceTable
    with TableInfo<$DeviceTableTable, DeviceRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DeviceTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, json, updatedAt];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'devices';
  @override
  VerificationContext validateIntegrity(
    Insertable<DeviceRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DeviceRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DeviceRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $DeviceTableTable createAlias(String alias) {
    return $DeviceTableTable(attachedDatabase, alias);
  }
}

class DeviceRow extends DataClass implements Insertable<DeviceRow> {
  /// `Device.id`.
  final String id;

  /// `Device.toJson()`.
  final String json;

  /// When it was saved.
  final int updatedAt;
  const DeviceRow({
    required this.id,
    required this.json,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['json'] = Variable<String>(json);
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  DeviceTableCompanion toCompanion(bool nullToAbsent) {
    return DeviceTableCompanion(
      id: Value(id),
      json: Value(json),
      updatedAt: Value(updatedAt),
    );
  }

  factory DeviceRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DeviceRow(
      id: serializer.fromJson<String>(json['id']),
      json: serializer.fromJson<String>(json['json']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'json': serializer.toJson<String>(json),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  DeviceRow copyWith({String? id, String? json, int? updatedAt}) => DeviceRow(
    id: id ?? this.id,
    json: json ?? this.json,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  DeviceRow copyWithCompanion(DeviceTableCompanion data) {
    return DeviceRow(
      id: data.id.present ? data.id.value : this.id,
      json: data.json.present ? data.json.value : this.json,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DeviceRow(')
          ..write('id: $id, ')
          ..write('json: $json, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, json, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DeviceRow &&
          other.id == this.id &&
          other.json == this.json &&
          other.updatedAt == this.updatedAt);
}

class DeviceTableCompanion extends UpdateCompanion<DeviceRow> {
  final Value<String> id;
  final Value<String> json;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const DeviceTableCompanion({
    this.id = const Value.absent(),
    this.json = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  DeviceTableCompanion.insert({
    required String id,
    required String json,
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       json = Value(json),
       updatedAt = Value(updatedAt);
  static Insertable<DeviceRow> custom({
    Expression<String>? id,
    Expression<String>? json,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (json != null) 'json': json,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  DeviceTableCompanion copyWith({
    Value<String>? id,
    Value<String>? json,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return DeviceTableCompanion(
      id: id ?? this.id,
      json: json ?? this.json,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DeviceTableCompanion(')
          ..write('id: $id, ')
          ..write('json: $json, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ObservationTableTable extends ObservationTable
    with TableInfo<$ObservationTableTable, ObservationRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ObservationTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _identityKeyMeta = const VerificationMeta(
    'identityKey',
  );
  @override
  late final GeneratedColumn<String> identityKey = GeneratedColumn<String>(
    'identity_key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  @override
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _observedAtMeta = const VerificationMeta(
    'observedAt',
  );
  @override
  late final GeneratedColumn<int> observedAt = GeneratedColumn<int>(
    'observed_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    identityKey,
    sourceId,
    observedAt,
    json,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'observations';
  @override
  VerificationContext validateIntegrity(
    Insertable<ObservationRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('identity_key')) {
      context.handle(
        _identityKeyMeta,
        identityKey.isAcceptableOrUnknown(
          data['identity_key']!,
          _identityKeyMeta,
        ),
      );
    } else if (isInserting) {
      context.missing(_identityKeyMeta);
    }
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('observed_at')) {
      context.handle(
        _observedAtMeta,
        observedAt.isAcceptableOrUnknown(data['observed_at']!, _observedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_observedAtMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {identityKey};
  @override
  ObservationRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ObservationRow(
      identityKey: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}identity_key'],
      )!,
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      observedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}observed_at'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
    );
  }

  @override
  $ObservationTableTable createAlias(String alias) {
    return $ObservationTableTable(attachedDatabase, alias);
  }
}

class ObservationRow extends DataClass implements Insertable<ObservationRow> {
  /// `Observation.key` (`sourceId/nativeId`).
  final String identityKey;

  /// The source.
  final String sourceId;

  /// `Observation.observedAt`.
  final int observedAt;

  /// `Observation.toJson()`.
  final String json;
  const ObservationRow({
    required this.identityKey,
    required this.sourceId,
    required this.observedAt,
    required this.json,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['identity_key'] = Variable<String>(identityKey);
    map['source_id'] = Variable<String>(sourceId);
    map['observed_at'] = Variable<int>(observedAt);
    map['json'] = Variable<String>(json);
    return map;
  }

  ObservationTableCompanion toCompanion(bool nullToAbsent) {
    return ObservationTableCompanion(
      identityKey: Value(identityKey),
      sourceId: Value(sourceId),
      observedAt: Value(observedAt),
      json: Value(json),
    );
  }

  factory ObservationRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ObservationRow(
      identityKey: serializer.fromJson<String>(json['identityKey']),
      sourceId: serializer.fromJson<String>(json['sourceId']),
      observedAt: serializer.fromJson<int>(json['observedAt']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'identityKey': serializer.toJson<String>(identityKey),
      'sourceId': serializer.toJson<String>(sourceId),
      'observedAt': serializer.toJson<int>(observedAt),
      'json': serializer.toJson<String>(json),
    };
  }

  ObservationRow copyWith({
    String? identityKey,
    String? sourceId,
    int? observedAt,
    String? json,
  }) => ObservationRow(
    identityKey: identityKey ?? this.identityKey,
    sourceId: sourceId ?? this.sourceId,
    observedAt: observedAt ?? this.observedAt,
    json: json ?? this.json,
  );
  ObservationRow copyWithCompanion(ObservationTableCompanion data) {
    return ObservationRow(
      identityKey: data.identityKey.present
          ? data.identityKey.value
          : this.identityKey,
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      observedAt: data.observedAt.present
          ? data.observedAt.value
          : this.observedAt,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ObservationRow(')
          ..write('identityKey: $identityKey, ')
          ..write('sourceId: $sourceId, ')
          ..write('observedAt: $observedAt, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(identityKey, sourceId, observedAt, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ObservationRow &&
          other.identityKey == this.identityKey &&
          other.sourceId == this.sourceId &&
          other.observedAt == this.observedAt &&
          other.json == this.json);
}

class ObservationTableCompanion extends UpdateCompanion<ObservationRow> {
  final Value<String> identityKey;
  final Value<String> sourceId;
  final Value<int> observedAt;
  final Value<String> json;
  final Value<int> rowid;
  const ObservationTableCompanion({
    this.identityKey = const Value.absent(),
    this.sourceId = const Value.absent(),
    this.observedAt = const Value.absent(),
    this.json = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  ObservationTableCompanion.insert({
    required String identityKey,
    required String sourceId,
    required int observedAt,
    required String json,
    this.rowid = const Value.absent(),
  }) : identityKey = Value(identityKey),
       sourceId = Value(sourceId),
       observedAt = Value(observedAt),
       json = Value(json);
  static Insertable<ObservationRow> custom({
    Expression<String>? identityKey,
    Expression<String>? sourceId,
    Expression<int>? observedAt,
    Expression<String>? json,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (identityKey != null) 'identity_key': identityKey,
      if (sourceId != null) 'source_id': sourceId,
      if (observedAt != null) 'observed_at': observedAt,
      if (json != null) 'json': json,
      if (rowid != null) 'rowid': rowid,
    });
  }

  ObservationTableCompanion copyWith({
    Value<String>? identityKey,
    Value<String>? sourceId,
    Value<int>? observedAt,
    Value<String>? json,
    Value<int>? rowid,
  }) {
    return ObservationTableCompanion(
      identityKey: identityKey ?? this.identityKey,
      sourceId: sourceId ?? this.sourceId,
      observedAt: observedAt ?? this.observedAt,
      json: json ?? this.json,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (identityKey.present) {
      map['identity_key'] = Variable<String>(identityKey.value);
    }
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (observedAt.present) {
      map['observed_at'] = Variable<int>(observedAt.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ObservationTableCompanion(')
          ..write('identityKey: $identityKey, ')
          ..write('sourceId: $sourceId, ')
          ..write('observedAt: $observedAt, ')
          ..write('json: $json, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $StatusTableTable extends StatusTable
    with TableInfo<$StatusTableTable, StatusRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $StatusTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _deviceIdMeta = const VerificationMeta(
    'deviceId',
  );
  @override
  late final GeneratedColumn<String> deviceId = GeneratedColumn<String>(
    'device_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [deviceId, state, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'fused_statuses';
  @override
  VerificationContext validateIntegrity(
    Insertable<StatusRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('device_id')) {
      context.handle(
        _deviceIdMeta,
        deviceId.isAcceptableOrUnknown(data['device_id']!, _deviceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_deviceIdMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {deviceId};
  @override
  StatusRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return StatusRow(
      deviceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}device_id'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
    );
  }

  @override
  $StatusTableTable createAlias(String alias) {
    return $StatusTableTable(attachedDatabase, alias);
  }
}

class StatusRow extends DataClass implements Insertable<StatusRow> {
  /// `FusedStatus.deviceId`.
  final String deviceId;

  /// `DeviceState.name`.
  final String state;

  /// `FusedStatus.toJson()`.
  final String json;
  const StatusRow({
    required this.deviceId,
    required this.state,
    required this.json,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['device_id'] = Variable<String>(deviceId);
    map['state'] = Variable<String>(state);
    map['json'] = Variable<String>(json);
    return map;
  }

  StatusTableCompanion toCompanion(bool nullToAbsent) {
    return StatusTableCompanion(
      deviceId: Value(deviceId),
      state: Value(state),
      json: Value(json),
    );
  }

  factory StatusRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return StatusRow(
      deviceId: serializer.fromJson<String>(json['deviceId']),
      state: serializer.fromJson<String>(json['state']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'deviceId': serializer.toJson<String>(deviceId),
      'state': serializer.toJson<String>(state),
      'json': serializer.toJson<String>(json),
    };
  }

  StatusRow copyWith({String? deviceId, String? state, String? json}) =>
      StatusRow(
        deviceId: deviceId ?? this.deviceId,
        state: state ?? this.state,
        json: json ?? this.json,
      );
  StatusRow copyWithCompanion(StatusTableCompanion data) {
    return StatusRow(
      deviceId: data.deviceId.present ? data.deviceId.value : this.deviceId,
      state: data.state.present ? data.state.value : this.state,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('StatusRow(')
          ..write('deviceId: $deviceId, ')
          ..write('state: $state, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(deviceId, state, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is StatusRow &&
          other.deviceId == this.deviceId &&
          other.state == this.state &&
          other.json == this.json);
}

class StatusTableCompanion extends UpdateCompanion<StatusRow> {
  final Value<String> deviceId;
  final Value<String> state;
  final Value<String> json;
  final Value<int> rowid;
  const StatusTableCompanion({
    this.deviceId = const Value.absent(),
    this.state = const Value.absent(),
    this.json = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  StatusTableCompanion.insert({
    required String deviceId,
    required String state,
    required String json,
    this.rowid = const Value.absent(),
  }) : deviceId = Value(deviceId),
       state = Value(state),
       json = Value(json);
  static Insertable<StatusRow> custom({
    Expression<String>? deviceId,
    Expression<String>? state,
    Expression<String>? json,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (deviceId != null) 'device_id': deviceId,
      if (state != null) 'state': state,
      if (json != null) 'json': json,
      if (rowid != null) 'rowid': rowid,
    });
  }

  StatusTableCompanion copyWith({
    Value<String>? deviceId,
    Value<String>? state,
    Value<String>? json,
    Value<int>? rowid,
  }) {
    return StatusTableCompanion(
      deviceId: deviceId ?? this.deviceId,
      state: state ?? this.state,
      json: json ?? this.json,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (deviceId.present) {
      map['device_id'] = Variable<String>(deviceId.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('StatusTableCompanion(')
          ..write('deviceId: $deviceId, ')
          ..write('state: $state, ')
          ..write('json: $json, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $HealthTableTable extends HealthTable
    with TableInfo<$HealthTableTable, HealthRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $HealthTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  @override
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [sourceId, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'source_health';
  @override
  VerificationContext validateIntegrity(
    Insertable<HealthRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {sourceId};
  @override
  HealthRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return HealthRow(
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
    );
  }

  @override
  $HealthTableTable createAlias(String alias) {
    return $HealthTableTable(attachedDatabase, alias);
  }
}

class HealthRow extends DataClass implements Insertable<HealthRow> {
  /// `SourceHealth.sourceId`.
  final String sourceId;

  /// `SourceHealth.toJson()`.
  final String json;
  const HealthRow({required this.sourceId, required this.json});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['source_id'] = Variable<String>(sourceId);
    map['json'] = Variable<String>(json);
    return map;
  }

  HealthTableCompanion toCompanion(bool nullToAbsent) {
    return HealthTableCompanion(sourceId: Value(sourceId), json: Value(json));
  }

  factory HealthRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return HealthRow(
      sourceId: serializer.fromJson<String>(json['sourceId']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'sourceId': serializer.toJson<String>(sourceId),
      'json': serializer.toJson<String>(json),
    };
  }

  HealthRow copyWith({String? sourceId, String? json}) =>
      HealthRow(sourceId: sourceId ?? this.sourceId, json: json ?? this.json);
  HealthRow copyWithCompanion(HealthTableCompanion data) {
    return HealthRow(
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('HealthRow(')
          ..write('sourceId: $sourceId, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(sourceId, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is HealthRow &&
          other.sourceId == this.sourceId &&
          other.json == this.json);
}

class HealthTableCompanion extends UpdateCompanion<HealthRow> {
  final Value<String> sourceId;
  final Value<String> json;
  final Value<int> rowid;
  const HealthTableCompanion({
    this.sourceId = const Value.absent(),
    this.json = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  HealthTableCompanion.insert({
    required String sourceId,
    required String json,
    this.rowid = const Value.absent(),
  }) : sourceId = Value(sourceId),
       json = Value(json);
  static Insertable<HealthRow> custom({
    Expression<String>? sourceId,
    Expression<String>? json,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (sourceId != null) 'source_id': sourceId,
      if (json != null) 'json': json,
      if (rowid != null) 'rowid': rowid,
    });
  }

  HealthTableCompanion copyWith({
    Value<String>? sourceId,
    Value<String>? json,
    Value<int>? rowid,
  }) {
    return HealthTableCompanion(
      sourceId: sourceId ?? this.sourceId,
      json: json ?? this.json,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('HealthTableCompanion(')
          ..write('sourceId: $sourceId, ')
          ..write('json: $json, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $BaselineTableTable extends BaselineTable
    with TableInfo<$BaselineTableTable, BaselineRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $BaselineTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _baselineIdMeta = const VerificationMeta(
    'baselineId',
  );
  @override
  late final GeneratedColumn<String> baselineId = GeneratedColumn<String>(
    'baseline_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _versionMeta = const VerificationMeta(
    'version',
  );
  @override
  late final GeneratedColumn<int> version = GeneratedColumn<int>(
    'version',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _createdAtMeta = const VerificationMeta(
    'createdAt',
  );
  @override
  late final GeneratedColumn<int> createdAt = GeneratedColumn<int>(
    'created_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [baselineId, version, createdAt, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'baselines';
  @override
  VerificationContext validateIntegrity(
    Insertable<BaselineRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('baseline_id')) {
      context.handle(
        _baselineIdMeta,
        baselineId.isAcceptableOrUnknown(data['baseline_id']!, _baselineIdMeta),
      );
    } else if (isInserting) {
      context.missing(_baselineIdMeta);
    }
    if (data.containsKey('version')) {
      context.handle(
        _versionMeta,
        version.isAcceptableOrUnknown(data['version']!, _versionMeta),
      );
    } else if (isInserting) {
      context.missing(_versionMeta);
    }
    if (data.containsKey('created_at')) {
      context.handle(
        _createdAtMeta,
        createdAt.isAcceptableOrUnknown(data['created_at']!, _createdAtMeta),
      );
    } else if (isInserting) {
      context.missing(_createdAtMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {baselineId, version};
  @override
  BaselineRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return BaselineRow(
      baselineId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}baseline_id'],
      )!,
      version: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}version'],
      )!,
      createdAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}created_at'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
    );
  }

  @override
  $BaselineTableTable createAlias(String alias) {
    return $BaselineTableTable(attachedDatabase, alias);
  }
}

class BaselineRow extends DataClass implements Insertable<BaselineRow> {
  /// `NetworkBaseline.id`.
  final String baselineId;

  /// `NetworkBaseline.version`.
  final int version;

  /// `NetworkBaseline.createdAt`.
  final int createdAt;

  /// `NetworkBaseline.toJson()`.
  final String json;
  const BaselineRow({
    required this.baselineId,
    required this.version,
    required this.createdAt,
    required this.json,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['baseline_id'] = Variable<String>(baselineId);
    map['version'] = Variable<int>(version);
    map['created_at'] = Variable<int>(createdAt);
    map['json'] = Variable<String>(json);
    return map;
  }

  BaselineTableCompanion toCompanion(bool nullToAbsent) {
    return BaselineTableCompanion(
      baselineId: Value(baselineId),
      version: Value(version),
      createdAt: Value(createdAt),
      json: Value(json),
    );
  }

  factory BaselineRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return BaselineRow(
      baselineId: serializer.fromJson<String>(json['baselineId']),
      version: serializer.fromJson<int>(json['version']),
      createdAt: serializer.fromJson<int>(json['createdAt']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'baselineId': serializer.toJson<String>(baselineId),
      'version': serializer.toJson<int>(version),
      'createdAt': serializer.toJson<int>(createdAt),
      'json': serializer.toJson<String>(json),
    };
  }

  BaselineRow copyWith({
    String? baselineId,
    int? version,
    int? createdAt,
    String? json,
  }) => BaselineRow(
    baselineId: baselineId ?? this.baselineId,
    version: version ?? this.version,
    createdAt: createdAt ?? this.createdAt,
    json: json ?? this.json,
  );
  BaselineRow copyWithCompanion(BaselineTableCompanion data) {
    return BaselineRow(
      baselineId: data.baselineId.present
          ? data.baselineId.value
          : this.baselineId,
      version: data.version.present ? data.version.value : this.version,
      createdAt: data.createdAt.present ? data.createdAt.value : this.createdAt,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('BaselineRow(')
          ..write('baselineId: $baselineId, ')
          ..write('version: $version, ')
          ..write('createdAt: $createdAt, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(baselineId, version, createdAt, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is BaselineRow &&
          other.baselineId == this.baselineId &&
          other.version == this.version &&
          other.createdAt == this.createdAt &&
          other.json == this.json);
}

class BaselineTableCompanion extends UpdateCompanion<BaselineRow> {
  final Value<String> baselineId;
  final Value<int> version;
  final Value<int> createdAt;
  final Value<String> json;
  final Value<int> rowid;
  const BaselineTableCompanion({
    this.baselineId = const Value.absent(),
    this.version = const Value.absent(),
    this.createdAt = const Value.absent(),
    this.json = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  BaselineTableCompanion.insert({
    required String baselineId,
    required int version,
    required int createdAt,
    required String json,
    this.rowid = const Value.absent(),
  }) : baselineId = Value(baselineId),
       version = Value(version),
       createdAt = Value(createdAt),
       json = Value(json);
  static Insertable<BaselineRow> custom({
    Expression<String>? baselineId,
    Expression<int>? version,
    Expression<int>? createdAt,
    Expression<String>? json,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (baselineId != null) 'baseline_id': baselineId,
      if (version != null) 'version': version,
      if (createdAt != null) 'created_at': createdAt,
      if (json != null) 'json': json,
      if (rowid != null) 'rowid': rowid,
    });
  }

  BaselineTableCompanion copyWith({
    Value<String>? baselineId,
    Value<int>? version,
    Value<int>? createdAt,
    Value<String>? json,
    Value<int>? rowid,
  }) {
    return BaselineTableCompanion(
      baselineId: baselineId ?? this.baselineId,
      version: version ?? this.version,
      createdAt: createdAt ?? this.createdAt,
      json: json ?? this.json,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (baselineId.present) {
      map['baseline_id'] = Variable<String>(baselineId.value);
    }
    if (version.present) {
      map['version'] = Variable<int>(version.value);
    }
    if (createdAt.present) {
      map['created_at'] = Variable<int>(createdAt.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('BaselineTableCompanion(')
          ..write('baselineId: $baselineId, ')
          ..write('version: $version, ')
          ..write('createdAt: $createdAt, ')
          ..write('json: $json, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $ScheduleTableTable extends ScheduleTable
    with TableInfo<$ScheduleTableTable, ScheduleRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $ScheduleTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _dayMeta = const VerificationMeta('day');
  @override
  late final GeneratedColumn<String> day = GeneratedColumn<String>(
    'day',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _sourceIdMeta = const VerificationMeta(
    'sourceId',
  );
  @override
  late final GeneratedColumn<String> sourceId = GeneratedColumn<String>(
    'source_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, day, sourceId, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'schedule_entries';
  @override
  VerificationContext validateIntegrity(
    Insertable<ScheduleRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('day')) {
      context.handle(
        _dayMeta,
        day.isAcceptableOrUnknown(data['day']!, _dayMeta),
      );
    } else if (isInserting) {
      context.missing(_dayMeta);
    }
    if (data.containsKey('source_id')) {
      context.handle(
        _sourceIdMeta,
        sourceId.isAcceptableOrUnknown(data['source_id']!, _sourceIdMeta),
      );
    } else if (isInserting) {
      context.missing(_sourceIdMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  ScheduleRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return ScheduleRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      day: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}day'],
      )!,
      sourceId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}source_id'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
    );
  }

  @override
  $ScheduleTableTable createAlias(String alias) {
    return $ScheduleTableTable(attachedDatabase, alias);
  }
}

class ScheduleRow extends DataClass implements Insertable<ScheduleRow> {
  /// Row ID.
  final int id;

  /// Local day, `yyyy-MM-dd`.
  final String day;

  /// The schedule source.
  final String sourceId;

  /// `ScheduleEntry.toJson()`.
  final String json;
  const ScheduleRow({
    required this.id,
    required this.day,
    required this.sourceId,
    required this.json,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['day'] = Variable<String>(day);
    map['source_id'] = Variable<String>(sourceId);
    map['json'] = Variable<String>(json);
    return map;
  }

  ScheduleTableCompanion toCompanion(bool nullToAbsent) {
    return ScheduleTableCompanion(
      id: Value(id),
      day: Value(day),
      sourceId: Value(sourceId),
      json: Value(json),
    );
  }

  factory ScheduleRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return ScheduleRow(
      id: serializer.fromJson<int>(json['id']),
      day: serializer.fromJson<String>(json['day']),
      sourceId: serializer.fromJson<String>(json['sourceId']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'day': serializer.toJson<String>(day),
      'sourceId': serializer.toJson<String>(sourceId),
      'json': serializer.toJson<String>(json),
    };
  }

  ScheduleRow copyWith({
    int? id,
    String? day,
    String? sourceId,
    String? json,
  }) => ScheduleRow(
    id: id ?? this.id,
    day: day ?? this.day,
    sourceId: sourceId ?? this.sourceId,
    json: json ?? this.json,
  );
  ScheduleRow copyWithCompanion(ScheduleTableCompanion data) {
    return ScheduleRow(
      id: data.id.present ? data.id.value : this.id,
      day: data.day.present ? data.day.value : this.day,
      sourceId: data.sourceId.present ? data.sourceId.value : this.sourceId,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('ScheduleRow(')
          ..write('id: $id, ')
          ..write('day: $day, ')
          ..write('sourceId: $sourceId, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, day, sourceId, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ScheduleRow &&
          other.id == this.id &&
          other.day == this.day &&
          other.sourceId == this.sourceId &&
          other.json == this.json);
}

class ScheduleTableCompanion extends UpdateCompanion<ScheduleRow> {
  final Value<int> id;
  final Value<String> day;
  final Value<String> sourceId;
  final Value<String> json;
  const ScheduleTableCompanion({
    this.id = const Value.absent(),
    this.day = const Value.absent(),
    this.sourceId = const Value.absent(),
    this.json = const Value.absent(),
  });
  ScheduleTableCompanion.insert({
    this.id = const Value.absent(),
    required String day,
    required String sourceId,
    required String json,
  }) : day = Value(day),
       sourceId = Value(sourceId),
       json = Value(json);
  static Insertable<ScheduleRow> custom({
    Expression<int>? id,
    Expression<String>? day,
    Expression<String>? sourceId,
    Expression<String>? json,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (day != null) 'day': day,
      if (sourceId != null) 'source_id': sourceId,
      if (json != null) 'json': json,
    });
  }

  ScheduleTableCompanion copyWith({
    Value<int>? id,
    Value<String>? day,
    Value<String>? sourceId,
    Value<String>? json,
  }) {
    return ScheduleTableCompanion(
      id: id ?? this.id,
      day: day ?? this.day,
      sourceId: sourceId ?? this.sourceId,
      json: json ?? this.json,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (day.present) {
      map['day'] = Variable<String>(day.value);
    }
    if (sourceId.present) {
      map['source_id'] = Variable<String>(sourceId.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('ScheduleTableCompanion(')
          ..write('id: $id, ')
          ..write('day: $day, ')
          ..write('sourceId: $sourceId, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }
}

class $DecisionTableTable extends DecisionTable
    with TableInfo<$DecisionTableTable, DecisionRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $DecisionTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<int> id = GeneratedColumn<int>(
    'id',
    aliasedName,
    false,
    hasAutoIncrement: true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'PRIMARY KEY AUTOINCREMENT',
    ),
  );
  static const VerificationMeta _kindMeta = const VerificationMeta('kind');
  @override
  late final GeneratedColumn<String> kind = GeneratedColumn<String>(
    'kind',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, kind, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'review_decisions';
  @override
  VerificationContext validateIntegrity(
    Insertable<DecisionRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    }
    if (data.containsKey('kind')) {
      context.handle(
        _kindMeta,
        kind.isAcceptableOrUnknown(data['kind']!, _kindMeta),
      );
    } else if (isInserting) {
      context.missing(_kindMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  DecisionRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return DecisionRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}id'],
      )!,
      kind: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}kind'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
    );
  }

  @override
  $DecisionTableTable createAlias(String alias) {
    return $DecisionTableTable(attachedDatabase, alias);
  }
}

class DecisionRow extends DataClass implements Insertable<DecisionRow> {
  /// Row ID.
  final int id;

  /// `link`, `split` or `room`.
  final String kind;

  /// The decision's JSON.
  final String json;
  const DecisionRow({required this.id, required this.kind, required this.json});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<int>(id);
    map['kind'] = Variable<String>(kind);
    map['json'] = Variable<String>(json);
    return map;
  }

  DecisionTableCompanion toCompanion(bool nullToAbsent) {
    return DecisionTableCompanion(
      id: Value(id),
      kind: Value(kind),
      json: Value(json),
    );
  }

  factory DecisionRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return DecisionRow(
      id: serializer.fromJson<int>(json['id']),
      kind: serializer.fromJson<String>(json['kind']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<int>(id),
      'kind': serializer.toJson<String>(kind),
      'json': serializer.toJson<String>(json),
    };
  }

  DecisionRow copyWith({int? id, String? kind, String? json}) => DecisionRow(
    id: id ?? this.id,
    kind: kind ?? this.kind,
    json: json ?? this.json,
  );
  DecisionRow copyWithCompanion(DecisionTableCompanion data) {
    return DecisionRow(
      id: data.id.present ? data.id.value : this.id,
      kind: data.kind.present ? data.kind.value : this.kind,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('DecisionRow(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, kind, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is DecisionRow &&
          other.id == this.id &&
          other.kind == this.kind &&
          other.json == this.json);
}

class DecisionTableCompanion extends UpdateCompanion<DecisionRow> {
  final Value<int> id;
  final Value<String> kind;
  final Value<String> json;
  const DecisionTableCompanion({
    this.id = const Value.absent(),
    this.kind = const Value.absent(),
    this.json = const Value.absent(),
  });
  DecisionTableCompanion.insert({
    this.id = const Value.absent(),
    required String kind,
    required String json,
  }) : kind = Value(kind),
       json = Value(json);
  static Insertable<DecisionRow> custom({
    Expression<int>? id,
    Expression<String>? kind,
    Expression<String>? json,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (kind != null) 'kind': kind,
      if (json != null) 'json': json,
    });
  }

  DecisionTableCompanion copyWith({
    Value<int>? id,
    Value<String>? kind,
    Value<String>? json,
  }) {
    return DecisionTableCompanion(
      id: id ?? this.id,
      kind: kind ?? this.kind,
      json: json ?? this.json,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<int>(id.value);
    }
    if (kind.present) {
      map['kind'] = Variable<String>(kind.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('DecisionTableCompanion(')
          ..write('id: $id, ')
          ..write('kind: $kind, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }
}

class $IncidentTableTable extends IncidentTable
    with TableInfo<$IncidentTableTable, IncidentRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $IncidentTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _stateMeta = const VerificationMeta('state');
  @override
  late final GeneratedColumn<String> state = GeneratedColumn<String>(
    'state',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _openedAtMeta = const VerificationMeta(
    'openedAt',
  );
  @override
  late final GeneratedColumn<int> openedAt = GeneratedColumn<int>(
    'opened_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _closedAtMeta = const VerificationMeta(
    'closedAt',
  );
  @override
  late final GeneratedColumn<int> closedAt = GeneratedColumn<int>(
    'closed_at',
    aliasedName,
    true,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, state, openedAt, closedAt, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'incidents';
  @override
  VerificationContext validateIntegrity(
    Insertable<IncidentRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('state')) {
      context.handle(
        _stateMeta,
        state.isAcceptableOrUnknown(data['state']!, _stateMeta),
      );
    } else if (isInserting) {
      context.missing(_stateMeta);
    }
    if (data.containsKey('opened_at')) {
      context.handle(
        _openedAtMeta,
        openedAt.isAcceptableOrUnknown(data['opened_at']!, _openedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_openedAtMeta);
    }
    if (data.containsKey('closed_at')) {
      context.handle(
        _closedAtMeta,
        closedAt.isAcceptableOrUnknown(data['closed_at']!, _closedAtMeta),
      );
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  IncidentRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return IncidentRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      state: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}state'],
      )!,
      openedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}opened_at'],
      )!,
      closedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}closed_at'],
      ),
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
    );
  }

  @override
  $IncidentTableTable createAlias(String alias) {
    return $IncidentTableTable(attachedDatabase, alias);
  }
}

class IncidentRow extends DataClass implements Insertable<IncidentRow> {
  /// `Incident.id`.
  final String id;

  /// `IncidentState.name`.
  final String state;

  /// `Incident.openedAt`.
  final int openedAt;

  /// `Incident.closedAt`.
  final int? closedAt;

  /// `Incident.toJson()`.
  final String json;
  const IncidentRow({
    required this.id,
    required this.state,
    required this.openedAt,
    this.closedAt,
    required this.json,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['state'] = Variable<String>(state);
    map['opened_at'] = Variable<int>(openedAt);
    if (!nullToAbsent || closedAt != null) {
      map['closed_at'] = Variable<int>(closedAt);
    }
    map['json'] = Variable<String>(json);
    return map;
  }

  IncidentTableCompanion toCompanion(bool nullToAbsent) {
    return IncidentTableCompanion(
      id: Value(id),
      state: Value(state),
      openedAt: Value(openedAt),
      closedAt: closedAt == null && nullToAbsent
          ? const Value.absent()
          : Value(closedAt),
      json: Value(json),
    );
  }

  factory IncidentRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return IncidentRow(
      id: serializer.fromJson<String>(json['id']),
      state: serializer.fromJson<String>(json['state']),
      openedAt: serializer.fromJson<int>(json['openedAt']),
      closedAt: serializer.fromJson<int?>(json['closedAt']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'state': serializer.toJson<String>(state),
      'openedAt': serializer.toJson<int>(openedAt),
      'closedAt': serializer.toJson<int?>(closedAt),
      'json': serializer.toJson<String>(json),
    };
  }

  IncidentRow copyWith({
    String? id,
    String? state,
    int? openedAt,
    Value<int?> closedAt = const Value.absent(),
    String? json,
  }) => IncidentRow(
    id: id ?? this.id,
    state: state ?? this.state,
    openedAt: openedAt ?? this.openedAt,
    closedAt: closedAt.present ? closedAt.value : this.closedAt,
    json: json ?? this.json,
  );
  IncidentRow copyWithCompanion(IncidentTableCompanion data) {
    return IncidentRow(
      id: data.id.present ? data.id.value : this.id,
      state: data.state.present ? data.state.value : this.state,
      openedAt: data.openedAt.present ? data.openedAt.value : this.openedAt,
      closedAt: data.closedAt.present ? data.closedAt.value : this.closedAt,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('IncidentRow(')
          ..write('id: $id, ')
          ..write('state: $state, ')
          ..write('openedAt: $openedAt, ')
          ..write('closedAt: $closedAt, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, state, openedAt, closedAt, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is IncidentRow &&
          other.id == this.id &&
          other.state == this.state &&
          other.openedAt == this.openedAt &&
          other.closedAt == this.closedAt &&
          other.json == this.json);
}

class IncidentTableCompanion extends UpdateCompanion<IncidentRow> {
  final Value<String> id;
  final Value<String> state;
  final Value<int> openedAt;
  final Value<int?> closedAt;
  final Value<String> json;
  final Value<int> rowid;
  const IncidentTableCompanion({
    this.id = const Value.absent(),
    this.state = const Value.absent(),
    this.openedAt = const Value.absent(),
    this.closedAt = const Value.absent(),
    this.json = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  IncidentTableCompanion.insert({
    required String id,
    required String state,
    required int openedAt,
    this.closedAt = const Value.absent(),
    required String json,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       state = Value(state),
       openedAt = Value(openedAt),
       json = Value(json);
  static Insertable<IncidentRow> custom({
    Expression<String>? id,
    Expression<String>? state,
    Expression<int>? openedAt,
    Expression<int>? closedAt,
    Expression<String>? json,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (state != null) 'state': state,
      if (openedAt != null) 'opened_at': openedAt,
      if (closedAt != null) 'closed_at': closedAt,
      if (json != null) 'json': json,
      if (rowid != null) 'rowid': rowid,
    });
  }

  IncidentTableCompanion copyWith({
    Value<String>? id,
    Value<String>? state,
    Value<int>? openedAt,
    Value<int?>? closedAt,
    Value<String>? json,
    Value<int>? rowid,
  }) {
    return IncidentTableCompanion(
      id: id ?? this.id,
      state: state ?? this.state,
      openedAt: openedAt ?? this.openedAt,
      closedAt: closedAt ?? this.closedAt,
      json: json ?? this.json,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (state.present) {
      map['state'] = Variable<String>(state.value);
    }
    if (openedAt.present) {
      map['opened_at'] = Variable<int>(openedAt.value);
    }
    if (closedAt.present) {
      map['closed_at'] = Variable<int>(closedAt.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('IncidentTableCompanion(')
          ..write('id: $id, ')
          ..write('state: $state, ')
          ..write('openedAt: $openedAt, ')
          ..write('closedAt: $closedAt, ')
          ..write('json: $json, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $PlanTableTable extends PlanTable
    with TableInfo<$PlanTableTable, PlanRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PlanTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _incidentIdMeta = const VerificationMeta(
    'incidentId',
  );
  @override
  late final GeneratedColumn<String> incidentId = GeneratedColumn<String>(
    'incident_id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _previousJsonMeta = const VerificationMeta(
    'previousJson',
  );
  @override
  late final GeneratedColumn<String> previousJson = GeneratedColumn<String>(
    'previous_json',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _updatedAtMeta = const VerificationMeta(
    'updatedAt',
  );
  @override
  late final GeneratedColumn<int> updatedAt = GeneratedColumn<int>(
    'updated_at',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [
    incidentId,
    json,
    previousJson,
    updatedAt,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'incident_plans';
  @override
  VerificationContext validateIntegrity(
    Insertable<PlanRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('incident_id')) {
      context.handle(
        _incidentIdMeta,
        incidentId.isAcceptableOrUnknown(data['incident_id']!, _incidentIdMeta),
      );
    } else if (isInserting) {
      context.missing(_incidentIdMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    if (data.containsKey('previous_json')) {
      context.handle(
        _previousJsonMeta,
        previousJson.isAcceptableOrUnknown(
          data['previous_json']!,
          _previousJsonMeta,
        ),
      );
    }
    if (data.containsKey('updated_at')) {
      context.handle(
        _updatedAtMeta,
        updatedAt.isAcceptableOrUnknown(data['updated_at']!, _updatedAtMeta),
      );
    } else if (isInserting) {
      context.missing(_updatedAtMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {incidentId};
  @override
  PlanRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PlanRow(
      incidentId: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}incident_id'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
      previousJson: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}previous_json'],
      ),
      updatedAt: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}updated_at'],
      )!,
    );
  }

  @override
  $PlanTableTable createAlias(String alias) {
    return $PlanTableTable(attachedDatabase, alias);
  }
}

class PlanRow extends DataClass implements Insertable<PlanRow> {
  /// The incident.
  final String incidentId;

  /// The current `Plan.toJson()`.
  final String json;

  /// The previous plan, if any.
  final String? previousJson;

  /// When the current plan was saved.
  final int updatedAt;
  const PlanRow({
    required this.incidentId,
    required this.json,
    this.previousJson,
    required this.updatedAt,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['incident_id'] = Variable<String>(incidentId);
    map['json'] = Variable<String>(json);
    if (!nullToAbsent || previousJson != null) {
      map['previous_json'] = Variable<String>(previousJson);
    }
    map['updated_at'] = Variable<int>(updatedAt);
    return map;
  }

  PlanTableCompanion toCompanion(bool nullToAbsent) {
    return PlanTableCompanion(
      incidentId: Value(incidentId),
      json: Value(json),
      previousJson: previousJson == null && nullToAbsent
          ? const Value.absent()
          : Value(previousJson),
      updatedAt: Value(updatedAt),
    );
  }

  factory PlanRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PlanRow(
      incidentId: serializer.fromJson<String>(json['incidentId']),
      json: serializer.fromJson<String>(json['json']),
      previousJson: serializer.fromJson<String?>(json['previousJson']),
      updatedAt: serializer.fromJson<int>(json['updatedAt']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'incidentId': serializer.toJson<String>(incidentId),
      'json': serializer.toJson<String>(json),
      'previousJson': serializer.toJson<String?>(previousJson),
      'updatedAt': serializer.toJson<int>(updatedAt),
    };
  }

  PlanRow copyWith({
    String? incidentId,
    String? json,
    Value<String?> previousJson = const Value.absent(),
    int? updatedAt,
  }) => PlanRow(
    incidentId: incidentId ?? this.incidentId,
    json: json ?? this.json,
    previousJson: previousJson.present ? previousJson.value : this.previousJson,
    updatedAt: updatedAt ?? this.updatedAt,
  );
  PlanRow copyWithCompanion(PlanTableCompanion data) {
    return PlanRow(
      incidentId: data.incidentId.present
          ? data.incidentId.value
          : this.incidentId,
      json: data.json.present ? data.json.value : this.json,
      previousJson: data.previousJson.present
          ? data.previousJson.value
          : this.previousJson,
      updatedAt: data.updatedAt.present ? data.updatedAt.value : this.updatedAt,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PlanRow(')
          ..write('incidentId: $incidentId, ')
          ..write('json: $json, ')
          ..write('previousJson: $previousJson, ')
          ..write('updatedAt: $updatedAt')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(incidentId, json, previousJson, updatedAt);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PlanRow &&
          other.incidentId == this.incidentId &&
          other.json == this.json &&
          other.previousJson == this.previousJson &&
          other.updatedAt == this.updatedAt);
}

class PlanTableCompanion extends UpdateCompanion<PlanRow> {
  final Value<String> incidentId;
  final Value<String> json;
  final Value<String?> previousJson;
  final Value<int> updatedAt;
  final Value<int> rowid;
  const PlanTableCompanion({
    this.incidentId = const Value.absent(),
    this.json = const Value.absent(),
    this.previousJson = const Value.absent(),
    this.updatedAt = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  PlanTableCompanion.insert({
    required String incidentId,
    required String json,
    this.previousJson = const Value.absent(),
    required int updatedAt,
    this.rowid = const Value.absent(),
  }) : incidentId = Value(incidentId),
       json = Value(json),
       updatedAt = Value(updatedAt);
  static Insertable<PlanRow> custom({
    Expression<String>? incidentId,
    Expression<String>? json,
    Expression<String>? previousJson,
    Expression<int>? updatedAt,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (incidentId != null) 'incident_id': incidentId,
      if (json != null) 'json': json,
      if (previousJson != null) 'previous_json': previousJson,
      if (updatedAt != null) 'updated_at': updatedAt,
      if (rowid != null) 'rowid': rowid,
    });
  }

  PlanTableCompanion copyWith({
    Value<String>? incidentId,
    Value<String>? json,
    Value<String?>? previousJson,
    Value<int>? updatedAt,
    Value<int>? rowid,
  }) {
    return PlanTableCompanion(
      incidentId: incidentId ?? this.incidentId,
      json: json ?? this.json,
      previousJson: previousJson ?? this.previousJson,
      updatedAt: updatedAt ?? this.updatedAt,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (incidentId.present) {
      map['incident_id'] = Variable<String>(incidentId.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (previousJson.present) {
      map['previous_json'] = Variable<String>(previousJson.value);
    }
    if (updatedAt.present) {
      map['updated_at'] = Variable<int>(updatedAt.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PlanTableCompanion(')
          ..write('incidentId: $incidentId, ')
          ..write('json: $json, ')
          ..write('previousJson: $previousJson, ')
          ..write('updatedAt: $updatedAt, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $TemplateTableTable extends TemplateTable
    with TableInfo<$TemplateTableTable, TemplateRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $TemplateTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _idMeta = const VerificationMeta('id');
  @override
  late final GeneratedColumn<String> id = GeneratedColumn<String>(
    'id',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _positionMeta = const VerificationMeta(
    'position',
  );
  @override
  late final GeneratedColumn<int> position = GeneratedColumn<int>(
    'position',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _jsonMeta = const VerificationMeta('json');
  @override
  late final GeneratedColumn<String> json = GeneratedColumn<String>(
    'json',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [id, position, json];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'message_templates';
  @override
  VerificationContext validateIntegrity(
    Insertable<TemplateRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('id')) {
      context.handle(_idMeta, id.isAcceptableOrUnknown(data['id']!, _idMeta));
    } else if (isInserting) {
      context.missing(_idMeta);
    }
    if (data.containsKey('position')) {
      context.handle(
        _positionMeta,
        position.isAcceptableOrUnknown(data['position']!, _positionMeta),
      );
    } else if (isInserting) {
      context.missing(_positionMeta);
    }
    if (data.containsKey('json')) {
      context.handle(
        _jsonMeta,
        json.isAcceptableOrUnknown(data['json']!, _jsonMeta),
      );
    } else if (isInserting) {
      context.missing(_jsonMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {id};
  @override
  TemplateRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return TemplateRow(
      id: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}id'],
      )!,
      position: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}position'],
      )!,
      json: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}json'],
      )!,
    );
  }

  @override
  $TemplateTableTable createAlias(String alias) {
    return $TemplateTableTable(attachedDatabase, alias);
  }
}

class TemplateRow extends DataClass implements Insertable<TemplateRow> {
  /// `MessageTemplate.id`.
  final String id;

  /// Display order.
  final int position;

  /// `MessageTemplate.toJson()`.
  final String json;
  const TemplateRow({
    required this.id,
    required this.position,
    required this.json,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['id'] = Variable<String>(id);
    map['position'] = Variable<int>(position);
    map['json'] = Variable<String>(json);
    return map;
  }

  TemplateTableCompanion toCompanion(bool nullToAbsent) {
    return TemplateTableCompanion(
      id: Value(id),
      position: Value(position),
      json: Value(json),
    );
  }

  factory TemplateRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return TemplateRow(
      id: serializer.fromJson<String>(json['id']),
      position: serializer.fromJson<int>(json['position']),
      json: serializer.fromJson<String>(json['json']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'id': serializer.toJson<String>(id),
      'position': serializer.toJson<int>(position),
      'json': serializer.toJson<String>(json),
    };
  }

  TemplateRow copyWith({String? id, int? position, String? json}) =>
      TemplateRow(
        id: id ?? this.id,
        position: position ?? this.position,
        json: json ?? this.json,
      );
  TemplateRow copyWithCompanion(TemplateTableCompanion data) {
    return TemplateRow(
      id: data.id.present ? data.id.value : this.id,
      position: data.position.present ? data.position.value : this.position,
      json: data.json.present ? data.json.value : this.json,
    );
  }

  @override
  String toString() {
    return (StringBuffer('TemplateRow(')
          ..write('id: $id, ')
          ..write('position: $position, ')
          ..write('json: $json')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(id, position, json);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is TemplateRow &&
          other.id == this.id &&
          other.position == this.position &&
          other.json == this.json);
}

class TemplateTableCompanion extends UpdateCompanion<TemplateRow> {
  final Value<String> id;
  final Value<int> position;
  final Value<String> json;
  final Value<int> rowid;
  const TemplateTableCompanion({
    this.id = const Value.absent(),
    this.position = const Value.absent(),
    this.json = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  TemplateTableCompanion.insert({
    required String id,
    required int position,
    required String json,
    this.rowid = const Value.absent(),
  }) : id = Value(id),
       position = Value(position),
       json = Value(json);
  static Insertable<TemplateRow> custom({
    Expression<String>? id,
    Expression<int>? position,
    Expression<String>? json,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (id != null) 'id': id,
      if (position != null) 'position': position,
      if (json != null) 'json': json,
      if (rowid != null) 'rowid': rowid,
    });
  }

  TemplateTableCompanion copyWith({
    Value<String>? id,
    Value<int>? position,
    Value<String>? json,
    Value<int>? rowid,
  }) {
    return TemplateTableCompanion(
      id: id ?? this.id,
      position: position ?? this.position,
      json: json ?? this.json,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (id.present) {
      map['id'] = Variable<String>(id.value);
    }
    if (position.present) {
      map['position'] = Variable<int>(position.value);
    }
    if (json.present) {
      map['json'] = Variable<String>(json.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('TemplateTableCompanion(')
          ..write('id: $id, ')
          ..write('position: $position, ')
          ..write('json: $json, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

class $MetaTableTable extends MetaTable
    with TableInfo<$MetaTableTable, MetaRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $MetaTableTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _keyMeta = const VerificationMeta('key');
  @override
  late final GeneratedColumn<String> key = GeneratedColumn<String>(
    'key',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  static const VerificationMeta _valueMeta = const VerificationMeta('value');
  @override
  late final GeneratedColumn<String> value = GeneratedColumn<String>(
    'value',
    aliasedName,
    false,
    type: DriftSqlType.string,
    requiredDuringInsert: true,
  );
  @override
  List<GeneratedColumn> get $columns => [key, value];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'meta';
  @override
  VerificationContext validateIntegrity(
    Insertable<MetaRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('key')) {
      context.handle(
        _keyMeta,
        key.isAcceptableOrUnknown(data['key']!, _keyMeta),
      );
    } else if (isInserting) {
      context.missing(_keyMeta);
    }
    if (data.containsKey('value')) {
      context.handle(
        _valueMeta,
        value.isAcceptableOrUnknown(data['value']!, _valueMeta),
      );
    } else if (isInserting) {
      context.missing(_valueMeta);
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {key};
  @override
  MetaRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return MetaRow(
      key: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}key'],
      )!,
      value: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}value'],
      )!,
    );
  }

  @override
  $MetaTableTable createAlias(String alias) {
    return $MetaTableTable(attachedDatabase, alias);
  }
}

class MetaRow extends DataClass implements Insertable<MetaRow> {
  /// The key.
  final String key;

  /// The value.
  final String value;
  const MetaRow({required this.key, required this.value});
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['key'] = Variable<String>(key);
    map['value'] = Variable<String>(value);
    return map;
  }

  MetaTableCompanion toCompanion(bool nullToAbsent) {
    return MetaTableCompanion(key: Value(key), value: Value(value));
  }

  factory MetaRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return MetaRow(
      key: serializer.fromJson<String>(json['key']),
      value: serializer.fromJson<String>(json['value']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'key': serializer.toJson<String>(key),
      'value': serializer.toJson<String>(value),
    };
  }

  MetaRow copyWith({String? key, String? value}) =>
      MetaRow(key: key ?? this.key, value: value ?? this.value);
  MetaRow copyWithCompanion(MetaTableCompanion data) {
    return MetaRow(
      key: data.key.present ? data.key.value : this.key,
      value: data.value.present ? data.value.value : this.value,
    );
  }

  @override
  String toString() {
    return (StringBuffer('MetaRow(')
          ..write('key: $key, ')
          ..write('value: $value')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(key, value);
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is MetaRow && other.key == this.key && other.value == this.value);
}

class MetaTableCompanion extends UpdateCompanion<MetaRow> {
  final Value<String> key;
  final Value<String> value;
  final Value<int> rowid;
  const MetaTableCompanion({
    this.key = const Value.absent(),
    this.value = const Value.absent(),
    this.rowid = const Value.absent(),
  });
  MetaTableCompanion.insert({
    required String key,
    required String value,
    this.rowid = const Value.absent(),
  }) : key = Value(key),
       value = Value(value);
  static Insertable<MetaRow> custom({
    Expression<String>? key,
    Expression<String>? value,
    Expression<int>? rowid,
  }) {
    return RawValuesInsertable({
      if (key != null) 'key': key,
      if (value != null) 'value': value,
      if (rowid != null) 'rowid': rowid,
    });
  }

  MetaTableCompanion copyWith({
    Value<String>? key,
    Value<String>? value,
    Value<int>? rowid,
  }) {
    return MetaTableCompanion(
      key: key ?? this.key,
      value: value ?? this.value,
      rowid: rowid ?? this.rowid,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (key.present) {
      map['key'] = Variable<String>(key.value);
    }
    if (value.present) {
      map['value'] = Variable<String>(value.value);
    }
    if (rowid.present) {
      map['rowid'] = Variable<int>(rowid.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('MetaTableCompanion(')
          ..write('key: $key, ')
          ..write('value: $value, ')
          ..write('rowid: $rowid')
          ..write(')'))
        .toString();
  }
}

abstract class _$AppDatabase extends GeneratedDatabase {
  _$AppDatabase(QueryExecutor e) : super(e);
  $AppDatabaseManager get managers => $AppDatabaseManager(this);
  late final $ConfigTableTable configTable = $ConfigTableTable(this);
  late final $DeviceTableTable deviceTable = $DeviceTableTable(this);
  late final $ObservationTableTable observationTable = $ObservationTableTable(
    this,
  );
  late final $StatusTableTable statusTable = $StatusTableTable(this);
  late final $HealthTableTable healthTable = $HealthTableTable(this);
  late final $BaselineTableTable baselineTable = $BaselineTableTable(this);
  late final $ScheduleTableTable scheduleTable = $ScheduleTableTable(this);
  late final $DecisionTableTable decisionTable = $DecisionTableTable(this);
  late final $IncidentTableTable incidentTable = $IncidentTableTable(this);
  late final $PlanTableTable planTable = $PlanTableTable(this);
  late final $TemplateTableTable templateTable = $TemplateTableTable(this);
  late final $MetaTableTable metaTable = $MetaTableTable(this);
  late final Index observationsObservedAt = Index(
    'observations_observed_at',
    'CREATE INDEX observations_observed_at ON observations (observed_at)',
  );
  late final Index scheduleEntriesDay = Index(
    'schedule_entries_day',
    'CREATE INDEX schedule_entries_day ON schedule_entries (day)',
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [
    configTable,
    deviceTable,
    observationTable,
    statusTable,
    healthTable,
    baselineTable,
    scheduleTable,
    decisionTable,
    incidentTable,
    planTable,
    templateTable,
    metaTable,
    observationsObservedAt,
    scheduleEntriesDay,
  ];
}

typedef $$ConfigTableTableCreateCompanionBuilder =
    ConfigTableCompanion Function({
      Value<int> id,
      required int schemaVersion,
      required String json,
      required int updatedAt,
    });
typedef $$ConfigTableTableUpdateCompanionBuilder =
    ConfigTableCompanion Function({
      Value<int> id,
      Value<int> schemaVersion,
      Value<String> json,
      Value<int> updatedAt,
    });

class $$ConfigTableTableFilterComposer
    extends Composer<_$AppDatabase, $ConfigTableTable> {
  $$ConfigTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get schemaVersion => $composableBuilder(
    column: $table.schemaVersion,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ConfigTableTableOrderingComposer
    extends Composer<_$AppDatabase, $ConfigTableTable> {
  $$ConfigTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get schemaVersion => $composableBuilder(
    column: $table.schemaVersion,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ConfigTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $ConfigTableTable> {
  $$ConfigTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get schemaVersion => $composableBuilder(
    column: $table.schemaVersion,
    builder: (column) => column,
  );

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$ConfigTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ConfigTableTable,
          ConfigRow,
          $$ConfigTableTableFilterComposer,
          $$ConfigTableTableOrderingComposer,
          $$ConfigTableTableAnnotationComposer,
          $$ConfigTableTableCreateCompanionBuilder,
          $$ConfigTableTableUpdateCompanionBuilder,
          (
            ConfigRow,
            BaseReferences<_$AppDatabase, $ConfigTableTable, ConfigRow>,
          ),
          ConfigRow,
          PrefetchHooks Function()
        > {
  $$ConfigTableTableTableManager(_$AppDatabase db, $ConfigTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ConfigTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ConfigTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ConfigTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<int> schemaVersion = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
              }) => ConfigTableCompanion(
                id: id,
                schemaVersion: schemaVersion,
                json: json,
                updatedAt: updatedAt,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required int schemaVersion,
                required String json,
                required int updatedAt,
              }) => ConfigTableCompanion.insert(
                id: id,
                schemaVersion: schemaVersion,
                json: json,
                updatedAt: updatedAt,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ConfigTableTable, ConfigRow>(table),
                  BaseReferences<_$AppDatabase, $ConfigTableTable, ConfigRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ConfigTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ConfigTableTable,
      ConfigRow,
      $$ConfigTableTableFilterComposer,
      $$ConfigTableTableOrderingComposer,
      $$ConfigTableTableAnnotationComposer,
      $$ConfigTableTableCreateCompanionBuilder,
      $$ConfigTableTableUpdateCompanionBuilder,
      (ConfigRow, BaseReferences<_$AppDatabase, $ConfigTableTable, ConfigRow>),
      ConfigRow,
      PrefetchHooks Function()
    >;
typedef $$DeviceTableTableCreateCompanionBuilder =
    DeviceTableCompanion Function({
      required String id,
      required String json,
      required int updatedAt,
      Value<int> rowid,
    });
typedef $$DeviceTableTableUpdateCompanionBuilder =
    DeviceTableCompanion Function({
      Value<String> id,
      Value<String> json,
      Value<int> updatedAt,
      Value<int> rowid,
    });

class $$DeviceTableTableFilterComposer
    extends Composer<_$AppDatabase, $DeviceTableTable> {
  $$DeviceTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DeviceTableTableOrderingComposer
    extends Composer<_$AppDatabase, $DeviceTableTable> {
  $$DeviceTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DeviceTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $DeviceTableTable> {
  $$DeviceTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$DeviceTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $DeviceTableTable,
          DeviceRow,
          $$DeviceTableTableFilterComposer,
          $$DeviceTableTableOrderingComposer,
          $$DeviceTableTableAnnotationComposer,
          $$DeviceTableTableCreateCompanionBuilder,
          $$DeviceTableTableUpdateCompanionBuilder,
          (
            DeviceRow,
            BaseReferences<_$AppDatabase, $DeviceTableTable, DeviceRow>,
          ),
          DeviceRow,
          PrefetchHooks Function()
        > {
  $$DeviceTableTableTableManager(_$AppDatabase db, $DeviceTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DeviceTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DeviceTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DeviceTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => DeviceTableCompanion(
                id: id,
                json: json,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String json,
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => DeviceTableCompanion.insert(
                id: id,
                json: json,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DeviceTableTable, DeviceRow>(table),
                  BaseReferences<_$AppDatabase, $DeviceTableTable, DeviceRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DeviceTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $DeviceTableTable,
      DeviceRow,
      $$DeviceTableTableFilterComposer,
      $$DeviceTableTableOrderingComposer,
      $$DeviceTableTableAnnotationComposer,
      $$DeviceTableTableCreateCompanionBuilder,
      $$DeviceTableTableUpdateCompanionBuilder,
      (DeviceRow, BaseReferences<_$AppDatabase, $DeviceTableTable, DeviceRow>),
      DeviceRow,
      PrefetchHooks Function()
    >;
typedef $$ObservationTableTableCreateCompanionBuilder =
    ObservationTableCompanion Function({
      required String identityKey,
      required String sourceId,
      required int observedAt,
      required String json,
      Value<int> rowid,
    });
typedef $$ObservationTableTableUpdateCompanionBuilder =
    ObservationTableCompanion Function({
      Value<String> identityKey,
      Value<String> sourceId,
      Value<int> observedAt,
      Value<String> json,
      Value<int> rowid,
    });

class $$ObservationTableTableFilterComposer
    extends Composer<_$AppDatabase, $ObservationTableTable> {
  $$ObservationTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get identityKey => $composableBuilder(
    column: $table.identityKey,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get observedAt => $composableBuilder(
    column: $table.observedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ObservationTableTableOrderingComposer
    extends Composer<_$AppDatabase, $ObservationTableTable> {
  $$ObservationTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get identityKey => $composableBuilder(
    column: $table.identityKey,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get observedAt => $composableBuilder(
    column: $table.observedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ObservationTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $ObservationTableTable> {
  $$ObservationTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get identityKey => $composableBuilder(
    column: $table.identityKey,
    builder: (column) => column,
  );

  GeneratedColumn<String> get sourceId =>
      $composableBuilder(column: $table.sourceId, builder: (column) => column);

  GeneratedColumn<int> get observedAt => $composableBuilder(
    column: $table.observedAt,
    builder: (column) => column,
  );

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$ObservationTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ObservationTableTable,
          ObservationRow,
          $$ObservationTableTableFilterComposer,
          $$ObservationTableTableOrderingComposer,
          $$ObservationTableTableAnnotationComposer,
          $$ObservationTableTableCreateCompanionBuilder,
          $$ObservationTableTableUpdateCompanionBuilder,
          (
            ObservationRow,
            BaseReferences<
              _$AppDatabase,
              $ObservationTableTable,
              ObservationRow
            >,
          ),
          ObservationRow,
          PrefetchHooks Function()
        > {
  $$ObservationTableTableTableManager(
    _$AppDatabase db,
    $ObservationTableTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ObservationTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ObservationTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ObservationTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> identityKey = const Value.absent(),
                Value<String> sourceId = const Value.absent(),
                Value<int> observedAt = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => ObservationTableCompanion(
                identityKey: identityKey,
                sourceId: sourceId,
                observedAt: observedAt,
                json: json,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String identityKey,
                required String sourceId,
                required int observedAt,
                required String json,
                Value<int> rowid = const Value.absent(),
              }) => ObservationTableCompanion.insert(
                identityKey: identityKey,
                sourceId: sourceId,
                observedAt: observedAt,
                json: json,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ObservationTableTable, ObservationRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $ObservationTableTable,
                    ObservationRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ObservationTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ObservationTableTable,
      ObservationRow,
      $$ObservationTableTableFilterComposer,
      $$ObservationTableTableOrderingComposer,
      $$ObservationTableTableAnnotationComposer,
      $$ObservationTableTableCreateCompanionBuilder,
      $$ObservationTableTableUpdateCompanionBuilder,
      (
        ObservationRow,
        BaseReferences<_$AppDatabase, $ObservationTableTable, ObservationRow>,
      ),
      ObservationRow,
      PrefetchHooks Function()
    >;
typedef $$StatusTableTableCreateCompanionBuilder =
    StatusTableCompanion Function({
      required String deviceId,
      required String state,
      required String json,
      Value<int> rowid,
    });
typedef $$StatusTableTableUpdateCompanionBuilder =
    StatusTableCompanion Function({
      Value<String> deviceId,
      Value<String> state,
      Value<String> json,
      Value<int> rowid,
    });

class $$StatusTableTableFilterComposer
    extends Composer<_$AppDatabase, $StatusTableTable> {
  $$StatusTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );
}

class $$StatusTableTableOrderingComposer
    extends Composer<_$AppDatabase, $StatusTableTable> {
  $$StatusTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get deviceId => $composableBuilder(
    column: $table.deviceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$StatusTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $StatusTableTable> {
  $$StatusTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get deviceId =>
      $composableBuilder(column: $table.deviceId, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$StatusTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $StatusTableTable,
          StatusRow,
          $$StatusTableTableFilterComposer,
          $$StatusTableTableOrderingComposer,
          $$StatusTableTableAnnotationComposer,
          $$StatusTableTableCreateCompanionBuilder,
          $$StatusTableTableUpdateCompanionBuilder,
          (
            StatusRow,
            BaseReferences<_$AppDatabase, $StatusTableTable, StatusRow>,
          ),
          StatusRow,
          PrefetchHooks Function()
        > {
  $$StatusTableTableTableManager(_$AppDatabase db, $StatusTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$StatusTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$StatusTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$StatusTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> deviceId = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => StatusTableCompanion(
                deviceId: deviceId,
                state: state,
                json: json,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String deviceId,
                required String state,
                required String json,
                Value<int> rowid = const Value.absent(),
              }) => StatusTableCompanion.insert(
                deviceId: deviceId,
                state: state,
                json: json,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$StatusTableTable, StatusRow>(table),
                  BaseReferences<_$AppDatabase, $StatusTableTable, StatusRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$StatusTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $StatusTableTable,
      StatusRow,
      $$StatusTableTableFilterComposer,
      $$StatusTableTableOrderingComposer,
      $$StatusTableTableAnnotationComposer,
      $$StatusTableTableCreateCompanionBuilder,
      $$StatusTableTableUpdateCompanionBuilder,
      (StatusRow, BaseReferences<_$AppDatabase, $StatusTableTable, StatusRow>),
      StatusRow,
      PrefetchHooks Function()
    >;
typedef $$HealthTableTableCreateCompanionBuilder =
    HealthTableCompanion Function({
      required String sourceId,
      required String json,
      Value<int> rowid,
    });
typedef $$HealthTableTableUpdateCompanionBuilder =
    HealthTableCompanion Function({
      Value<String> sourceId,
      Value<String> json,
      Value<int> rowid,
    });

class $$HealthTableTableFilterComposer
    extends Composer<_$AppDatabase, $HealthTableTable> {
  $$HealthTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );
}

class $$HealthTableTableOrderingComposer
    extends Composer<_$AppDatabase, $HealthTableTable> {
  $$HealthTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$HealthTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $HealthTableTable> {
  $$HealthTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get sourceId =>
      $composableBuilder(column: $table.sourceId, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$HealthTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $HealthTableTable,
          HealthRow,
          $$HealthTableTableFilterComposer,
          $$HealthTableTableOrderingComposer,
          $$HealthTableTableAnnotationComposer,
          $$HealthTableTableCreateCompanionBuilder,
          $$HealthTableTableUpdateCompanionBuilder,
          (
            HealthRow,
            BaseReferences<_$AppDatabase, $HealthTableTable, HealthRow>,
          ),
          HealthRow,
          PrefetchHooks Function()
        > {
  $$HealthTableTableTableManager(_$AppDatabase db, $HealthTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$HealthTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$HealthTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$HealthTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> sourceId = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => HealthTableCompanion(
                sourceId: sourceId,
                json: json,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String sourceId,
                required String json,
                Value<int> rowid = const Value.absent(),
              }) => HealthTableCompanion.insert(
                sourceId: sourceId,
                json: json,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$HealthTableTable, HealthRow>(table),
                  BaseReferences<_$AppDatabase, $HealthTableTable, HealthRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$HealthTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $HealthTableTable,
      HealthRow,
      $$HealthTableTableFilterComposer,
      $$HealthTableTableOrderingComposer,
      $$HealthTableTableAnnotationComposer,
      $$HealthTableTableCreateCompanionBuilder,
      $$HealthTableTableUpdateCompanionBuilder,
      (HealthRow, BaseReferences<_$AppDatabase, $HealthTableTable, HealthRow>),
      HealthRow,
      PrefetchHooks Function()
    >;
typedef $$BaselineTableTableCreateCompanionBuilder =
    BaselineTableCompanion Function({
      required String baselineId,
      required int version,
      required int createdAt,
      required String json,
      Value<int> rowid,
    });
typedef $$BaselineTableTableUpdateCompanionBuilder =
    BaselineTableCompanion Function({
      Value<String> baselineId,
      Value<int> version,
      Value<int> createdAt,
      Value<String> json,
      Value<int> rowid,
    });

class $$BaselineTableTableFilterComposer
    extends Composer<_$AppDatabase, $BaselineTableTable> {
  $$BaselineTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get baselineId => $composableBuilder(
    column: $table.baselineId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );
}

class $$BaselineTableTableOrderingComposer
    extends Composer<_$AppDatabase, $BaselineTableTable> {
  $$BaselineTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get baselineId => $composableBuilder(
    column: $table.baselineId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get version => $composableBuilder(
    column: $table.version,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get createdAt => $composableBuilder(
    column: $table.createdAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$BaselineTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $BaselineTableTable> {
  $$BaselineTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get baselineId => $composableBuilder(
    column: $table.baselineId,
    builder: (column) => column,
  );

  GeneratedColumn<int> get version =>
      $composableBuilder(column: $table.version, builder: (column) => column);

  GeneratedColumn<int> get createdAt =>
      $composableBuilder(column: $table.createdAt, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$BaselineTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $BaselineTableTable,
          BaselineRow,
          $$BaselineTableTableFilterComposer,
          $$BaselineTableTableOrderingComposer,
          $$BaselineTableTableAnnotationComposer,
          $$BaselineTableTableCreateCompanionBuilder,
          $$BaselineTableTableUpdateCompanionBuilder,
          (
            BaselineRow,
            BaseReferences<_$AppDatabase, $BaselineTableTable, BaselineRow>,
          ),
          BaselineRow,
          PrefetchHooks Function()
        > {
  $$BaselineTableTableTableManager(_$AppDatabase db, $BaselineTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$BaselineTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$BaselineTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$BaselineTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> baselineId = const Value.absent(),
                Value<int> version = const Value.absent(),
                Value<int> createdAt = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => BaselineTableCompanion(
                baselineId: baselineId,
                version: version,
                createdAt: createdAt,
                json: json,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String baselineId,
                required int version,
                required int createdAt,
                required String json,
                Value<int> rowid = const Value.absent(),
              }) => BaselineTableCompanion.insert(
                baselineId: baselineId,
                version: version,
                createdAt: createdAt,
                json: json,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$BaselineTableTable, BaselineRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $BaselineTableTable,
                    BaselineRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$BaselineTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $BaselineTableTable,
      BaselineRow,
      $$BaselineTableTableFilterComposer,
      $$BaselineTableTableOrderingComposer,
      $$BaselineTableTableAnnotationComposer,
      $$BaselineTableTableCreateCompanionBuilder,
      $$BaselineTableTableUpdateCompanionBuilder,
      (
        BaselineRow,
        BaseReferences<_$AppDatabase, $BaselineTableTable, BaselineRow>,
      ),
      BaselineRow,
      PrefetchHooks Function()
    >;
typedef $$ScheduleTableTableCreateCompanionBuilder =
    ScheduleTableCompanion Function({
      Value<int> id,
      required String day,
      required String sourceId,
      required String json,
    });
typedef $$ScheduleTableTableUpdateCompanionBuilder =
    ScheduleTableCompanion Function({
      Value<int> id,
      Value<String> day,
      Value<String> sourceId,
      Value<String> json,
    });

class $$ScheduleTableTableFilterComposer
    extends Composer<_$AppDatabase, $ScheduleTableTable> {
  $$ScheduleTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );
}

class $$ScheduleTableTableOrderingComposer
    extends Composer<_$AppDatabase, $ScheduleTableTable> {
  $$ScheduleTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get day => $composableBuilder(
    column: $table.day,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get sourceId => $composableBuilder(
    column: $table.sourceId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$ScheduleTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $ScheduleTableTable> {
  $$ScheduleTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get day =>
      $composableBuilder(column: $table.day, builder: (column) => column);

  GeneratedColumn<String> get sourceId =>
      $composableBuilder(column: $table.sourceId, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$ScheduleTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $ScheduleTableTable,
          ScheduleRow,
          $$ScheduleTableTableFilterComposer,
          $$ScheduleTableTableOrderingComposer,
          $$ScheduleTableTableAnnotationComposer,
          $$ScheduleTableTableCreateCompanionBuilder,
          $$ScheduleTableTableUpdateCompanionBuilder,
          (
            ScheduleRow,
            BaseReferences<_$AppDatabase, $ScheduleTableTable, ScheduleRow>,
          ),
          ScheduleRow,
          PrefetchHooks Function()
        > {
  $$ScheduleTableTableTableManager(_$AppDatabase db, $ScheduleTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$ScheduleTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$ScheduleTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$ScheduleTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                Value<String> day = const Value.absent(),
                Value<String> sourceId = const Value.absent(),
                Value<String> json = const Value.absent(),
              }) => ScheduleTableCompanion(
                id: id,
                day: day,
                sourceId: sourceId,
                json: json,
              ),
          createCompanionCallback:
              ({
                Value<int> id = const Value.absent(),
                required String day,
                required String sourceId,
                required String json,
              }) => ScheduleTableCompanion.insert(
                id: id,
                day: day,
                sourceId: sourceId,
                json: json,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$ScheduleTableTable, ScheduleRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $ScheduleTableTable,
                    ScheduleRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$ScheduleTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $ScheduleTableTable,
      ScheduleRow,
      $$ScheduleTableTableFilterComposer,
      $$ScheduleTableTableOrderingComposer,
      $$ScheduleTableTableAnnotationComposer,
      $$ScheduleTableTableCreateCompanionBuilder,
      $$ScheduleTableTableUpdateCompanionBuilder,
      (
        ScheduleRow,
        BaseReferences<_$AppDatabase, $ScheduleTableTable, ScheduleRow>,
      ),
      ScheduleRow,
      PrefetchHooks Function()
    >;
typedef $$DecisionTableTableCreateCompanionBuilder =
    DecisionTableCompanion Function({
      Value<int> id,
      required String kind,
      required String json,
    });
typedef $$DecisionTableTableUpdateCompanionBuilder =
    DecisionTableCompanion Function({
      Value<int> id,
      Value<String> kind,
      Value<String> json,
    });

class $$DecisionTableTableFilterComposer
    extends Composer<_$AppDatabase, $DecisionTableTable> {
  $$DecisionTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );
}

class $$DecisionTableTableOrderingComposer
    extends Composer<_$AppDatabase, $DecisionTableTable> {
  $$DecisionTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get kind => $composableBuilder(
    column: $table.kind,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$DecisionTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $DecisionTableTable> {
  $$DecisionTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get kind =>
      $composableBuilder(column: $table.kind, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$DecisionTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $DecisionTableTable,
          DecisionRow,
          $$DecisionTableTableFilterComposer,
          $$DecisionTableTableOrderingComposer,
          $$DecisionTableTableAnnotationComposer,
          $$DecisionTableTableCreateCompanionBuilder,
          $$DecisionTableTableUpdateCompanionBuilder,
          (
            DecisionRow,
            BaseReferences<_$AppDatabase, $DecisionTableTable, DecisionRow>,
          ),
          DecisionRow,
          PrefetchHooks Function()
        > {
  $$DecisionTableTableTableManager(_$AppDatabase db, $DecisionTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$DecisionTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$DecisionTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$DecisionTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<int> id = const Value.absent(),
            Value<String> kind = const Value.absent(),
            Value<String> json = const Value.absent(),
          }) => DecisionTableCompanion(id: id, kind: kind, json: json),
          createCompanionCallback: ({
            Value<int> id = const Value.absent(),
            required String kind,
            required String json,
          }) => DecisionTableCompanion.insert(id: id, kind: kind, json: json),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$DecisionTableTable, DecisionRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $DecisionTableTable,
                    DecisionRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$DecisionTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $DecisionTableTable,
      DecisionRow,
      $$DecisionTableTableFilterComposer,
      $$DecisionTableTableOrderingComposer,
      $$DecisionTableTableAnnotationComposer,
      $$DecisionTableTableCreateCompanionBuilder,
      $$DecisionTableTableUpdateCompanionBuilder,
      (
        DecisionRow,
        BaseReferences<_$AppDatabase, $DecisionTableTable, DecisionRow>,
      ),
      DecisionRow,
      PrefetchHooks Function()
    >;
typedef $$IncidentTableTableCreateCompanionBuilder =
    IncidentTableCompanion Function({
      required String id,
      required String state,
      required int openedAt,
      Value<int?> closedAt,
      required String json,
      Value<int> rowid,
    });
typedef $$IncidentTableTableUpdateCompanionBuilder =
    IncidentTableCompanion Function({
      Value<String> id,
      Value<String> state,
      Value<int> openedAt,
      Value<int?> closedAt,
      Value<String> json,
      Value<int> rowid,
    });

class $$IncidentTableTableFilterComposer
    extends Composer<_$AppDatabase, $IncidentTableTable> {
  $$IncidentTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get openedAt => $composableBuilder(
    column: $table.openedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get closedAt => $composableBuilder(
    column: $table.closedAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );
}

class $$IncidentTableTableOrderingComposer
    extends Composer<_$AppDatabase, $IncidentTableTable> {
  $$IncidentTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get state => $composableBuilder(
    column: $table.state,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get openedAt => $composableBuilder(
    column: $table.openedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get closedAt => $composableBuilder(
    column: $table.closedAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$IncidentTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $IncidentTableTable> {
  $$IncidentTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<String> get state =>
      $composableBuilder(column: $table.state, builder: (column) => column);

  GeneratedColumn<int> get openedAt =>
      $composableBuilder(column: $table.openedAt, builder: (column) => column);

  GeneratedColumn<int> get closedAt =>
      $composableBuilder(column: $table.closedAt, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$IncidentTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $IncidentTableTable,
          IncidentRow,
          $$IncidentTableTableFilterComposer,
          $$IncidentTableTableOrderingComposer,
          $$IncidentTableTableAnnotationComposer,
          $$IncidentTableTableCreateCompanionBuilder,
          $$IncidentTableTableUpdateCompanionBuilder,
          (
            IncidentRow,
            BaseReferences<_$AppDatabase, $IncidentTableTable, IncidentRow>,
          ),
          IncidentRow,
          PrefetchHooks Function()
        > {
  $$IncidentTableTableTableManager(_$AppDatabase db, $IncidentTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$IncidentTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$IncidentTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$IncidentTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<String> state = const Value.absent(),
                Value<int> openedAt = const Value.absent(),
                Value<int?> closedAt = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => IncidentTableCompanion(
                id: id,
                state: state,
                openedAt: openedAt,
                closedAt: closedAt,
                json: json,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required String state,
                required int openedAt,
                Value<int?> closedAt = const Value.absent(),
                required String json,
                Value<int> rowid = const Value.absent(),
              }) => IncidentTableCompanion.insert(
                id: id,
                state: state,
                openedAt: openedAt,
                closedAt: closedAt,
                json: json,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$IncidentTableTable, IncidentRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $IncidentTableTable,
                    IncidentRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$IncidentTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $IncidentTableTable,
      IncidentRow,
      $$IncidentTableTableFilterComposer,
      $$IncidentTableTableOrderingComposer,
      $$IncidentTableTableAnnotationComposer,
      $$IncidentTableTableCreateCompanionBuilder,
      $$IncidentTableTableUpdateCompanionBuilder,
      (
        IncidentRow,
        BaseReferences<_$AppDatabase, $IncidentTableTable, IncidentRow>,
      ),
      IncidentRow,
      PrefetchHooks Function()
    >;
typedef $$PlanTableTableCreateCompanionBuilder = PlanTableCompanion Function({
  required String incidentId,
  required String json,
  Value<String?> previousJson,
  required int updatedAt,
  Value<int> rowid,
});
typedef $$PlanTableTableUpdateCompanionBuilder = PlanTableCompanion Function({
  Value<String> incidentId,
  Value<String> json,
  Value<String?> previousJson,
  Value<int> updatedAt,
  Value<int> rowid,
});

class $$PlanTableTableFilterComposer
    extends Composer<_$AppDatabase, $PlanTableTable> {
  $$PlanTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get incidentId => $composableBuilder(
    column: $table.incidentId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get previousJson => $composableBuilder(
    column: $table.previousJson,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PlanTableTableOrderingComposer
    extends Composer<_$AppDatabase, $PlanTableTable> {
  $$PlanTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get incidentId => $composableBuilder(
    column: $table.incidentId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get previousJson => $composableBuilder(
    column: $table.previousJson,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get updatedAt => $composableBuilder(
    column: $table.updatedAt,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PlanTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $PlanTableTable> {
  $$PlanTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get incidentId => $composableBuilder(
    column: $table.incidentId,
    builder: (column) => column,
  );

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);

  GeneratedColumn<String> get previousJson => $composableBuilder(
    column: $table.previousJson,
    builder: (column) => column,
  );

  GeneratedColumn<int> get updatedAt =>
      $composableBuilder(column: $table.updatedAt, builder: (column) => column);
}

class $$PlanTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $PlanTableTable,
          PlanRow,
          $$PlanTableTableFilterComposer,
          $$PlanTableTableOrderingComposer,
          $$PlanTableTableAnnotationComposer,
          $$PlanTableTableCreateCompanionBuilder,
          $$PlanTableTableUpdateCompanionBuilder,
          (PlanRow, BaseReferences<_$AppDatabase, $PlanTableTable, PlanRow>),
          PlanRow,
          PrefetchHooks Function()
        > {
  $$PlanTableTableTableManager(_$AppDatabase db, $PlanTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PlanTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PlanTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PlanTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> incidentId = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<String?> previousJson = const Value.absent(),
                Value<int> updatedAt = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => PlanTableCompanion(
                incidentId: incidentId,
                json: json,
                previousJson: previousJson,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String incidentId,
                required String json,
                Value<String?> previousJson = const Value.absent(),
                required int updatedAt,
                Value<int> rowid = const Value.absent(),
              }) => PlanTableCompanion.insert(
                incidentId: incidentId,
                json: json,
                previousJson: previousJson,
                updatedAt: updatedAt,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PlanTableTable, PlanRow>(table),
                  BaseReferences<_$AppDatabase, $PlanTableTable, PlanRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PlanTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $PlanTableTable,
      PlanRow,
      $$PlanTableTableFilterComposer,
      $$PlanTableTableOrderingComposer,
      $$PlanTableTableAnnotationComposer,
      $$PlanTableTableCreateCompanionBuilder,
      $$PlanTableTableUpdateCompanionBuilder,
      (PlanRow, BaseReferences<_$AppDatabase, $PlanTableTable, PlanRow>),
      PlanRow,
      PrefetchHooks Function()
    >;
typedef $$TemplateTableTableCreateCompanionBuilder =
    TemplateTableCompanion Function({
      required String id,
      required int position,
      required String json,
      Value<int> rowid,
    });
typedef $$TemplateTableTableUpdateCompanionBuilder =
    TemplateTableCompanion Function({
      Value<String> id,
      Value<int> position,
      Value<String> json,
      Value<int> rowid,
    });

class $$TemplateTableTableFilterComposer
    extends Composer<_$AppDatabase, $TemplateTableTable> {
  $$TemplateTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnFilters(column),
  );
}

class $$TemplateTableTableOrderingComposer
    extends Composer<_$AppDatabase, $TemplateTableTable> {
  $$TemplateTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get id => $composableBuilder(
    column: $table.id,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get position => $composableBuilder(
    column: $table.position,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get json => $composableBuilder(
    column: $table.json,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$TemplateTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $TemplateTableTable> {
  $$TemplateTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get id =>
      $composableBuilder(column: $table.id, builder: (column) => column);

  GeneratedColumn<int> get position =>
      $composableBuilder(column: $table.position, builder: (column) => column);

  GeneratedColumn<String> get json =>
      $composableBuilder(column: $table.json, builder: (column) => column);
}

class $$TemplateTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $TemplateTableTable,
          TemplateRow,
          $$TemplateTableTableFilterComposer,
          $$TemplateTableTableOrderingComposer,
          $$TemplateTableTableAnnotationComposer,
          $$TemplateTableTableCreateCompanionBuilder,
          $$TemplateTableTableUpdateCompanionBuilder,
          (
            TemplateRow,
            BaseReferences<_$AppDatabase, $TemplateTableTable, TemplateRow>,
          ),
          TemplateRow,
          PrefetchHooks Function()
        > {
  $$TemplateTableTableTableManager(_$AppDatabase db, $TemplateTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$TemplateTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$TemplateTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$TemplateTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<String> id = const Value.absent(),
                Value<int> position = const Value.absent(),
                Value<String> json = const Value.absent(),
                Value<int> rowid = const Value.absent(),
              }) => TemplateTableCompanion(
                id: id,
                position: position,
                json: json,
                rowid: rowid,
              ),
          createCompanionCallback:
              ({
                required String id,
                required int position,
                required String json,
                Value<int> rowid = const Value.absent(),
              }) => TemplateTableCompanion.insert(
                id: id,
                position: position,
                json: json,
                rowid: rowid,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$TemplateTableTable, TemplateRow>(table),
                  BaseReferences<
                    _$AppDatabase,
                    $TemplateTableTable,
                    TemplateRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$TemplateTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $TemplateTableTable,
      TemplateRow,
      $$TemplateTableTableFilterComposer,
      $$TemplateTableTableOrderingComposer,
      $$TemplateTableTableAnnotationComposer,
      $$TemplateTableTableCreateCompanionBuilder,
      $$TemplateTableTableUpdateCompanionBuilder,
      (
        TemplateRow,
        BaseReferences<_$AppDatabase, $TemplateTableTable, TemplateRow>,
      ),
      TemplateRow,
      PrefetchHooks Function()
    >;
typedef $$MetaTableTableCreateCompanionBuilder = MetaTableCompanion Function({
  required String key,
  required String value,
  Value<int> rowid,
});
typedef $$MetaTableTableUpdateCompanionBuilder = MetaTableCompanion Function({
  Value<String> key,
  Value<String> value,
  Value<int> rowid,
});

class $$MetaTableTableFilterComposer
    extends Composer<_$AppDatabase, $MetaTableTable> {
  $$MetaTableTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnFilters(column),
  );
}

class $$MetaTableTableOrderingComposer
    extends Composer<_$AppDatabase, $MetaTableTable> {
  $$MetaTableTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<String> get key => $composableBuilder(
    column: $table.key,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get value => $composableBuilder(
    column: $table.value,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$MetaTableTableAnnotationComposer
    extends Composer<_$AppDatabase, $MetaTableTable> {
  $$MetaTableTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<String> get key =>
      $composableBuilder(column: $table.key, builder: (column) => column);

  GeneratedColumn<String> get value =>
      $composableBuilder(column: $table.value, builder: (column) => column);
}

class $$MetaTableTableTableManager
    extends
        RootTableManager<
          _$AppDatabase,
          $MetaTableTable,
          MetaRow,
          $$MetaTableTableFilterComposer,
          $$MetaTableTableOrderingComposer,
          $$MetaTableTableAnnotationComposer,
          $$MetaTableTableCreateCompanionBuilder,
          $$MetaTableTableUpdateCompanionBuilder,
          (MetaRow, BaseReferences<_$AppDatabase, $MetaTableTable, MetaRow>),
          MetaRow,
          PrefetchHooks Function()
        > {
  $$MetaTableTableTableManager(_$AppDatabase db, $MetaTableTable table)
    : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$MetaTableTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$MetaTableTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$MetaTableTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback: ({
            Value<String> key = const Value.absent(),
            Value<String> value = const Value.absent(),
            Value<int> rowid = const Value.absent(),
          }) => MetaTableCompanion(key: key, value: value, rowid: rowid),
          createCompanionCallback: ({
            required String key,
            required String value,
            Value<int> rowid = const Value.absent(),
          }) => MetaTableCompanion.insert(key: key, value: value, rowid: rowid),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$MetaTableTable, MetaRow>(table),
                  BaseReferences<_$AppDatabase, $MetaTableTable, MetaRow>(
                    db,
                    table,
                    e,
                  ),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$MetaTableTableProcessedTableManager =
    ProcessedTableManager<
      _$AppDatabase,
      $MetaTableTable,
      MetaRow,
      $$MetaTableTableFilterComposer,
      $$MetaTableTableOrderingComposer,
      $$MetaTableTableAnnotationComposer,
      $$MetaTableTableCreateCompanionBuilder,
      $$MetaTableTableUpdateCompanionBuilder,
      (MetaRow, BaseReferences<_$AppDatabase, $MetaTableTable, MetaRow>),
      MetaRow,
      PrefetchHooks Function()
    >;

class $AppDatabaseManager {
  final _$AppDatabase _db;
  $AppDatabaseManager(this._db);
  $$ConfigTableTableTableManager get configTable =>
      $$ConfigTableTableTableManager(_db, _db.configTable);
  $$DeviceTableTableTableManager get deviceTable =>
      $$DeviceTableTableTableManager(_db, _db.deviceTable);
  $$ObservationTableTableTableManager get observationTable =>
      $$ObservationTableTableTableManager(_db, _db.observationTable);
  $$StatusTableTableTableManager get statusTable =>
      $$StatusTableTableTableManager(_db, _db.statusTable);
  $$HealthTableTableTableManager get healthTable =>
      $$HealthTableTableTableManager(_db, _db.healthTable);
  $$BaselineTableTableTableManager get baselineTable =>
      $$BaselineTableTableTableManager(_db, _db.baselineTable);
  $$ScheduleTableTableTableManager get scheduleTable =>
      $$ScheduleTableTableTableManager(_db, _db.scheduleTable);
  $$DecisionTableTableTableManager get decisionTable =>
      $$DecisionTableTableTableManager(_db, _db.decisionTable);
  $$IncidentTableTableTableManager get incidentTable =>
      $$IncidentTableTableTableManager(_db, _db.incidentTable);
  $$PlanTableTableTableManager get planTable =>
      $$PlanTableTableTableManager(_db, _db.planTable);
  $$TemplateTableTableTableManager get templateTable =>
      $$TemplateTableTableTableManager(_db, _db.templateTable);
  $$MetaTableTableTableManager get metaTable =>
      $$MetaTableTableTableManager(_db, _db.metaTable);
}

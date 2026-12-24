import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:adr_core/adr_core.dart';
import 'package:flutter/foundation.dart';

import '../secrets/secret_store.dart';
import '../services/config_service.dart';

/// A configuration file read for import, checked but not yet applied.
@immutable
final class ConfigImportPreview {
  /// Creates a preview.
  ConfigImportPreview({
    this.config,
    this.error,
    List<ValidationIssue> issues = const [],
    List<String> sourcesNeedingSecrets = const [],
    List<String> sourcesKeepingSecrets = const [],
  }) : issues = List.unmodifiable(issues),
       sourcesNeedingSecrets = List.unmodifiable(sourcesNeedingSecrets),
       sourcesKeepingSecrets = List.unmodifiable(sourcesKeepingSecrets);

  /// The configuration to apply, or `null` when the file could not be read.
  final AppConfig? config;

  /// Why the file could not be read, in plain language.
  final String? error;

  /// Validation problems; the import is refused while there are any.
  final List<ValidationIssue> issues;

  /// Labels of sources that need a password, key or token entered after the
  /// import (exports never hold secrets).
  final List<String> sourcesNeedingSecrets;

  /// Labels of sources that keep the secret already saved on this computer,
  /// because their ID, kind and address are unchanged.
  final List<String> sourcesKeepingSecrets;

  /// Whether [AppConfigState.applyImport] would accept this preview.
  bool get canApply => config != null && issues.isEmpty;
}

/// The configuration for the settings screens: load, validate, save,
/// export and import.
///
/// Exports are the adr_core JSON of the configuration. They never hold
/// secrets: `SourceConfig` strips secret-looking options and URL parts, and
/// secrets live only in the [SecretStore].
///
/// An imported source keeps its saved secret only when its ID, kind and
/// address match the source already configured here. Otherwise its
/// secret reference is cleared, so a file cannot point a saved password at
/// a different server or at another program's secure storage entry.
class AppConfigState extends ChangeNotifier {
  /// Creates the state over [config].
  AppConfigState({required this._config, required this._secrets}) {
    _sub = _config.changes.listen((_) => notifyListeners());
  }

  final ConfigService _config;
  final SecretStore _secrets;
  StreamSubscription<AppConfig>? _sub;
  bool _saving = false;
  bool _disposed = false;

  /// The configuration in use.
  AppConfig get config => _config.current;

  /// Whether a campus is set; the setup wizard runs until it is.
  bool get isConfigured => _config.current.isConfigured;

  /// Whether a save is running.
  bool get saving => _saving;

  /// Problems in the configuration in use.
  List<ValidationIssue> get issues => _config.current.validate();

  /// Problems [candidate] would have.
  List<ValidationIssue> validate(AppConfig candidate) => candidate.validate();

  /// Saves [next] when it has no validation problems, and returns the
  /// problems (empty on success).
  Future<List<ValidationIssue>> save(AppConfig next) =>
      _busy(() => _config.save(next));

  /// Applies [change] to the configuration in use and saves it when the
  /// result is valid.
  Future<List<ValidationIssue>> edit(AppConfig Function(AppConfig) change) =>
      save(change(_config.current));

  /// Replaces the application settings.
  Future<List<ValidationIssue>> saveSettings(AppSettings settings) =>
      edit((c) => c.copyWith(settings: settings));

  /// The configuration as indented JSON, without secrets.
  String exportJson({bool includeBaselines = true}) =>
      const JsonEncoder.withIndent('  ')
          .convert(_config.current.toJson(includeBaselines: includeBaselines));

  /// Writes [exportJson] to [file].
  Future<void> exportToFile(File file, {bool includeBaselines = true}) =>
      file.writeAsString(
        exportJson(includeBaselines: includeBaselines),
        flush: true,
      );

  /// Reads and checks a configuration file's [text] without applying it.
  Future<ConfigImportPreview> previewImport(String text) async {
    final AppConfig parsed;
    try {
      parsed = AppConfig.fromJson(jsonDecode(text));
    } on FormatException catch (e) {
      return ConfigImportPreview(
        error: e.message.isEmpty
            ? 'The file is not a configuration file.'
            : e.message,
      );
    } on Object {
      return ConfigImportPreview(
        error: 'The file is not a valid configuration file.',
      );
    }
    final current = _config.current;
    final needing = <String>[];
    final keeping = <String>[];
    final sources = <SourceConfig>[];
    for (final source in parsed.sources) {
      final existing = current.sourceById(source.id);
      final sameTarget =
          existing != null &&
          existing.kind == source.kind &&
          existing.baseUrl == source.baseUrl &&
          existing.secretRef != null;
      if (sameTarget) {
        final ref = existing.secretRef!;
        if (await _hasSecret(ref)) {
          keeping.add(source.label);
          sources.add(source.copyWith(secretRef: ref));
          continue;
        }
      }
      final wanted = source.secretRef != null;
      sources.add(source.copyWith(clearSecretRef: true));
      if (wanted || existing?.secretRef != null) needing.add(source.label);
    }
    final config = parsed.copyWith(sources: sources);
    return ConfigImportPreview(
      config: config,
      issues: config.validate(),
      sourcesNeedingSecrets: needing,
      sourcesKeepingSecrets: keeping,
    );
  }

  /// Replaces the configuration with the previewed one. Returns the
  /// validation problems; nothing changes while there are any.
  Future<List<ValidationIssue>> applyImport(ConfigImportPreview preview) {
    final config = preview.config;
    if (config == null) {
      return Future.value(const [
        ValidationIssue('', 'The file could not be read.'),
      ]);
    }
    return save(config);
  }

  Future<bool> _hasSecret(String ref) async {
    if (!SecretKeys.isOwned(ref)) return false;
    try {
      return await _secrets.contains(ref);
    } on SecretStoreException {
      return false;
    }
  }

  Future<T> _busy<T>(Future<T> Function() action) async {
    _saving = true;
    _notify();
    try {
      return await action();
    } finally {
      _saving = false;
      _notify();
    }
  }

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

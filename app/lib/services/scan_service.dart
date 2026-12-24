import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:adr_netscan/adr_netscan.dart'
    as netscan
    show createBaseline, defaultNonCoveringKinds, markCoverage;
import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../data/local_store.dart';
import 'config_service.dart';

/// Where a sweep stands, for the network baseline screen.
@immutable
final class ScanStatus {
  /// Creates a status.
  const ScanStatus({
    this.progress,
    this.outcome,
    this.error,
    this.running = false,
  });

  /// The latest progress of the running or last sweep.
  final SweepProgress? progress;

  /// The result of the last finished sweep.
  final SweepOutcome? outcome;

  /// Why the last sweep failed, in plain language.
  final String? error;

  /// Whether a sweep is running.
  final bool running;
}

/// How the saved MAC vendor list got onto this computer.
enum OuiOrigin {
  /// Downloaded from the IEEE by the app.
  downloaded,

  /// Loaded with "Load from file".
  file,

  /// Saved some other way, such as by the `fetch_oui` tool or an earlier
  /// version of the app, so the app does not know how.
  unknown,
}

/// When the vendor list was last saved, and how.
@immutable
final class OuiSaved {
  /// Creates the record.
  const OuiSaved({required this.at, required this.origin});

  /// When the newest vendor list file was saved (UTC).
  final DateTime at;

  /// How it was saved.
  final OuiOrigin origin;

  @override
  bool operator ==(Object other) =>
      other is OuiSaved && other.at == at && other.origin == origin;

  @override
  int get hashCode => Object.hash(at, origin);

  @override
  String toString() => 'OuiSaved(${origin.name}, $at)';
}

/// A vendor list file loaded with [ScanService.importOuiFile].
@immutable
final class OuiImport {
  /// Creates the result.
  const OuiImport({required this.fileName, required this.entries});

  /// The registry file it replaced, such as `oui.csv`.
  final String fileName;

  /// The vendor entries in the file.
  final int entries;

  @override
  bool operator ==(Object other) =>
      other is OuiImport &&
      other.fileName == fileName &&
      other.entries == entries;

  @override
  int get hashCode => Object.hash(fileName, entries);

  @override
  String toString() => 'OuiImport($fileName, $entries entries)';
}

/// The sweep rate and concurrency the commander chose.
@immutable
final class SweepSettings {
  /// Creates settings. [rate] is echo requests per second; [concurrency]
  /// is pings in flight at once.
  const SweepSettings({
    this.rate = ScanService.defaultSweepRate,
    this.concurrency = ScanService.defaultSweepConcurrency,
  });

  /// Echo requests per second, from 1 to [ScanService.maxSweepRate].
  final int rate;

  /// Pings in flight at once, from 1 to [ScanService.maxSweepConcurrency].
  final int concurrency;

  /// Whether [value] is an allowed [rate].
  static bool validRate(int? value) =>
      value != null && value >= 1 && value <= ScanService.maxSweepRate;

  /// Whether [value] is an allowed [concurrency].
  static bool validConcurrency(int? value) =>
      value != null && value >= 1 && value <= ScanService.maxSweepConcurrency;

  /// Whether both values are allowed.
  bool get isValid => validRate(rate) && validConcurrency(concurrency);

  /// Whether these are the defaults.
  bool get isDefault => this == const SweepSettings();

  @override
  bool operator ==(Object other) =>
      other is SweepSettings &&
      other.rate == rate &&
      other.concurrency == concurrency;

  @override
  int get hashCode => Object.hash(rate, concurrency);

  @override
  String toString() => 'SweepSettings($rate per second, $concurrency at once)';
}

/// Subnet sweeps, network baselines and the MAC vendor list.
///
/// It performs the following:
/// 1. Plans and runs rate-limited sweeps with progress and cancel
///    ([planSweep], [startSweep], [cancelSweep]). Sweeps larger than a /20
///    need `allowLargeSubnets`; the docs ask for network-team sign-off.
/// 2. Creates baselines from the last sweep, compares a sweep with a
///    baseline, merges accepted changes, and retires or restores hosts.
///    Every change is a new version: the latest goes into
///    `AppConfig.baselines`, every version into the [LocalStore].
///    Comparisons cover only the subnets the last sweep finished, so hosts
///    it never pinged are not reported missing.
/// 3. Marks which baseline hosts other sources already report
///    ([markCoverage]), so they are not counted twice. Ping and NetDisco
///    never count as coverage: NetDisco knows a node's address but not
///    whether the AV device works.
/// 4. Loads the IEEE MAC vendor lists from the app's `oui` directory,
///    downloads them when the commander asks ([downloadAllOui]) or loads a
///    file the commander picks ([importOuiFile]), and records which of
///    the two it was ([ouiSavedAt]). Nothing is downloaded otherwise.
/// 5. Keeps the commander's network-team sign-off for sweeps
///    ([loadScanSignOff], [saveScanSignOff]), the sweep settings
///    ([loadSweepSettings], [saveSweepSettings]) and the comparison rows
///    ignored per baseline ([loadIgnoredRows], [saveIgnoredRows]) in the
///    local store's [preferenceGroup].
/// 6. Asks NetDisco, when the caller passes it to [startSweep], for the MAC
///    addresses that ARP could not find (`SweepOutcome.remoteMacs`).
/// 7. Keeps each vendor list file's `ETag`, so the next download is a
///    conditional `GET` that skips files that have not changed.
final class ScanService {
  /// Creates the service. [sweeper] builds a sweeper for the current vendor
  /// list; the default uses the system pinger, ARP and reverse DNS.
  ScanService({
    required this._store,
    required this._config,
    required this.ouiDirectory,
    SubnetSweeper Function(OuiDatabase oui)? sweeper,
    OuiDownloader? downloader,
    Clock? clock,
    this.sweepRefusal,
  }) : _sweeperFactory = sweeper ?? _systemSweeper,
       _downloader = downloader ?? OuiDownloader(),
       _clock = clock ?? const Clock();

  static SubnetSweeper _systemSweeper(OuiDatabase oui) => SubnetSweeper(
    pinger: createSystemPinger(),
    macResolver: createSystemMacResolver(),
    reverseDns: SystemReverseDns(),
    oui: oui,
    localNetwork: createSystemLocalNetworkInfo(),
  );

  final LocalStore _store;
  final ConfigService _config;
  final SubnetSweeper Function(OuiDatabase oui) _sweeperFactory;
  final OuiDownloader _downloader;
  final Clock _clock;

  /// The preference group holding the sign-off and the vendor list
  /// record.
  static const String preferenceGroup = 'network';

  /// The key of the sign-off time (ISO-8601 UTC) in [preferenceGroup].
  static const String signOffKey = 'scanSignOffConfirmedAt';

  /// The key of the time the vendor list was last saved (ISO-8601 UTC).
  static const String ouiSavedAtKey = 'ouiSavedAt';

  /// The key of how the vendor list was last saved (an [OuiOrigin] name).
  static const String ouiOriginKey = 'ouiSavedFrom';

  /// The key of the saved echo requests per second.
  static const String sweepRateKey = 'sweepRate';

  /// The key of the saved pings in flight at once.
  static const String sweepConcurrencyKey = 'sweepConcurrency';

  /// The key of the ignored comparison rows: a map from baseline ID to a
  /// list of row keys.
  static const String ignoredRowsKey = 'ignoredComparisonRows';

  /// The key of each vendor list file's `ETag`: a map from file name (such
  /// as `oui.csv`) to the `ETag` the IEEE server sent with it.
  static const String ouiEtagsKey = 'ouiEtags';

  /// The default and largest echo requests per second.
  static const int defaultSweepRate = 50, maxSweepRate = 200;

  /// The default and largest number of pings in flight.
  static const int defaultSweepConcurrency = 32, maxSweepConcurrency = 64;

  /// The most ignored rows kept per baseline; the oldest go first.
  static const int maxIgnoredRows = 5000;

  /// The largest vendor list file accepted by [importOuiFile], in bytes.
  static const int maxOuiFileBytes = 32 * 1024 * 1024;

  /// Where the vendor list files live.
  final Directory ouiDirectory;

  /// When set, every sweep is refused with this message before anything is
  /// sent. Demo mode sets it, so a demo never pings real networks.
  final String? sweepRefusal;

  List<String> _lastOuiUnchanged = const [];

  final StreamController<ScanStatus> _out =
      StreamController<ScanStatus>.broadcast();
  OuiDatabase _oui = OuiDatabase.empty;
  SweepJob? _job;
  ScanStatus _status = const ScanStatus();
  Future<void> _preferenceWrites = Future.value();

  /// Every status change.
  Stream<ScanStatus> get statuses => _out.stream;

  /// The latest status.
  ScanStatus get status => _status;

  /// The loaded MAC vendor list (empty until [loadOui]).
  OuiDatabase get oui => _oui;

  /// The results of the last finished sweep, or an empty list.
  List<ScanResult> get lastResults => _status.outcome?.results ?? const [];

  /// The paths of the vendor list files, by registry file name.
  Map<String, String> get ouiFiles => {
    for (final name in OuiDownloader.registries.keys)
      name: p.join(ouiDirectory.path, name),
  };

  /// Loads the vendor lists found in [ouiDirectory]. Missing files are
  /// skipped. Throws [FormatException] for a damaged file.
  Future<OuiDatabase> loadOui() async {
    _oui = await OuiDatabase.loadFiles(ouiFiles.values);
    return _oui;
  }

  /// The file names the last [downloadAllOui] found unchanged (HTTP 304),
  /// in registry order.
  List<String> get lastOuiUnchanged => _lastOuiUnchanged;

  /// Downloads every IEEE registry (MA-L, MA-M, MA-S and IAB), so smaller
  /// blocks get vendor names too, then reloads the lists. A file that
  /// fails does not stop the others; it keeps its earlier copy, if any.
  /// Only call this when the commander asks.
  ///
  /// A file saved by an earlier download is fetched with its `ETag`
  /// (`If-None-Match`), so a file that has not changed is not downloaded
  /// again; [lastOuiUnchanged] lists those. A file with no saved copy is
  /// always fetched in full.
  ///
  /// Returns the file names that failed, in registry order; empty when
  /// every file was saved or unchanged. When a file was saved the lists
  /// are reloaded, which throws [FormatException] if another saved file
  /// is damaged.
  Future<List<String>> downloadAllOui() async {
    final failed = <String>[];
    final unchanged = <String>[];
    final etags = await _ouiEtags();
    final before = Map.of(etags);
    var saved = false;
    for (final MapEntry(key: name, value: url)
        in OuiDownloader.registries.entries) {
      final path = ouiFiles[name]!;
      try {
        // Without the file, a "not modified" answer would leave nothing.
        final known = etags[name];
        final etag = known != null && await File(path).exists() ? known : null;
        final result = await _downloader.download(url, path, etag: etag);
        if (result.notModified) {
          unchanged.add(name);
        } else {
          saved = true;
        }
        if (result.etag case final tag? when tag.isNotEmpty) {
          etags[name] = tag;
        } else {
          etags.remove(name);
        }
      } on Object {
        failed.add(name);
      }
    }
    _lastOuiUnchanged = List.unmodifiable(unchanged);
    if (!mapEquals(before, etags)) await _saveOuiEtags(etags);
    if (saved) {
      await _recordOui(OuiOrigin.downloaded);
      await loadOui();
    }
    return failed;
  }

  /// Checks the IEEE registry CSV at [path], saves it atomically in place
  /// of the matching registry file (MA-L as `oui.csv`, MA-M as `mam.csv`,
  /// MA-S as `oui36.csv`, IAB as `iab.csv`) and reloads the lists.
  ///
  /// Throws [FormatException] with a plain-language message when the file
  /// cannot be read, is larger than 32 MB, is not UTF-8, or is not an
  /// IEEE vendor list. Nothing is saved then.
  Future<OuiImport> importOuiFile(String path) async {
    final List<int> bytes;
    try {
      final file = File(path);
      if (await file.length() > maxOuiFileBytes) throw _tooLarge;
      bytes = await file.readAsBytes();
    } on FileSystemException {
      throw const FormatException('The file could not be read.');
    }
    if (bytes.length > maxOuiFileBytes) throw _tooLarge;
    final (registry, entries) = await Isolate.run(() => _registryOf(bytes));
    final name = OuiDownloader.fileForRegistry[registry];
    final target = name == null ? null : ouiFiles[name];
    if (name == null || target == null) {
      throw const FormatException(
        'The file is not one of the IEEE MA-L, MA-M, MA-S or IAB lists.',
      );
    }
    try {
      await writeAtomically(target, bytes);
    } on FileSystemException {
      throw const FormatException('The vendor list could not be saved.');
    }
    // The saved ETag describes the file just replaced; sending it would
    // let the server answer "not modified" for a file the app no longer
    // has.
    final etags = await _ouiEtags();
    if (etags.remove(name) != null) await _saveOuiEtags(etags);
    await _recordOui(OuiOrigin.file);
    try {
      await loadOui();
    } on FormatException {
      throw FormatException(
        'The file was saved as $name, but another saved vendor list could '
        'not be read. Download the vendor list again.',
      );
    }
    return OuiImport(fileName: name, entries: entries);
  }

  static const FormatException _tooLarge = FormatException(
    'The file is larger than 32 MB, which is not expected for a vendor '
    'list.',
  );

  /// The registry most entries of [bytes] belong to, and the number of
  /// entries.
  static (String, int) _registryOf(List<int> bytes) {
    final String text;
    try {
      text = utf8.decode(bytes);
    } on FormatException {
      throw const FormatException('The file is not UTF-8 text.');
    }
    final List<OuiAssignment> parsed;
    try {
      parsed = OuiDatabase.parseCsv(text);
    } on FormatException {
      throw const FormatException(
        'The file is not an IEEE vendor list: the header row is missing.',
      );
    }
    if (parsed.isEmpty) {
      throw const FormatException('The file has no vendor entries.');
    }
    final counts = <String, int>{};
    for (final a in parsed) {
      counts[a.registry] = (counts[a.registry] ?? 0) + 1;
    }
    final top = counts.entries.reduce((a, b) => b.value > a.value ? b : a);
    return (top.key, parsed.length);
  }

  /// When the vendor list was last saved and how, or null when no vendor
  /// list file is saved.
  ///
  /// The origin is the one the app recorded when it saved the newest file.
  /// A file newer than that record (such as one saved by the `fetch_oui`
  /// tool) shows its own date with [OuiOrigin.unknown].
  Future<OuiSaved?> ouiSavedAt() async {
    DateTime? newest;
    for (final path in ouiFiles.values) {
      final file = File(path);
      if (!await file.exists()) continue;
      final modified = (await file.lastModified()).toUtc();
      if (newest == null || modified.isAfter(newest)) newest = modified;
    }
    if (newest == null) return null;
    final values = await _store.loadPreferences(preferenceGroup);
    final at = _time(values?[ouiSavedAtKey]);
    final origin = switch (values?[ouiOriginKey]) {
      final String name => OuiOrigin.values.asNameMap()[name],
      _ => null,
    };
    // The record is written just after the file, so the file is never
    // newer than the record unless something else replaced it.
    if (at != null &&
        origin != null &&
        !newest.isAfter(at.add(const Duration(minutes: 1)))) {
      return OuiSaved(at: at, origin: origin);
    }
    return OuiSaved(at: newest, origin: OuiOrigin.unknown);
  }

  /// The saved `ETag` of each vendor list file, by file name. Empty when
  /// none is saved or the store cannot be read: the download then fetches
  /// every file in full.
  Future<Map<String, String>> _ouiEtags() async {
    try {
      final values = await _store.loadPreferences(preferenceGroup);
      return switch (values?[ouiEtagsKey]) {
        final Map<Object?, Object?> map => {
          for (final MapEntry(:key, :value) in map.entries)
            if (key is String &&
                value is String &&
                OuiDownloader.registries.containsKey(key))
              key: value,
        },
        _ => {},
      };
    } on Object {
      return {};
    }
  }

  /// Saves [etags]. Like the vendor list record, a store that cannot save
  /// them does not fail the download: the next one fetches in full.
  Future<void> _saveOuiEtags(Map<String, String> etags) async {
    try {
      await _updatePreferences((values) {
        if (etags.isEmpty) {
          values.remove(ouiEtagsKey);
        } else {
          values[ouiEtagsKey] = Map<String, Object?>.of(etags);
        }
      });
    } on Object {
      // See above.
    }
  }

  /// Records how the vendor list was just saved. The record only labels
  /// the list, so a store that cannot save it does not fail the download
  /// or import: [ouiSavedAt] then reports the file date as unknown origin.
  Future<void> _recordOui(OuiOrigin origin) async {
    try {
      await _updatePreferences((values) {
        values[ouiSavedAtKey] = _clock.now().toUtc().toIso8601String();
        values[ouiOriginKey] = origin.name;
      });
    } on Object {
      // See above.
    }
  }

  /// When the commander confirmed network-team sign-off for sweeps, or
  /// null when it is not confirmed.
  Future<DateTime?> loadScanSignOff() async {
    final values = await _store.loadPreferences(preferenceGroup);
    return _time(values?[signOffKey]);
  }

  /// Saves the sign-off time [at], or clears it when [at] is null. The
  /// time is kept as ISO-8601 UTC.
  Future<void> saveScanSignOff(DateTime? at) => _updatePreferences((values) {
    if (at == null) {
      values.remove(signOffKey);
    } else {
      values[signOffKey] = at.toUtc().toIso8601String();
    }
  });

  /// The saved sweep settings. A value that is missing or out of range
  /// gives its default.
  Future<SweepSettings> loadSweepSettings() async {
    final values = await _store.loadPreferences(preferenceGroup);
    final rate = values?[sweepRateKey];
    final concurrency = values?[sweepConcurrencyKey];
    return SweepSettings(
      rate: rate is int && SweepSettings.validRate(rate)
          ? rate
          : defaultSweepRate,
      concurrency:
          concurrency is int && SweepSettings.validConcurrency(concurrency)
          ? concurrency
          : defaultSweepConcurrency,
    );
  }

  /// Saves [settings]. The defaults are saved as nothing, so a later change
  /// to the defaults applies. Throws [ArgumentError] for values out of
  /// range.
  Future<void> saveSweepSettings(SweepSettings settings) {
    if (!settings.isValid) {
      throw ArgumentError.value(settings, 'settings', 'out of range');
    }
    return _updatePreferences((values) {
      if (settings.rate == defaultSweepRate) {
        values.remove(sweepRateKey);
      } else {
        values[sweepRateKey] = settings.rate;
      }
      if (settings.concurrency == defaultSweepConcurrency) {
        values.remove(sweepConcurrencyKey);
      } else {
        values[sweepConcurrencyKey] = settings.concurrency;
      }
    });
  }

  /// The comparison rows the commander ignored, by baseline ID. Row keys
  /// are made by the network screen; this only keeps them.
  Future<Map<String, Set<String>>> loadIgnoredRows() async {
    final values = await _store.loadPreferences(preferenceGroup);
    return switch (values?[ignoredRowsKey]) {
      final Map<Object?, Object?> map => {
        for (final MapEntry(:key, :value) in map.entries)
          if (key is String && value is List && value.isNotEmpty)
            key: {...value.whereType<String>()},
      },
      _ => {},
    };
  }

  /// Saves the ignored rows of [baselineId], replacing the earlier ones;
  /// an empty set removes them. Keeps at most [maxIgnoredRows], dropping
  /// the first ones.
  Future<void> saveIgnoredRows(String baselineId, Set<String> keys) =>
      _updatePreferences((values) {
        final all = <String, Object?>{
          if (values[ignoredRowsKey] case final Map<Object?, Object?> map)
            for (final MapEntry(:key, :value) in map.entries)
              if (key is String) key: value,
        };
        if (keys.isEmpty) {
          all.remove(baselineId);
        } else {
          final list = keys.toList();
          all[baselineId] = list.length > maxIgnoredRows
              ? list.sublist(list.length - maxIgnoredRows)
              : list;
        }
        if (all.isEmpty) {
          values.remove(ignoredRowsKey);
        } else {
          values[ignoredRowsKey] = all;
        }
      });

  static DateTime? _time(Object? raw) =>
      raw is String ? DateTime.tryParse(raw)?.toUtc() : null;

  /// Changes the [preferenceGroup] values one write at a time, so the
  /// sign-off and the vendor list record never overwrite each other.
  Future<void> _updatePreferences(void Function(Map<String, Object?>) change) {
    final write = _preferenceWrites.then((_) async {
      final values = {...?await _store.loadPreferences(preferenceGroup)};
      change(values);
      await _store.savePreferences(preferenceGroup, values);
    });
    _preferenceWrites = write.then<void>((_) {}, onError: (Object _) {});
    return write;
  }

  /// The plan for sweeping [subnets], without the large-sweep check, so the
  /// screen can show its size and ask for confirmation. Throws
  /// [SweepRefusedException] for invalid or too-large subnets.
  SweepPlan planSweep(List<SubnetSpec> subnets) => SweepPlan.unchecked(subnets);

  /// Starts sweeping [subnets] (default: the configured subnets). Throws
  /// [SweepRefusedException] before sending anything when the plan is
  /// refused, and [StateError] when a sweep is already running.
  ///
  /// [remoteMacs] (NetDisco in the app) is asked for the MAC addresses
  /// that ARP could not find; without it those stay unknown. Either way
  /// the outcome's `remoteMacs` says how it went.
  SweepJob startSweep({
    List<SubnetSpec>? subnets,
    SweepOptions options = const SweepOptions(),
    RemoteMacLookup? remoteMacs,
  }) {
    final refusal = sweepRefusal;
    if (refusal != null) throw SweepRefusedException(refusal);
    if (_job != null) throw StateError('A sweep is already running.');
    final job = _sweeperFactory(_oui).start(
      subnets ?? _config.current.subnets,
      options: options,
      remoteMacs: remoteMacs,
    );
    _job = job;
    _emit(ScanStatus(progress: job.latest, running: true));
    job.progress.listen((progress) {
      // The last progress event can arrive after the result; it must not
      // turn a finished sweep back into a running one.
      if (!identical(_job, job)) return;
      _emit(ScanStatus(progress: progress, running: true));
    });
    job.result.then(
      (outcome) {
        _job = null;
        _emit(ScanStatus(progress: job.latest, outcome: outcome));
      },
      onError: (Object error) {
        _job = null;
        _emit(
          ScanStatus(
            progress: job.latest,
            error: error is NetscanException
                ? error.message
                : 'The sweep stopped with an unexpected error.',
          ),
        );
      },
    );
    return job;
  }

  /// Stops the running sweep; its partial result is kept.
  void cancelSweep() => _job?.cancel();

  void _emit(ScanStatus status) {
    _status = status;
    if (!_out.isClosed) _out.add(status);
  }

  /// The latest version of the baseline [id], or `null`.
  NetworkBaseline? baseline(String id) {
    for (final b in _config.current.baselines) {
      if (b.id == id) return b;
    }
    return null;
  }

  /// Every stored version of baseline [id], oldest first.
  Future<List<NetworkBaseline>> versions(String id) =>
      _store.loadBaselineVersions(id);

  /// Creates and saves a baseline from the last sweep.
  ///
  /// [subnets] defaults to the subnets that sweep finished, so the
  /// baseline never claims a subnet that was not swept (such as one added
  /// to the configuration after the sweep).
  Future<NetworkBaseline> createBaseline({
    required String id,
    String? label,
    List<SubnetSpec>? subnets,
  }) async {
    final outcome = _status.outcome;
    if (outcome == null) throw StateError('Run a sweep first.');
    final created = netscan.createBaseline(
      id: id,
      label: label,
      results: outcome.results,
      subnets: subnets ?? outcome.sweptSubnets,
      now: _clock.now(),
    );
    await saveBaseline(created);
    return created;
  }

  /// Compares the last sweep (or [scan]) with baseline [id].
  ///
  /// Only hosts in [sweptSubnets] can be missing. For the last sweep it
  /// defaults to the subnets that sweep finished, so hosts it never pinged
  /// (in subnets it did not cover, or after a cancel) are not reported
  /// missing; with no finished sweep, no host is. For a given [scan] it
  /// defaults to the baseline's own subnets.
  BaselineDiff diff(
    String id, {
    List<ScanResult>? scan,
    List<SubnetSpec>? sweptSubnets,
  }) {
    final base = baseline(id);
    if (base == null) throw ArgumentError.value(id, 'id', 'no such baseline');
    if (scan != null) {
      return diffBaseline(base, scan, sweptSubnets: sweptSubnets);
    }
    final outcome = _status.outcome;
    return diffBaseline(
      base,
      outcome?.results ?? const [],
      sweptSubnets: sweptSubnets ?? outcome?.sweptSubnets ?? const [],
    );
  }

  /// Merges the last sweep into baseline [id], adding the new hosts in
  /// [acceptNew] and adopting changed MACs or names for [acceptChangesFor].
  Future<NetworkBaseline> merge(
    String id, {
    Set<String> acceptNew = const {},
    Set<String> acceptChangesFor = const {},
  }) => _change(
    id,
    (b) => mergeScanIntoBaseline(
      b,
      lastResults,
      now: _clock.now(),
      acceptNew: acceptNew,
      acceptChangesFor: acceptChangesFor,
    ),
  );

  /// Retires the hosts at [ips]: they are no longer tracked or alerted on.
  Future<NetworkBaseline> retire(String id, Iterable<String> ips) =>
      _change(id, (b) => retireHosts(b, ips, now: _clock.now()));

  /// Tracks the hosts at [ips] again.
  Future<NetworkBaseline> unretire(String id, Iterable<String> ips) =>
      _change(id, (b) => unretireHosts(b, ips, now: _clock.now()));

  /// Marks the hosts of baseline [id] that [identities] (from the device
  /// sources) already report, and saves the result.
  ///
  /// Ping and NetDisco identities never count
  /// (`netscan.defaultNonCoveringKinds`): NetDisco reports every node's
  /// address but never that a device is offline, so a host only NetDisco
  /// knows still needs pinging.
  Future<NetworkBaseline> markCoverage(
    String id,
    List<DeviceIdentity> identities,
  ) async {
    final base = baseline(id);
    if (base == null) throw ArgumentError.value(id, 'id', 'no such baseline');
    final marked = netscan.markCoverage(
      base,
      identities,
      ignoreKinds: netscan.defaultNonCoveringKinds,
    );
    if (marked == base) return base;
    // Coverage is derived data: it replaces the current version in place.
    await saveBaseline(marked);
    return marked;
  }

  /// Deletes baseline [id], every version and its ignored rows.
  Future<void> deleteBaseline(String id) async {
    await _store.deleteBaseline(id);
    try {
      await saveIgnoredRows(id, const {});
    } on Object {
      // Left-over row keys hide nothing: no baseline has this ID now.
    }
    await _config.update(
      (c) => c.copyWith(
        baselines: [
          for (final b in c.baselines)
            if (b.id != id) b,
        ],
      ),
    );
  }

  Future<NetworkBaseline> _change(
    String id,
    NetworkBaseline Function(NetworkBaseline) change,
  ) async {
    final base = baseline(id);
    if (base == null) throw ArgumentError.value(id, 'id', 'no such baseline');
    final next = change(base);
    await saveBaseline(next);
    return next;
  }

  /// Saves [baseline] as a version (replacing a stored one with the same
  /// version number) and makes it the current one.
  ///
  /// An existing baseline keeps its place in `AppConfig.baselines`; a new
  /// one goes at the end. The order matters: a ping source with no
  /// `baselineId` watches the first baseline.
  Future<void> saveBaseline(NetworkBaseline baseline) async {
    await _store.saveBaselineVersion(baseline);
    await _config.update((c) {
      final baselines = [...c.baselines];
      final index = baselines.indexWhere((b) => b.id == baseline.id);
      if (index < 0) {
        baselines.add(baseline);
      } else {
        baselines[index] = baseline;
      }
      return c.copyWith(baselines: baselines);
    });
  }

  /// Cancels a running sweep and stops sending statuses.
  Future<void> dispose() async {
    _job?.cancel();
    await _out.close();
  }
}

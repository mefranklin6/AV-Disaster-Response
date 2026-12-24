// Shared code for tool/check_licenses.dart and tool/sbom.dart.
//
// Uses dart:io only, so the scripts run from the repository root after
// `flutter pub get` without adding dependencies to the workspace.

import 'dart:convert';
import 'dart:io';

/// How a license family is treated by the dependency policy.
enum LicensePolicy {
  /// Permissive and MIT-compatible (MIT, BSD, Apache-2.0, Zlib, ISC, ...).
  permissive,

  /// File-level copyleft (MPL-2.0). Allowed for unmodified dependencies,
  /// flagged in the report so a reviewer knows it is there.
  weakCopyleft,

  /// GPL, LGPL or AGPL. Not allowed.
  copyleft,

  /// No license text could be recognised. Not allowed until reviewed.
  unknown,
}

/// A license family the classifier can recognise.
enum LicenseKind {
  /// MIT License.
  mit('MIT', 'MIT', LicensePolicy.permissive),

  /// BSD 2-Clause "Simplified" License.
  bsd2('BSD-2-Clause', 'BSD-2-Clause', LicensePolicy.permissive),

  /// BSD 3-Clause "New" or "Revised" License.
  bsd3('BSD-3-Clause', 'BSD-3-Clause', LicensePolicy.permissive),

  /// Apache License 2.0.
  apache2('Apache-2.0', 'Apache-2.0', LicensePolicy.permissive),

  /// zlib License.
  zlib('Zlib', 'Zlib', LicensePolicy.permissive),

  /// ISC License.
  isc('ISC', 'ISC', LicensePolicy.permissive),

  /// The Unlicense.
  unlicense('Unlicense', 'Unlicense', LicensePolicy.permissive),

  /// Creative Commons Zero 1.0 (public domain dedication).
  cc0('CC0-1.0', 'CC0-1.0', LicensePolicy.permissive),

  /// Other public domain dedication.
  publicDomain('Public domain', null, LicensePolicy.permissive),

  /// Mozilla Public License 2.0.
  mpl2('MPL-2.0', 'MPL-2.0', LicensePolicy.weakCopyleft),

  /// GNU General Public License (any version).
  gpl('GPL', null, LicensePolicy.copyleft),

  /// GNU Lesser or Library General Public License (any version).
  lgpl('LGPL', null, LicensePolicy.copyleft),

  /// GNU Affero General Public License (any version).
  agpl('AGPL', null, LicensePolicy.copyleft);

  const LicenseKind(this.label, this.spdxId, this.policy);

  /// Short human-readable name used in reports.
  final String label;

  /// SPDX identifier, or null when the family has no single SPDX id.
  final String? spdxId;

  /// How the dependency policy treats this family.
  final LicensePolicy policy;
}

/// Normalizes license text for matching: lower case, every run of
/// non-alphanumeric characters collapsed to one space. This makes matching
/// immune to line wrapping, quotes and punctuation.
String normalizeLicenseText(String text) =>
    text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

bool _hasAny(String normalized, List<String> phrases) =>
    phrases.any((p) => normalized.contains(normalizeLicenseText(p)));

/// Returns every license family whose text appears in [text].
///
/// A file that bundles several licenses (or a folder with several license
/// files concatenated) yields several kinds. An empty set means unknown.
Set<LicenseKind> classifyLicenseText(String text) {
  final n = normalizeLicenseText(text);
  final kinds = <LicenseKind>{};

  final agpl = _hasAny(n, ['GNU Affero General Public License']);
  final lgpl = _hasAny(n, [
    'GNU Lesser General Public License',
    'GNU Library General Public License',
  ]);
  if (agpl) kinds.add(LicenseKind.agpl);
  if (lgpl) kinds.add(LicenseKind.lgpl);
  // LGPL and AGPL texts quote the GPL; only count GPL on its own.
  if (!agpl && !lgpl && _hasAny(n, ['GNU General Public License'])) {
    kinds.add(LicenseKind.gpl);
  }

  if (_hasAny(n, [
    'Mozilla Public License Version 2.0',
    'Mozilla Public License, v. 2.0',
    'Mozilla Public License 2.0',
  ])) {
    kinds.add(LicenseKind.mpl2);
  }

  if (_hasAny(n, [
    'Apache License, Version 2.0',
    'Apache License Version 2.0',
    'Apache License 2.0',
  ])) {
    kinds.add(LicenseKind.apache2);
  }

  if (_hasAny(n, [
    'Permission is hereby granted, free of charge, to any person obtaining '
        'a copy',
  ])) {
    kinds.add(LicenseKind.mit);
  }

  if (_hasAny(n, [
    'Redistribution and use in source and binary forms, with or without '
        'modification, are permitted',
  ])) {
    kinds.add(
      _hasAny(n, ['endorse or promote products'])
          ? LicenseKind.bsd3
          : LicenseKind.bsd2,
    );
  }

  if (_hasAny(n, ['Altered source versions must be plainly marked'])) {
    kinds.add(LicenseKind.zlib);
  }

  if (_hasAny(n, [
    'Permission to use, copy, modify, and/or distribute this software for '
        'any purpose with or without fee is hereby granted',
    'Permission to use, copy, modify, and distribute this software for any '
        'purpose with or without fee is hereby granted',
  ])) {
    kinds.add(LicenseKind.isc);
  }

  if (_hasAny(n, [
    'This is free and unencumbered software released into the public domain',
  ])) {
    kinds.add(LicenseKind.unlicense);
  } else if (_hasAny(n, ['CC0 1.0 Universal'])) {
    kinds.add(LicenseKind.cc0);
  } else if (kinds.isEmpty &&
      _hasAny(n, [
        'dedicated to the public domain',
        'released into the public domain',
      ])) {
    kinds.add(LicenseKind.publicDomain);
  }

  return kinds;
}

/// Display form of a set of kinds, e.g. `MIT` or `BSD-3-Clause AND MIT`.
String describeKinds(Set<LicenseKind> kinds) {
  if (kinds.isEmpty) return 'Unknown';
  final labels = kinds.map((k) => k.label).toList()..sort();
  return labels.join(' AND ');
}

/// The policy that applies to a set of kinds: the strictest one wins.
LicensePolicy policyFor(Set<LicenseKind> kinds) {
  if (kinds.isEmpty) return LicensePolicy.unknown;
  if (kinds.any((k) => k.policy == LicensePolicy.copyleft)) {
    return LicensePolicy.copyleft;
  }
  if (kinds.any((k) => k.policy == LicensePolicy.weakCopyleft)) {
    return LicensePolicy.weakCopyleft;
  }
  return LicensePolicy.permissive;
}

/// Packages that ship with the Flutter SDK. Their licenses come with the
/// SDK (BSD-3-Clause for the framework; `sky_engine` carries its own bundled
/// third-party notices), so the policy reports them but never fails on them.
const sdkPackages = <String>{
  'flutter',
  'flutter_test',
  'flutter_localizations',
  'flutter_web_plugins',
  'flutter_driver',
  'integration_test',
  'sky_engine',
};

/// A reviewed exception: a package whose license file is not inside the
/// package folder, with the license it was verified to carry.
class AllowListEntry {
  /// Creates an allow-list entry.
  const AllowListEntry({
    required this.kinds,
    required this.reason,
    required this.evidence,
  });

  /// The license verified by a reviewer.
  final Set<LicenseKind> kinds;

  /// Why the exception exists.
  final String reason;

  /// Where a reviewer can confirm the license.
  final String evidence;
}

/// Documented exceptions. Every entry must name where the license was
/// verified. Keep this list short.
const allowList = <String, AllowListEntry>{
  'avsm_client': AllowListEntry(
    kinds: {LicenseKind.mit},
    reason:
        'Git dependency from the AV-System-Metrics monorepo. Its MIT LICENSE '
        'is at the repository root, not in packages/avsm_client. The checker '
        'looks in the git checkout root first; this entry covers pinned '
        'commits whose tree predates that file.',
    evidence:
        'https://github.com/mefranklin6/AV-System-Metrics/blob/main/LICENSE',
  ),
};

/// Where a resolved package came from.
enum PackageSource {
  /// pub.dev or another hosted repository.
  hosted,

  /// A git dependency.
  git,

  /// The Flutter or Dart SDK.
  sdk,

  /// A path dependency outside the workspace.
  path,

  /// A member of this pub workspace (or the workspace root).
  workspace,
}

/// One entry from `pubspec.lock`.
class LockEntry {
  /// Creates a lock entry.
  const LockEntry({
    required this.name,
    required this.version,
    required this.source,
    required this.dependency,
    this.gitUrl,
    this.gitRef,
    this.hostedUrl,
  });

  /// Package name.
  final String name;

  /// Resolved version.
  final String version;

  /// `hosted`, `git`, `sdk` or `path`.
  final String source;

  /// `direct main`, `direct dev`, `transitive` or `direct overridden`.
  final String dependency;

  /// Repository URL for git packages.
  final String? gitUrl;

  /// Resolved commit for git packages.
  final String? gitRef;

  /// Repository URL for hosted packages.
  final String? hostedUrl;
}

String _unquote(String v) {
  final t = v.trim();
  if (t.length >= 2 &&
      ((t.startsWith('"') && t.endsWith('"')) ||
          (t.startsWith("'") && t.endsWith("'")))) {
    return t.substring(1, t.length - 1);
  }
  return t;
}

/// Parses the `packages:` section of a `pubspec.lock` file.
///
/// The lock format is generated by pub and stable, so a small
/// indentation-based reader is enough; this keeps the tool dart:io-only.
Map<String, LockEntry> parsePubspecLock(String content) {
  final result = <String, LockEntry>{};
  var inPackages = false;
  String? name;
  var fields = <String, String>{};

  void flush() {
    final n = name;
    if (n == null) return;
    result[n] = LockEntry(
      name: n,
      version: fields['version'] ?? '',
      source: fields['source'] ?? '',
      dependency: fields['dependency'] ?? '',
      gitUrl: fields['source'] == 'git' ? fields['url'] : null,
      gitRef: fields['resolved-ref'],
      hostedUrl: fields['source'] == 'hosted' ? fields['url'] : null,
    );
    name = null;
    fields = <String, String>{};
  }

  for (final raw in const LineSplitter().convert(content)) {
    if (raw.trim().isEmpty || raw.trimLeft().startsWith('#')) continue;
    final indent = raw.length - raw.trimLeft().length;
    final line = raw.trim();
    if (indent == 0) {
      flush();
      inPackages = line == 'packages:';
      continue;
    }
    if (!inPackages) continue;
    final colon = line.indexOf(':');
    if (colon < 0) continue;
    final key = line.substring(0, colon).trim();
    final value = _unquote(line.substring(colon + 1));
    if (indent == 2) {
      flush();
      name = key;
    } else if (indent >= 4 && value.isNotEmpty) {
      // Nested description fields (url, resolved-ref) sit at indent 6.
      fields.putIfAbsent(key, () => value);
    }
  }
  flush();
  return result;
}

/// A package from `.dart_tool/package_config.json`, with its license.
class ResolvedPackage {
  /// Creates a resolved package.
  ResolvedPackage({
    required this.name,
    required this.version,
    required this.source,
    required this.rootDir,
    required this.kinds,
    required this.licenseFiles,
    this.lock,
    this.allowListed,
  });

  /// Package name.
  final String name;

  /// Resolved version, or an empty string when unknown.
  final String version;

  /// Where the package came from.
  final PackageSource source;

  /// The package's root folder on disk.
  final Directory rootDir;

  /// Recognised license families.
  final Set<LicenseKind> kinds;

  /// License files that were read, as absolute paths.
  final List<String> licenseFiles;

  /// The `pubspec.lock` entry, when there is one.
  final LockEntry? lock;

  /// The allow-list entry used, when the license came from the allow-list.
  final AllowListEntry? allowListed;

  /// Whether the policy exempts this package (workspace or SDK).
  bool get exempt =>
      source == PackageSource.workspace || sdkPackages.contains(name);

  /// Policy for the recognised licenses.
  LicensePolicy get policy => policyFor(kinds);

  /// Whether this package passes the dependency policy.
  bool get passes =>
      exempt ||
      policy == LicensePolicy.permissive ||
      policy == LicensePolicy.weakCopyleft;

  /// Short status word for reports.
  String get status {
    if (sdkPackages.contains(name)) return 'ok (SDK)';
    if (source == PackageSource.workspace) return 'ok (workspace)';
    if (allowListed != null && passes) return 'ok (allow-list)';
    switch (policy) {
      case LicensePolicy.permissive:
        return 'ok';
      case LicensePolicy.weakCopyleft:
        return 'ok (review: weak copyleft)';
      case LicensePolicy.copyleft:
        return 'FAIL (copyleft)';
      case LicensePolicy.unknown:
        return 'FAIL (unknown)';
    }
  }

  /// Package URL (purl) for SBOMs: `pkg:pub/<name>@<version>`.
  String get purl =>
      version.isEmpty ? 'pkg:pub/$name' : 'pkg:pub/$name@$version';
}

final _licenseFileName = RegExp(
  r'^(licen[cs]e|copying|unlicense)([._-].*)?$',
  caseSensitive: false,
);

/// License files directly inside [dir], sorted by name.
List<File> findLicenseFiles(Directory dir) {
  if (!dir.existsSync()) return const [];
  final files =
      dir
          .listSync(followLinks: false)
          .whereType<File>()
          .where((f) => _licenseFileName.hasMatch(_baseName(f.path)))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  return files;
}

String _baseName(String path) {
  final parts = path.split(RegExp(r'[\\/]'));
  return parts.isEmpty ? path : parts.last;
}

String _readText(File f) =>
    const Utf8Decoder(allowMalformed: true).convert(f.readAsBytesSync());

/// For a package inside a pub git cache checkout
/// (`.../git/<repo>-<sha>/sub/dir`), returns the checkout root.
Directory? gitCheckoutRoot(Directory packageDir) {
  var dir = packageDir.absolute;
  for (var i = 0; i < 8; i++) {
    final parent = dir.parent;
    if (parent.path == dir.path) return null;
    if (_baseName(parent.path).toLowerCase() == 'git') return dir;
    dir = parent;
  }
  return null;
}

/// Errors that stop the tools before a report can be produced.
class ToolException implements Exception {
  /// Creates a tool exception with a message for the user.
  ToolException(this.message);

  /// What went wrong.
  final String message;

  @override
  String toString() => message;
}

/// Reads `.dart_tool/package_config.json` and `pubspec.lock` under
/// [repoRoot] and classifies every resolved package's license.
List<ResolvedPackage> resolvePackages(Directory repoRoot) {
  final configFile = File(
    '${repoRoot.path}${Platform.pathSeparator}.dart_tool'
    '${Platform.pathSeparator}package_config.json',
  );
  if (!configFile.existsSync()) {
    throw ToolException(
      'Missing ${configFile.path}. Run `flutter pub get` at the repository '
      'root first.',
    );
  }
  final lockFile = File(
    '${repoRoot.path}${Platform.pathSeparator}pubspec.lock',
  );
  final lock = lockFile.existsSync()
      ? parsePubspecLock(lockFile.readAsStringSync())
      : <String, LockEntry>{};

  final Object? decoded;
  try {
    decoded = jsonDecode(configFile.readAsStringSync());
  } on FormatException catch (e) {
    throw ToolException('Cannot parse ${configFile.path}: ${e.message}');
  }
  if (decoded is! Map<String, dynamic> || decoded['packages'] is! List) {
    throw ToolException('Unexpected format in ${configFile.path}.');
  }

  final repoLicense = findLicenseFiles(repoRoot);
  final repoKinds = classifyLicenseText(repoLicense.map(_readText).join('\n'));
  final repoRootUri = repoRoot.absolute.uri;

  final packages = <ResolvedPackage>[];
  for (final p in decoded['packages'] as List) {
    if (p is! Map<String, dynamic>) continue;
    final name = p['name'] as String?;
    final rootUri = p['rootUri'] as String?;
    if (name == null || rootUri == null) continue;
    final dirUri = configFile.absolute.uri.resolve(
      rootUri.endsWith('/') ? rootUri : '$rootUri/',
    );
    final dir = Directory.fromUri(dirUri);
    final entry = lock[name];
    final isWorkspace = dirUri.toString().startsWith(repoRootUri.toString());

    final PackageSource source;
    if (isWorkspace) {
      source = PackageSource.workspace;
    } else {
      switch (entry?.source) {
        case 'hosted':
          source = PackageSource.hosted;
        case 'git':
          source = PackageSource.git;
        case 'sdk':
          source = PackageSource.sdk;
        case 'path':
          source = PackageSource.path;
        default:
          source = sdkPackages.contains(name)
              ? PackageSource.sdk
              : PackageSource.hosted;
      }
    }

    var files = findLicenseFiles(dir);
    if (files.isEmpty && source == PackageSource.git) {
      final checkout = gitCheckoutRoot(dir);
      if (checkout != null) files = findLicenseFiles(checkout);
    }
    if (files.isEmpty && source == PackageSource.sdk) {
      // flutter_test, flutter_localizations, ... share the SDK's LICENSE.
      final sdkRoot = flutterSdkRoot(dir);
      if (sdkRoot != null) files = findLicenseFiles(sdkRoot);
    }
    var kinds = isWorkspace && files.isEmpty
        ? repoKinds
        : classifyLicenseText(files.map(_readText).join('\n'));
    if (isWorkspace && files.isEmpty) files = repoLicense;

    AllowListEntry? allowed;
    final listed = allowList[name];
    if (listed != null && kinds.isEmpty) {
      kinds = listed.kinds;
      allowed = listed;
    }

    var version = entry?.version ?? '';
    if (source == PackageSource.sdk) {
      version = flutterVersionFor(dir) ?? version;
    }
    if (isWorkspace) version = _pubspecVersion(dir) ?? version;

    packages.add(
      ResolvedPackage(
        name: name,
        version: version,
        source: source,
        rootDir: dir,
        kinds: kinds,
        licenseFiles: files.map((f) => f.path).toList(),
        lock: entry,
        allowListed: allowed,
      ),
    );
  }
  packages.sort((a, b) => a.name.compareTo(b.name));
  return packages;
}

/// The Flutter SDK checkout that contains [sdkPackageDir]: the nearest
/// ancestor with `bin/cache/flutter.version.json`. Returns null when the
/// package is not inside a Flutter SDK.
Directory? flutterSdkRoot(Directory sdkPackageDir) {
  var dir = sdkPackageDir.absolute;
  for (var i = 0; i < 6; i++) {
    if (_flutterVersionFile(dir).existsSync()) return dir;
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}

File _flutterVersionFile(Directory sdkRoot) => File(
  '${sdkRoot.path}${Platform.pathSeparator}bin${Platform.pathSeparator}cache'
  '${Platform.pathSeparator}flutter.version.json',
);

/// The Flutter SDK version for a package that lives inside the SDK, read
/// from `bin/cache/flutter.version.json`. Returns null when not found.
String? flutterVersionFor(Directory sdkPackageDir) {
  final root = flutterSdkRoot(sdkPackageDir);
  if (root == null) return null;
  try {
    final json = jsonDecode(_flutterVersionFile(root).readAsStringSync());
    if (json is Map<String, dynamic>) {
      final v = json['flutterVersion'] ?? json['frameworkVersion'];
      return v is String ? v : null;
    }
  } on FormatException {
    return null;
  }
  return null;
}

String? _pubspecVersion(Directory dir) {
  final f = File('${dir.path}${Platform.pathSeparator}pubspec.yaml');
  if (!f.existsSync()) return null;
  final match = RegExp(
    r'^version:\s*["'
    "'"
    r']?([^\s"'
    "'"
    r']+)',
    multiLine: true,
  ).firstMatch(f.readAsStringSync());
  return match?.group(1);
}

/// Formats [packages] as a fixed-width text table.
String formatTextTable(List<ResolvedPackage> packages) {
  final rows = [
    ['Package', 'Version', 'Source', 'License', 'Status'],
    for (final p in packages)
      [p.name, p.version, p.source.name, describeKinds(p.kinds), p.status],
  ];
  final widths = List<int>.filled(rows.first.length, 0);
  for (final r in rows) {
    for (var i = 0; i < r.length; i++) {
      if (r[i].length > widths[i]) widths[i] = r[i].length;
    }
  }
  final b = StringBuffer();
  for (var j = 0; j < rows.length; j++) {
    final r = rows[j];
    b.writeln(
      [for (var i = 0; i < r.length; i++) r[i].padRight(widths[i])]
          .join('  ')
          .trimRight(),
    );
    if (j == 0) {
      b.writeln(widths.map((w) => '-' * w).join('  '));
    }
  }
  return b.toString();
}

String _mdCell(String s) => s.replaceAll('|', r'\|');

/// Formats [packages] as a Markdown report with a summary and a table.
String formatMarkdown(List<ResolvedPackage> packages, {String? generatedAt}) {
  final b = StringBuffer()
    ..writeln('# Third-party licenses')
    ..writeln()
    ..writeln(
      'Generated by `dart run tool/check_licenses.dart`'
      '${generatedAt == null ? '' : ' on $generatedAt'}.',
    )
    ..writeln()
    ..writeln(summaryLine(packages))
    ..writeln()
    ..writeln('| Package | Version | Source | License | Status |')
    ..writeln('| --- | --- | --- | --- | --- |');
  for (final p in packages) {
    b.writeln(
      '| ${_mdCell(p.name)} | ${_mdCell(p.version)} | ${p.source.name} '
      '| ${_mdCell(describeKinds(p.kinds))} | ${_mdCell(p.status)} |',
    );
  }
  final listed = packages.where((p) => p.allowListed != null).toList();
  if (listed.isNotEmpty) {
    b
      ..writeln()
      ..writeln('## Allow-list')
      ..writeln();
    for (final p in listed) {
      b.writeln(
        '- `${p.name}`: ${p.allowListed!.reason} '
        'Verified at <${p.allowListed!.evidence}>.',
      );
    }
  }
  return b.toString();
}

/// One-line summary: totals per license and the number of failures.
String summaryLine(List<ResolvedPackage> packages) {
  final counts = <String, int>{};
  for (final p in packages) {
    final key = describeKinds(p.kinds);
    counts[key] = (counts[key] ?? 0) + 1;
  }
  final keys = counts.keys.toList()..sort();
  final failures = packages.where((p) => !p.passes).length;
  return '${packages.length} packages: '
      '${keys.map((k) => '$k ${counts[k]}').join(', ')}. '
      '${failures == 0 ? 'No policy failures.' : '$failures policy failure(s).'}';
}

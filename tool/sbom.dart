// Generates a CycloneDX 1.5 JSON SBOM for the resolved workspace.
//
// Run from the repository root after `flutter pub get`:
//
//   dart run tool/sbom.dart [--output sbom.cdx.json] [--version 1.2.3]
//
// Components come from .dart_tool/package_config.json and pubspec.lock.
// Licenses use the same classifier as tool/check_licenses.dart. Workspace
// members are described by the top-level application component rather than
// listed as dependencies.
//
// Set SOURCE_DATE_EPOCH to fix the timestamp for reproducible output.

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'src/licenses.dart';

void main(List<String> args) {
  String? output;
  String? appVersion;
  var root = Directory.current.path;

  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if ((a == '--output' || a == '-o') && i + 1 < args.length) {
      output = args[++i];
    } else if (a.startsWith('--output=')) {
      output = a.substring('--output='.length);
    } else if (a == '--version' && i + 1 < args.length) {
      appVersion = args[++i];
    } else if (a == '--root' && i + 1 < args.length) {
      root = args[++i];
    } else if (a == '--help' || a == '-h') {
      stdout.writeln(_usage);
      return;
    } else {
      stderr
        ..writeln('Unknown argument: $a')
        ..writeln(_usage);
      exitCode = 2;
      return;
    }
  }

  final List<ResolvedPackage> packages;
  try {
    packages = resolvePackages(Directory(root));
  } on ToolException catch (e) {
    stderr.writeln(e.message);
    exitCode = 2;
    return;
  }

  final app = packages.firstWhere(
    (p) => p.name == _appPackage,
    orElse: () => throw StateError('Package $_appPackage is not resolved.'),
  );
  final bom = buildBom(
    packages: packages,
    appVersion: appVersion ?? app.version,
    timestamp: _timestamp(),
  );
  final json = '${const JsonEncoder.withIndent('  ').convert(bom)}\n';

  if (output == null) {
    stdout.write(json);
  } else {
    File(output).writeAsStringSync(json);
    final count = (bom['components'] as List).length;
    stdout.writeln(
      'CycloneDX 1.5 SBOM with $count components written to '
      '$output',
    );
  }
}

const _appPackage = 'av_disaster_response';

const _usage = '''
Usage: dart run tool/sbom.dart [options]

  --output, -o <file>  Write the SBOM to a file (default: stdout).
  --version <v>        Application version (default: app/pubspec.yaml).
  --root <dir>         Repository root (default: current directory).
  --help, -h           Show this help.''';

String _timestamp() {
  final epoch = int.tryParse(Platform.environment['SOURCE_DATE_EPOCH'] ?? '');
  final time = epoch == null
      ? DateTime.now().toUtc()
      : DateTime.fromMillisecondsSinceEpoch(epoch * 1000, isUtc: true);
  return '${time.toIso8601String().split('.').first}Z';
}

String _uuidV4() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-'
      '${h.substring(16, 20)}-${h.substring(20)}';
}

List<Map<String, Object>> _licenses(Set<LicenseKind> kinds) {
  if (kinds.isEmpty) return const [];
  final ids = kinds.map((k) => k.spdxId).toList();
  if (ids.length == 1) {
    final id = ids.single;
    return [
      {
        'license': id == null ? {'name': kinds.single.label} : {'id': id},
      },
    ];
  }
  // Several licenses in one file: a conservative AND expression when every
  // part has an SPDX id, otherwise one named entry per license.
  if (ids.every((id) => id != null)) {
    final sorted = ids.cast<String>()..sort();
    return [
      {'expression': sorted.join(' AND ')},
    ];
  }
  final sortedKinds = kinds.toList()
    ..sort((a, b) => a.label.compareTo(b.label));
  return [
    for (final k in sortedKinds)
      {
        'license': k.spdxId == null ? {'name': k.label} : {'id': k.spdxId!},
      },
  ];
}

/// Builds the CycloneDX 1.5 document as a JSON-encodable map.
Map<String, Object> buildBom({
  required List<ResolvedPackage> packages,
  required String appVersion,
  required String timestamp,
}) {
  final components = <Map<String, Object>>[];
  for (final p in packages) {
    if (p.source == PackageSource.workspace) continue;
    final lock = p.lock;
    final refs = <Map<String, String>>[];
    if (p.source == PackageSource.hosted) {
      final host = lock?.hostedUrl ?? 'https://pub.dev';
      refs.add({
        'type': 'distribution',
        'url': '$host/packages/${p.name}/versions/${p.version}',
      });
    } else if (p.source == PackageSource.git && lock?.gitUrl != null) {
      refs.add({
        'type': 'vcs',
        'url': lock!.gitRef == null
            ? lock.gitUrl!
            : '${lock.gitUrl!}#${lock.gitRef!}',
      });
    }
    final properties = <Map<String, String>>[
      {'name': 'pub:source', 'value': p.source.name},
      if (lock != null && lock.dependency.isNotEmpty)
        {'name': 'pub:dependency', 'value': lock.dependency},
      if (p.allowListed != null)
        {'name': 'adr:license-evidence', 'value': p.allowListed!.evidence},
    ];
    components.add({
      'type': sdkPackages.contains(p.name) ? 'framework' : 'library',
      'bom-ref': p.purl,
      'name': p.name,
      if (p.version.isNotEmpty) 'version': p.version,
      'purl': p.purl,
      'licenses': _licenses(p.kinds),
      if (refs.isNotEmpty) 'externalReferences': refs,
      'properties': properties,
    });
  }

  final appRef = 'pkg:pub/$_appPackage@$appVersion';
  return {
    r'$schema': 'http://cyclonedx.org/schema/bom-1.5.schema.json',
    'bomFormat': 'CycloneDX',
    'specVersion': '1.5',
    'serialNumber': 'urn:uuid:${_uuidV4()}',
    'version': 1,
    'metadata': {
      'timestamp': timestamp,
      'tools': {
        'components': [
          {
            'type': 'application',
            'name': 'tool/sbom.dart',
            'description': 'AV-Disaster-Response SBOM generator',
          },
        ],
      },
      'component': {
        'type': 'application',
        'bom-ref': appRef,
        'name': _appPackage,
        'version': appVersion,
        'description': 'AV Disaster Response desktop app for Windows',
        'purl': appRef,
        'licenses': [
          {
            'license': {'id': 'MIT'},
          },
        ],
        'copyright': 'Copyright (c) 2026 mefranklin6',
      },
    },
    'components': components,
    'dependencies': [
      {
        'ref': appRef,
        'dependsOn': [for (final c in components) c['bom-ref']! as String],
      },
    ],
  };
}

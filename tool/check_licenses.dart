// Checks that every resolved dependency has an MIT-compatible license.
//
// Run from the repository root after `flutter pub get`:
//
//   dart run tool/check_licenses.dart [--markdown out.md] [--quiet]
//
// It reads .dart_tool/package_config.json, finds each package's LICENSE
// file, classifies it, and prints a table. It exits with:
//
//   0  every package passes the policy
//   1  at least one package is GPL, LGPL, AGPL or unrecognised
//   2  usage error or missing pub resolution
//
// Workspace packages (MIT, from the repository LICENSE) and Flutter SDK
// packages are reported but never fail. MPL-2.0 passes with a review note.
// Reviewed exceptions live in `allowList` in tool/src/licenses.dart.

import 'dart:io';

import 'src/licenses.dart';

void main(List<String> args) {
  String? markdownPath;
  var quiet = false;
  var root = Directory.current.path;

  for (var i = 0; i < args.length; i++) {
    final a = args[i];
    if (a == '--markdown' && i + 1 < args.length) {
      markdownPath = args[++i];
    } else if (a.startsWith('--markdown=')) {
      markdownPath = a.substring('--markdown='.length);
    } else if (a == '--root' && i + 1 < args.length) {
      root = args[++i];
    } else if (a == '--quiet' || a == '-q') {
      quiet = true;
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

  if (!quiet) stdout.write(formatTextTable(packages));
  stdout
    ..writeln()
    ..writeln(summaryLine(packages));

  if (markdownPath != null) {
    File(markdownPath).writeAsStringSync(
      formatMarkdown(
        packages,
        generatedAt: DateTime.now().toUtc().toIso8601String(),
      ),
    );
    stdout.writeln('Markdown report written to $markdownPath');
  }

  final failures = packages.where((p) => !p.passes).toList();
  if (failures.isNotEmpty) {
    stderr.writeln();
    stderr.writeln(
      'License policy failed. Dependencies must be MIT-compatible '
      '(MIT, BSD, Apache-2.0, Zlib, ISC, public domain; MPL-2.0 with review).',
    );
    for (final p in failures) {
      final where = p.licenseFiles.isEmpty
          ? 'no LICENSE file found in ${p.rootDir.path}'
          : p.licenseFiles.join(', ');
      stderr.writeln(
        '  ${p.name} ${p.version}: ${describeKinds(p.kinds)} ($where)',
      );
    }
    stderr.writeln(
      'Replace the dependency, or, after a manual review, add a documented '
      'entry to allowList in tool/src/licenses.dart.',
    );
    exitCode = 1;
  }
}

const _usage = '''
Usage: dart run tool/check_licenses.dart [options]

  --markdown <file>  Also write the report as Markdown.
  --root <dir>       Repository root (default: current directory).
  --quiet, -q        Print only the summary and failures.
  --help, -h         Show this help.''';

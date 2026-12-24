// Checks for the repository's Markdown docs, used by tool/test/docs_test.dart.
//
// 1. No doc claims a live test that has not been recorded (CLAUDE.md,
//    rule 7).
// 2. Every relative Markdown link points at a file that exists, and every
//    `#anchor` at a heading (or an `id`/`name` attribute) in that file.

import 'dart:io';

/// Phrases that claim a live test. CLAUDE.md rule 7: during development,
/// GVE and AV-System-Metrics are only available for live testing, and no
/// doc may claim a live test that has not been recorded.
const List<String> unrecordedLiveTestClaims = [
  'Tested against a live system',
  'Tested against live systems',
  'Live-tested source',
];

/// Directories never searched for docs.
const Set<String> skippedDirectories = {
  '.dart_tool',
  '.git',
  '.github',
  'build',
  'node_modules',
  'ephemeral',
};

/// Every `.md` file under [root], skipping build output and tool caches.
List<File> markdownFiles(Directory root) {
  final found = <File>[];
  void walk(Directory dir) {
    for (final entity in dir.listSync(followLinks: false)) {
      final name = entity.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
      if (entity is Directory) {
        if (!skippedDirectories.contains(name)) walk(entity);
      } else if (entity is File && name.toLowerCase().endsWith('.md')) {
        found.add(entity);
      }
    }
  }

  walk(root);
  found.sort((a, b) => a.path.compareTo(b.path));
  return found;
}

/// Whether [file] is a user-facing doc: a README.md anywhere,
/// ACCESSIBILITY.md, SECURITY.md, or anything under docs/.
bool isUserFacingDoc(Directory root, File file) {
  final rel = relativePath(root, file);
  final name = rel.split('/').last;
  return name == 'README.md' ||
      rel == 'ACCESSIBILITY.md' ||
      rel == 'SECURITY.md' ||
      rel.startsWith('docs/');
}

/// [file]'s path relative to [root], with forward slashes.
String relativePath(Directory root, File file) {
  final r = root.absolute.uri.toFilePath().replaceAll('\\', '/');
  final f = file.absolute.path.replaceAll('\\', '/');
  final prefix = r.endsWith('/') ? r : '$r/';
  return f.startsWith(prefix) ? f.substring(prefix.length) : f;
}

/// One problem found in a doc.
final class DocProblem {
  /// Creates a problem at [line] (1-based) of [path].
  const DocProblem(this.path, this.line, this.message);

  /// The file, relative to the repository root.
  final String path;

  /// The 1-based line.
  final int line;

  /// What is wrong.
  final String message;

  @override
  String toString() => '$path:$line: $message';
}

/// The lines of [text] that are not inside a fenced code block, with their
/// 1-based numbers. Inline code spans are blanked out.
List<(int, String)> proseLines(String text) {
  final out = <(int, String)>[];
  String? fence;
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trimLeft();
    final open = RegExp(r'^(`{3,}|~{3,})').firstMatch(trimmed);
    if (fence == null && open != null) {
      fence = open[1]![0] * open[1]!.length;
      continue;
    }
    if (fence != null) {
      if (trimmed.startsWith(fence)) fence = null;
      continue;
    }
    out.add((i + 1, line.replaceAll(RegExp(r'`[^`]*`'), '``')));
  }
  return out;
}

/// The GitHub anchor for a heading's [text]: lower case, Markdown links
/// reduced to their text, punctuation removed and spaces made hyphens.
String headingSlug(String text) {
  var t = text
      .replaceAllMapped(RegExp(r'!?\[([^\]]*)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .trim()
      .toLowerCase();
  t = t.replaceAll(RegExp(r'[^\p{L}\p{N}\p{M} _-]', unicode: true), '');
  return t.replaceAll(' ', '-');
}

/// Every anchor [text] defines: heading slugs (with GitHub's `-1`, `-2`
/// suffixes for repeats) and `id` or `name` attributes.
Set<String> anchorsOf(String text) {
  final anchors = <String>{};
  final seen = <String, int>{};
  String? fence;
  for (final line in text.replaceAll('\r\n', '\n').split('\n')) {
    final trimmed = line.trimLeft();
    final open = RegExp(r'^(`{3,}|~{3,})').firstMatch(trimmed);
    if (fence == null && open != null) {
      fence = open[1]![0] * open[1]!.length;
      continue;
    }
    if (fence != null) {
      if (trimmed.startsWith(fence)) fence = null;
      continue;
    }
    final heading = RegExp(r'^#{1,6}\s+(.*?)\s*#*\s*$').firstMatch(line);
    if (heading != null) {
      final base = headingSlug(heading[1]!.replaceAll('`', ''));
      final n = seen[base] ?? 0;
      anchors.add(n == 0 ? base : '$base-$n');
      seen[base] = n + 1;
    }
    for (final m in RegExp(
      r'''\b(?:id|name)\s*=\s*["']([^"']+)["']''',
    ).allMatches(line)) {
      anchors.add(m[1]!);
    }
  }
  return anchors;
}

/// Inline Markdown links and images in [line]: their targets.
Iterable<String> linkTargets(String line) sync* {
  for (final m in RegExp(r'\]\(([^)\s]+)(?:\s+"[^"]*")?\)').allMatches(line)) {
    yield m[1]!;
  }
}

/// Every unrecorded live-test claim in the user-facing docs under [root].
List<DocProblem> findLiveTestClaims(Directory root) {
  final problems = <DocProblem>[];
  for (final file in markdownFiles(root)) {
    if (!isUserFacingDoc(root, file)) continue;
    final rel = relativePath(root, file);
    final lines = file.readAsStringSync().replaceAll('\r\n', '\n').split('\n');
    for (var i = 0; i < lines.length; i++) {
      final lower = lines[i].toLowerCase();
      for (final claim in unrecordedLiveTestClaims) {
        if (lower.contains(claim.toLowerCase())) {
          problems.add(
            DocProblem(rel, i + 1, 'claims an unrecorded live test: "$claim"'),
          );
        }
      }
    }
  }
  return problems;
}

/// Every relative link under [root] whose file or anchor does not exist.
/// Links to web addresses, `mailto:` and placeholders such as
/// `<repository URL>` are not checked.
List<DocProblem> findBrokenLinks(Directory root) {
  final problems = <DocProblem>[];
  final anchorCache = <String, Set<String>>{};
  Set<String> anchorsIn(File f) => anchorCache.putIfAbsent(
    f.absolute.path,
    () => anchorsOf(f.readAsStringSync()),
  );

  for (final file in markdownFiles(root)) {
    final rel = relativePath(root, file);
    for (final (number, line) in proseLines(file.readAsStringSync())) {
      for (final target in linkTargets(line)) {
        if (RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*:').hasMatch(target) ||
            target.startsWith('<') ||
            target.startsWith('//')) {
          continue;
        }
        final hash = target.indexOf('#');
        final pathPart = hash < 0 ? target : target.substring(0, hash);
        final anchor = hash < 0 ? null : target.substring(hash + 1);
        final File targetFile;
        if (pathPart.isEmpty) {
          targetFile = file;
        } else {
          final resolved = file.absolute.uri.resolve(pathPart);
          final asFile = File.fromUri(resolved);
          final asDir = Directory.fromUri(resolved);
          if (!asFile.existsSync() && !asDir.existsSync()) {
            problems.add(DocProblem(rel, number, 'no such file: $target'));
            continue;
          }
          if (!asFile.existsSync()) continue; // A directory link.
          targetFile = asFile;
        }
        if (anchor == null || anchor.isEmpty) continue;
        if (!targetFile.path.toLowerCase().endsWith('.md')) continue;
        final decoded = Uri.decodeComponent(anchor).toLowerCase();
        if (!anchorsIn(targetFile).contains(decoded)) {
          problems.add(DocProblem(rel, number, 'no such anchor: $target'));
        }
      }
    }
  }
  return problems;
}

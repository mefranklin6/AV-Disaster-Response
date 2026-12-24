// Run from the repository root: dart test tool/test
//
// package:test resolves through the shared workspace resolution (other
// members depend on it); the workspace root pubspec declares no dependencies.
// ignore: depend_on_referenced_packages
import 'package:test/test.dart';

import 'dart:io';

import '../src/docs_check.dart';

/// The repository root: the working directory, or the one above `tool/`.
Directory findRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 4; i++) {
    if (File('${dir.path}/CLAUDE.md').existsSync() &&
        Directory('${dir.path}/tool').existsSync()) {
      return dir;
    }
    dir = dir.parent;
  }
  throw StateError('Run from the repository root.');
}

void main() {
  group('slugs and anchors', () {
    test('headings become GitHub anchors', () {
      expect(headingSlug('3. Buildings'), '3-buildings');
      expect(
        headingSlug('Import building acronyms and aliases (optional)'),
        'import-building-acronyms-and-aliases-optional',
      );
      expect(
        headingSlug('Shell: navigation rail and status bar'),
        'shell-navigation-rail-and-status-bar',
      );
      expect(headingSlug('Rooms & devices'), 'rooms--devices');
      expect(headingSlug('[Link](x.md) text'), 'link-text');
    });

    test('repeated headings get numbered anchors; code is skipped', () {
      const text =
          '# Notes\n\n## Notes\n\n```md\n## Hidden\n```\n'
          '<a id="custom"></a>\n';
      expect(anchorsOf(text), {'notes', 'notes-1', 'custom'});
    });

    test('links in code are not read', () {
      final lines = proseLines('[a](b.md)\n```\n[c](d.md)\n```\n`[e](f.md)`');
      final targets = [for (final (_, l) in lines) ...linkTargets(l)];
      expect(targets, ['b.md']);
    });
  });

  test('broken links, anchors and live-test claims are found', () {
    final dir = Directory.systemTemp.createTempSync('docs_check_');
    addTearDown(() => dir.deleteSync(recursive: true));
    Directory('${dir.path}/docs').createSync();
    File('${dir.path}/docs/guide.md').writeAsStringSync(
      '# Guide\n\n## Set up\n\nGVE: Tested against live systems.\n',
    );
    File('${dir.path}/README.md').writeAsStringSync(
      '# Readme\n\n'
      '[ok](docs/guide.md#set-up) [ok](#readme) [web](https://example.com)\n'
      '[gone](docs/missing.md) [bad](docs/guide.md#nowhere)\n',
    );
    expect(findBrokenLinks(dir).map((p) => p.toString()), [
      'README.md:4: no such file: docs/missing.md',
      'README.md:4: no such anchor: docs/guide.md#nowhere',
    ]);
    expect(findLiveTestClaims(dir).map((p) => p.toString()), [
      'docs/guide.md:5: claims an unrecorded live test: '
          '"Tested against live systems"',
    ]);
  });

  group('repository docs', () {
    final root = findRoot();

    test('no doc claims a live test that has not been recorded', () {
      final problems = findLiveTestClaims(root);
      expect(problems, isEmpty, reason: problems.join('\n'));
    });

    test('every relative link and anchor resolves', () {
      final problems = findBrokenLinks(root);
      expect(problems, isEmpty, reason: problems.join('\n'));
    });
  });
}

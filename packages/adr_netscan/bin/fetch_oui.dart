/// Downloads the IEEE MAC registry CSV files into a folder.
///
/// Usage, from `packages/adr_netscan`:
///
/// ```sh
/// dart run adr_netscan:fetch_oui <output-folder> [--mal-only]
/// ```
///
/// See `tools/oui/README.md`.
library;

import 'dart:io';

import 'package:adr_netscan/adr_netscan.dart';

Future<void> main(List<String> args) async {
  final positional = args.where((a) => !a.startsWith('-')).toList();
  final flags = args.where((a) => a.startsWith('-')).toSet();
  if (flags.contains('-h') ||
      flags.contains('--help') ||
      positional.length != 1) {
    stdout.writeln(
      'Usage: dart run adr_netscan:fetch_oui <output-folder> [--mal-only]\n'
      '\n'
      'Downloads the IEEE MA-L, MA-M, MA-S and IAB registry CSV files\n'
      '(oui.csv, mam.csv, oui36.csv, iab.csv) into <output-folder>.\n'
      'Each file is checked and replaces the old one only when complete.\n'
      '  --mal-only   download only oui.csv (MA-L)',
    );
    exitCode = positional.length == 1 ? 0 : 64;
    return;
  }
  final unknown = flags.difference({'--mal-only'});
  if (unknown.isNotEmpty) {
    stderr.writeln('Unknown option: ${unknown.join(', ')}');
    exitCode = 64;
    return;
  }

  final folder = Directory(positional.single);
  final wanted = flags.contains('--mal-only')
      ? {'oui.csv': OuiDownloader.maL}
      : OuiDownloader.registries;
  final downloader = OuiDownloader();
  for (final MapEntry(key: name, value: url) in wanted.entries) {
    final target = '${folder.path}${Platform.pathSeparator}$name';
    stdout.write('Downloading $url ... ');
    try {
      final result = await downloader.download(url, target);
      stdout.writeln(
        '${result.assignments} assignments, ${result.bytes} bytes -> $target',
      );
    } on NetscanException catch (error) {
      stdout.writeln('failed.');
      stderr.writeln(error.message);
      exitCode = 1;
    }
  }
}

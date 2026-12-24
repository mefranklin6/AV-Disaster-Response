import 'dart:io';

import 'package:adr_netscan/adr_netscan.dart';
import 'package:test/test.dart';

import 'support/fakes.dart';

void main() {
  group('OuiDatabase.parseCsv', () {
    test('reads quoted names with commas and skips CID and bad rows', () {
      final rows = OuiDatabase.parseCsv(sampleMaL);
      expect(rows.map((r) => r.prefix), [
        '00005A',
        '0005A6',
        '70B3D5',
        '001122',
      ]);
      expect(rows[1].organization, 'Sample AV Systems, Ltd.');
      expect(rows[1].registry, 'MA-L');
    });

    test('accepts a byte order mark, LF endings and no address column', () {
      const text =
          '\uFEFFRegistry,Assignment,Organization Name\n'
          'MA-L,ABCDEF,Example Displays\n';
      expect(
        OuiDatabase.parseCsv(text).single.organization,
        'Example Displays',
      );
    });

    test('throws FormatException without the IEEE header', () {
      expect(
        () => OuiDatabase.parseCsv('<html>Not found</html>'),
        throwsFormatException,
      );
      expect(
        () => OuiDatabase.parseCsv('a,b,c\nMA-L,00005A,X,Y'),
        throwsFormatException,
      );
    });

    test('hasHeader checks the first line only', () {
      expect(OuiDatabase.hasHeader(sampleMaL), isTrue);
      expect(OuiDatabase.hasHeader('x\n$sampleMaL'), isFalse);
    });
  });

  group('OuiDatabase.lookup', () {
    final db = OuiDatabase.fromCsv([sampleMaL, sampleMaM, sampleMaS]);

    test('finds the MA-L vendor in any MAC format', () {
      expect(db.lookup('00:00:5a:12:34:56'), 'Example Networks Inc.');
      expect(db.lookup('0000.5A12.3456'), 'Example Networks Inc.');
      expect(db.lookup('00-05-A6-00-00-01'), 'Sample AV Systems, Ltd.');
    });

    test('prefers the longest prefix', () {
      // MA-S (9 digits) beats MA-M (7) beats MA-L (6).
      expect(db.lookup('70:B3:D5:A1:20:01'), 'Tiny Projector Co., The');
      expect(db.lookup('70:B3:D5:A9:99:99'), 'Example Sensors Ltd');
      expect(db.match('70:B3:D5:A9:99:99')!.registry, 'MA-M');
    });

    test('does not report the registration authority or Private', () {
      // Under 70B3D5 but outside the loaded MA-M/MA-S blocks.
      expect(db.lookup('70:B3:D5:11:22:33'), isNull);
      expect(
        db.match('70:B3:D5:11:22:33')!.organization,
        'IEEE Registration Authority',
      );
      expect(db.lookup('00:11:22:33:44:55'), isNull);
    });

    test('skips locally administered and invalid addresses', () {
      // 0x02 bit set in the first octet.
      expect(OuiDatabase.isLocallyAdministered('02:00:5A:12:34:56'), isTrue);
      expect(OuiDatabase.isLocallyAdministered('DA:A1:19:00:00:01'), isTrue);
      expect(OuiDatabase.isLocallyAdministered('00:00:5A:12:34:56'), isFalse);
      expect(db.lookup('02:00:5A:12:34:56'), isNull);
      expect(
        db.describe('02:00:5A:12:34:56'),
        OuiDatabase.locallyAdministeredLabel,
      );
      expect(db.lookup('not a mac'), isNull);
      expect(db.lookup(null), isNull);
      expect(db.lookup('12:34:56:78:9A:BC'), isNull);
    });

    test('empty database finds nothing', () {
      expect(OuiDatabase.empty.lookup('00:00:5A:12:34:56'), isNull);
      expect(OuiDatabase.empty.isEmpty, isTrue);
      expect(db.length, 6);
    });
  });

  test(
    'loadFiles parses in a background isolate and skips missing files',
    () async {
      final dir = await Directory.systemTemp.createTemp('adr_oui_');
      addTearDown(() => dir.delete(recursive: true));
      final mal = File('${dir.path}/oui.csv')..writeAsStringSync(sampleMaL);
      final mam = File('${dir.path}/mam.csv')..writeAsStringSync(sampleMaM);
      final db = await OuiDatabase.loadFiles([
        mal.path,
        mam.path,
        '${dir.path}/oui36.csv',
      ]);
      expect(db.lookup('70:B3:D5:A9:99:99'), 'Example Sensors Ltd');
      expect(db.lookup('70:B3:D5:A1:20:01'), 'Example Sensors Ltd');
    },
  );
}

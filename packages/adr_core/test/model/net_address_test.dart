import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

void main() {
  group('MacAddress.normalize', () {
    test('accepts the common notations', () {
      for (final input in [
        'aa:bb:cc:dd:ee:ff',
        'AA-BB-CC-DD-EE-FF',
        'aabb.ccdd.eeff',
        'AABBCCDDEEFF',
        '  aa:BB:cc:DD:ee:FF\n',
      ]) {
        expect(MacAddress.normalize(input), 'AA:BB:CC:DD:EE:FF', reason: input);
      }
    });

    test('rejects malformed input and placeholders', () {
      for (final input in [
        null,
        '',
        'aa:bb:cc:dd:ee',
        'aa:bb-cc:dd:ee:ff',
        'gg:bb:cc:dd:ee:ff',
        'aabb.ccdd.eeff.0011',
        '00:00:00:00:00:00',
        'ff:ff:ff:ff:ff:ff',
      ]) {
        expect(MacAddress.normalize(input), isNull, reason: '$input');
      }
    });

    test('ouiPrefix', () {
      expect(MacAddress.ouiPrefix('aabb.ccdd.eeff'), 'AA:BB:CC');
      expect(MacAddress.ouiPrefix('nope'), isNull);
    });
  });

  group('Hostname.shortName', () {
    test('lower-cases and strips the domain', () {
      expect(
        Hostname.shortName('SCI-124-PROJ1.campus.example.edu.'),
        'sci-124-proj1',
      );
      expect(Hostname.shortName(' Lib-10-DSP '), 'lib-10-dsp');
    });

    test('rejects IP literals, empty and invalid names', () {
      for (final input in [
        null,
        '',
        '   ',
        '10.20.30.40',
        'fe80::1',
        '-bad',
        'has space',
      ]) {
        expect(Hostname.shortName(input), isNull, reason: '$input');
      }
    });
  });

  group('Ipv4', () {
    test('parses and formats', () {
      expect(Ipv4.parse('10.20.30.40'), 0x0A141E28);
      expect(Ipv4.format(0x0A141E28), '10.20.30.40');
      expect(Ipv4.normalize(' 192.168.0.1 '), '192.168.0.1');
      expect(Ipv4.isValid('0.0.0.0'), isTrue);
      expect(Ipv4.isValid('255.255.255.255'), isTrue);
    });

    test('rejects invalid and ambiguous input', () {
      for (final input in [
        null,
        '',
        '10.20.30',
        '10.20.30.256',
        '10.20.30.040',
        '10.20.30.-1',
        '10.20.30.4 5',
        'fe80::1',
        'a.b.c.d',
      ]) {
        expect(Ipv4.isValid(input), isFalse, reason: '$input');
      }
    });
  });

  group('Ipv4Cidr', () {
    test('parses and masks host bits', () {
      final cidr = Ipv4Cidr.tryParse('10.20.30.77/24')!;
      expect(cidr.toString(), '10.20.30.0/24');
      expect(cidr.size, 256);
      expect(cidr.contains('10.20.30.200'), isTrue);
      expect(cidr.contains('10.20.31.1'), isFalse);
      expect(cidr.hosts.length, 254);
      expect(cidr.hosts.first, '10.20.30.1');
      expect(Ipv4Cidr.tryParse('10.0.0.1')!.prefixLength, 32);
      expect(Ipv4Cidr.tryParse('10.0.0.0/31')!.hosts.length, 2);
    });

    test('rejects invalid input', () {
      for (final input in ['10.0.0.0/33', '10.0.0/24', '10.0.0.0/x', '']) {
        expect(Ipv4Cidr.tryParse(input), isNull, reason: input);
      }
    });
  });

  group('DeviceIdentity keys normalize raw values', () {
    test('mac, ip and hostname keys', () {
      final identity = DeviceIdentity(
        sourceId: 's',
        kind: SourceKind.ping,
        nativeId: '10.0.0.5',
        mac: 'aabb.ccdd.eeff',
        ip: '10.0.0.5',
        hostname: 'LIB-10-DSP.campus.example.edu',
      );
      expect(identity.macKey, 'AA:BB:CC:DD:EE:FF');
      expect(identity.ipKey, '10.0.0.5');
      expect(identity.hostnameKey, 'lib-10-dsp');
      expect(identity.key, 's/10.0.0.5');
    });
  });
}

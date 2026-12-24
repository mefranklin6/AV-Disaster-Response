import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

List<String> sortNumbers(List<String> numbers) =>
    (numbers.map(RoomNumber.parse).toList()..sort()).map((n) => n.raw).toList();

void main() {
  group('RoomNumber', () {
    test('sorts numerically, not as text', () {
      expect(sortNumbers(['124', '20', '1001', '3']), [
        '3',
        '20',
        '124',
        '1001',
      ]);
    });

    test(
      'sorts a plain number before its suffixes, suffixes alphabetically',
      () {
        expect(sortNumbers(['124B', '125', '124', '124A']), [
          '124',
          '124A',
          '124B',
          '125',
        ]);
      },
    );

    test('floor-dash-room numbers sort by floor, then room', () {
      expect(sortNumbers(['2-001', '1-120', '1-20', '10-1']), [
        '1-20',
        '1-120',
        '2-001',
        '10-1',
      ]);
    });

    test('letter-prefixed rooms (basement, ground) sort before numbers', () {
      expect(sortNumbers(['101', 'G05', 'B12', 'B2', '005']), [
        'B2',
        'B12',
        'G05',
        '005',
        '101',
      ]);
    });

    test('unparseable text sorts last, in string order', () {
      expect(sortNumbers(['Lobby', '12', 'Atrium', '???', '3A']), [
        '3A',
        '12',
        '???',
        'Atrium',
        'Lobby',
      ]);
    });

    test('exposes prefix, number and suffix', () {
      final b12 = RoomNumber.parse('B12');
      expect(b12.prefix, 'B');
      expect(b12.number, 12);
      expect(b12.suffix, '');

      final a = RoomNumber.parse('124A');
      expect(a.prefix, isNull);
      expect(a.number, 124);
      expect(a.suffix, 'A');

      final floor = RoomNumber.parse('1-120');
      expect(floor.number, 1);
      expect(floor.suffix, '120');

      final lobby = RoomNumber.parse('Lobby');
      expect(lobby.isParsed, isFalse);
      expect(lobby.number, isNull);
    });

    test('equality ignores case and surrounding whitespace', () {
      expect(RoomNumber.parse(' 124a '), RoomNumber.parse('124A'));
      expect(RoomNumber.parse('124a').compareTo(RoomNumber.parse('124A')), 0);
      expect(RoomNumber.parse('G05'), isNot(RoomNumber.parse('G5')));
    });

    test('very long digit runs are treated as unparseable', () {
      expect(RoomNumber.parse('1234567890123').isParsed, isFalse);
    });

    test('Room.compareByNumber orders by building then number', () {
      final rooms = [
        Room(id: '1', buildingId: 'sci', number: '210'),
        Room(id: '2', buildingId: 'art', number: '300'),
        Room(id: '3', buildingId: 'sci', number: '12'),
      ]..sort(Room.compareByNumber);
      expect(rooms.map((r) => r.id), ['2', '3', '1']);
    });
  });
}

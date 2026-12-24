import 'package:adr_core/adr_core.dart';
import 'package:test/test.dart';

import 'dispatch_fixtures.dart';

void main() {
  final a = building('a', 0, 0);
  final b = building('b', 10, 0);
  final c = building('c', 0, 5);
  final nowhere = Building(id: 'x', name: 'No location');

  group('TravelModel', () {
    test('walks the straight line times the detour factor', () {
      final model = TravelModel(const TravelSettings(), [a, b]);
      final meters = a.entrance!.distanceTo(b.entrance!);
      // 0.01 degrees of latitude is about 1,112 m.
      expect(meters, closeTo(1112, 1));
      expect(model.minutesBetween('a', 'b'), closeTo(meters / 60, 1e-9));
      final slower = TravelModel(
        const TravelSettings(walkingSpeedMps: 1.0, detourFactor: 1.5),
        [a, b],
      );
      expect(
        slower.minutesBetween('a', 'b'),
        closeTo(meters * 1.5 / 1.0 / 60, 1e-9),
      );
    });

    test('the same building is zero minutes away', () {
      final model = TravelModel(const TravelSettings(), [a, b]);
      expect(model.minutesBetween('a', 'a'), 0);
      expect(model.minutesFrom(point: shop, fromBuildingId: 'b', to: 'b'), 0);
    });

    test('pair overrides win over the estimate', () {
      final model = TravelModel(
        const TravelSettings(
          pairOverrides: [
            TravelOverride(fromBuildingId: 'a', toBuildingId: 'b', minutes: 3),
            TravelOverride(
              fromBuildingId: 'a',
              toBuildingId: 'c',
              minutes: 20,
              symmetric: false,
            ),
          ],
        ),
        [a, b, c],
      );
      expect(model.minutesBetween('a', 'b'), 3);
      expect(model.minutesBetween('b', 'a'), 3);
      expect(model.minutesBetween('a', 'c'), 20);
      expect(
        model.minutesBetween('c', 'a'),
        closeTo(c.entrance!.distanceTo(a.entrance!) / 60, 1e-9),
      );
    });

    test('measures from a point, or from the current building', () {
      final model = TravelModel(const TravelSettings(), [a, b]);
      expect(
        model.minutesFrom(point: shop, to: 'b'),
        closeTo(shop.distanceTo(b.entrance!) / 60, 1e-9),
      );
      expect(
        model.minutesFrom(point: at(50, 50), fromBuildingId: 'a', to: 'b'),
        model.minutesBetween('a', 'b'),
      );
    });

    test('a building without a location takes the fallback time', () {
      final model = TravelModel(const TravelSettings(), [
        a,
        nowhere,
      ], unknownLocationMinutes: 7);
      expect(model.hasLocation('x'), isFalse);
      expect(model.minutesBetween('a', 'x'), 7);
      expect(model.minutesFromPoint(shop, 'missing'), 7);
      // From an unknown building it measures from the point instead.
      expect(
        model.minutesFrom(point: shop, fromBuildingId: 'x', to: 'a'),
        closeTo(model.minutesFromPoint(shop, 'a'), 1e-9),
      );
    });

    test('rooms in a building are perRoomMinutes apart', () {
      final model = TravelModel(const TravelSettings(perRoomMinutes: 2), []);
      expect(model.inBuildingMinutes(0), 0);
      expect(model.inBuildingMinutes(1), 0);
      expect(model.inBuildingMinutes(4), 6);
    });

    test('walks that cannot be measured take the fallback time', () {
      final stopped = TravelModel(
        const TravelSettings(walkingSpeedMps: 0, perRoomMinutes: -3),
        [a, b],
        unknownLocationMinutes: 7,
      );
      expect(stopped.minutesBetween('a', 'b'), 7);
      expect(stopped.minutesFromPoint(shop, 'a'), 7);
      expect(stopped.inBuildingMinutes(3), 0);

      final model = TravelModel(const TravelSettings(), [a, b]);
      const nowhere = GeoPoint(double.nan, 0);
      expect(model.minutesFromPoint(nowhere, 'a'), 10);
      expect(model.minutesBetweenPoints(shop, const GeoPoint(95, 0)), 10);
    });

    test('negative or non-finite overrides are ignored', () {
      final model = TravelModel(
        const TravelSettings(
          pairOverrides: [
            TravelOverride(fromBuildingId: 'a', toBuildingId: 'b', minutes: -1),
            TravelOverride(
              fromBuildingId: 'a',
              toBuildingId: 'c',
              minutes: double.nan,
            ),
          ],
        ),
        [a, b, c],
      );
      expect(
        model.minutesBetween('a', 'b'),
        closeTo(a.entrance!.distanceTo(b.entrance!) / 60, 1e-9),
      );
      expect(model.minutesBetween('a', 'c').isFinite, isTrue);
    });
  });
}

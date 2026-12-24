import 'dart:convert';

import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/services/osm/overpass_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Map<String, Object?> way(
  int id,
  Map<String, String> tags, {
  List<List<double>> points = const [
    [45.0, -120.0],
    [45.0, -120.001],
    [45.001, -120.001],
    [45.0, -120.0],
  ],
}) => {
  'type': 'way',
  'id': id,
  'tags': tags,
  'geometry': [
    for (final p in points) {'lat': p[0], 'lon': p[1]},
  ],
};

void main() {
  final bounds = GeoBounds(
    south: 45.0,
    west: -120.01,
    north: 45.01,
    east: -120.0,
  );

  test('sends one read-only GET with the query and a User-Agent', () async {
    late http.BaseRequest seen;
    final client = OverpassClient(
      inner: MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode({
            'elements': [
              way(1, {'building': 'university', 'name': 'Science Hall'}),
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final result = await client.fetchBuildings(bounds);
    client.close();

    expect(seen.method, 'GET');
    expect(seen.url.host, 'overpass-api.de');
    expect(seen.url.queryParameters['data'], OverpassClient.queryFor(bounds));
    expect(seen.headers['user-agent'], startsWith('AV-Disaster-Response/'));
    expect(result.buildings.single.name, 'Science Hall');
    expect(result.buildings.single.osmId, 'way/1');
  });

  test('refuses a box larger than the limit before sending', () async {
    var sent = false;
    final client = OverpassClient(
      inner: MockClient((_) async {
        sent = true;
        return http.Response('{}', 200);
      }),
    );
    final huge = GeoBounds(south: 44, west: -121, north: 46, east: -119);
    expect(huge.problem, isNotNull);
    await expectLater(client.fetchBuildings(huge), throwsArgumentError);
    expect(sent, isFalse);
    client.close();
  });

  test('parses names, acronyms, aliases and skips what it cannot use', () {
    final result = OsmBuildingParser.parse({
      'elements': [
        way(1, {
          'building': 'yes',
          'name': 'Science Hall',
          'ref': 'SCI',
          'alt_name': 'Sciences; Old Science',
        }),
        way(2, {'building': 'yes', 'name': 'Science Hall'}),
        way(3, {'building': 'yes'}),
        way(4, {'building': 'yes', 'name': 'Shed'}, points: const []),
        {
          'type': 'relation',
          'id': 5,
          'tags': {
            'building': 'yes',
            'type': 'multipolygon',
            'name': 'Library',
          },
          'members': [
            {
              'type': 'way',
              'role': 'outer',
              'geometry': [
                {'lat': 45.002, 'lon': -120.0},
                {'lat': 45.002, 'lon': -120.002},
                {'lat': 45.004, 'lon': -120.002},
                {'lat': 45.002, 'lon': -120.0},
              ],
            },
          ],
        },
      ],
    });

    expect(result.skippedUnnamed, 1);
    expect(result.skippedNoOutline, 1);
    final byOsm = {for (final b in result.buildings) b.osmId: b};
    expect(byOsm.keys, unorderedEquals(['way/1', 'way/2', 'relation/5']));
    expect(byOsm['way/1']!.acronym, 'SCI');
    expect(
      byOsm['way/1']!.aliases,
      containsAll(<String>['Sciences', 'Old Science']),
    );
    expect(byOsm['way/1']!.id, isNot(byOsm['way/2']!.id));
    expect(byOsm['relation/5']!.outline, hasLength(4));
    expect(byOsm['relation/5']!.outline.first, const GeoPoint(45.002, -120.0));
  });
}

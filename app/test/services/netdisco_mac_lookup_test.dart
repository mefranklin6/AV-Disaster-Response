// NetdiscoMacLookup: NetDisco as a sweep's MAC lookup, and how the app
// finds the NetDisco source to use.

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:adr_sources/adr_sources.dart' show NetdiscoOptions;
import 'package:av_disaster_response/data/memory_store.dart';
import 'package:av_disaster_response/secrets/secret_store.dart';
import 'package:av_disaster_response/services/config_service.dart';
import 'package:av_disaster_response/services/monitor_service.dart';
import 'package:av_disaster_response/services/netdisco_enricher.dart';
import 'package:av_disaster_response/services/source_registry.dart';
import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fakes.dart';
import 'netdisco_enricher_test.dart' show FakeNetdisco, IpOnlySource;

SourceConfig _netdisco({bool enabled = true}) => SourceConfig(
  id: 'nd',
  kind: SourceKind.netdisco,
  label: 'Campus NetDisco',
  baseUrl: Uri.parse('https://netdisco.tallowmere.example'),
  enabled: enabled,
);

void main() {
  group('lookup', () {
    test('maps the identities to MAC addresses by IP', () async {
      final asked = <List<String>>[];
      final lookup = NetdiscoMacLookup(({
        Iterable<String> ips = const [],
        Iterable<String> macs = const [],
      }) async {
        asked.add(ips.toList());
        return [
          DeviceIdentity(
            sourceId: 'nd',
            kind: SourceKind.netdisco,
            nativeId: 'aa',
            ip: '10.9.0.1',
            mac: 'aa-bb-cc-00-00-01',
          ),
          // Not asked about: left out.
          DeviceIdentity(
            sourceId: 'nd',
            kind: SourceKind.netdisco,
            nativeId: 'bb',
            ip: '10.9.9.9',
            mac: 'aa:bb:cc:00:00:09',
          ),
          // No MAC: left out.
          DeviceIdentity(
            sourceId: 'nd',
            kind: SourceKind.netdisco,
            nativeId: 'cc',
            ip: '10.9.0.2',
          ),
        ];
      });
      expect(lookup.name, 'NetDisco');
      expect(lookup.batchSize, NetdiscoOptions.maxLookupItems);
      expect(await lookup.lookup(['10.9.0.1', '10.9.0.2']), {
        '10.9.0.1': 'AA:BB:CC:00:00:01',
      });
      expect(asked, [
        ['10.9.0.1', '10.9.0.2'],
      ]);
    });

    test('failures become plain messages without source details', () async {
      Future<String> message(Object error) async {
        final lookup = NetdiscoMacLookup(
          ({
            Iterable<String> ips = const [],
            Iterable<String> macs = const [],
          }) async => throw error,
          name: 'Campus NetDisco',
        );
        try {
          await lookup.lookup(['10.9.0.1']);
        } on NetscanException catch (e) {
          return e.message;
        }
        fail('no error');
      }

      expect(
        await message(SourceAuthException('401 from /api/v1/search/node')),
        'Campus NetDisco refused the sign-in.',
      );
      expect(
        await message(SourceUnreachableException('host netdisco down')),
        'Campus NetDisco could not be reached.',
      );
      expect(
        await message(StateError('closed')),
        'Campus NetDisco could not be reached.',
      );
    });
  });

  group('finding the NetDisco source', () {
    void withMonitor(
      List<SourceConfig> sources,
      void Function(MonitorService monitor, ConfigService config) body,
    ) {
      fakeAsync((async) {
        final clock = async.getClock(DateTime(2026, 12, 24, 10));
        final store = MemoryLocalStore();
        final config = ConfigService(store);
        config.save(testCampus(sources: sources), force: true);
        async.flushMicrotasks();
        final monitor = MonitorService(
          store: store,
          registry: SourceRegistry(
            secrets: MemorySecretStore(),
            deviceFactories: {
              SourceKind.gve: (_, _) => IpOnlySource(clock.now),
              SourceKind.netdisco: (_, _) => FakeNetdisco(),
            },
          ),
          config: config,
          clock: clock,
        );
        monitor.start();
        async.elapse(const Duration(seconds: 1));
        body(monitor, config);
        monitor.dispose();
        async.flushMicrotasks();
      });
    }

    test('uses the enabled NetDisco source, named by its label', () {
      withMonitor([gveConfig(), _netdisco()], (monitor, config) {
        final lookup = NetdiscoMacLookup.of(monitor, config.current);
        expect(lookup, isNotNull);
        expect(lookup!.name, 'Campus NetDisco');
        expect(netdiscoLookupIn(monitor)!.id, 'nd');
      });
    });

    test('none when NetDisco is not set up or turned off', () {
      withMonitor([gveConfig()], (monitor, config) {
        expect(NetdiscoMacLookup.of(monitor, config.current), isNull);
      });
      withMonitor([gveConfig(), _netdisco(enabled: false)], (monitor, config) {
        expect(NetdiscoMacLookup.of(monitor, config.current), isNull);
      });
    });

    test('none when NetDisco refused the sign-in', () {
      withMonitor([_netdisco()], (monitor, config) {
        expect(
          netdiscoLookupIn(
            monitor,
            health: {
              'nd': SourceHealth(
                sourceId: 'nd',
                status: SourceStatus.authFailed,
              ),
            },
          ),
          isNull,
        );
      });
    });
  });
}

import 'package:meta/meta.dart';

import '../model/device.dart';
import '../model/incident.dart';
import '../model/net_address.dart';
import '../model/settings/detection_settings.dart';
import '../model/source.dart';
import 'detection_result.dart';
import 'fact_text.dart';

/// Tuning for the subnet and model hints. The building hints use
/// [DetectionSettings].
@immutable
final class PatternHintSettings {
  /// Creates hint settings.
  const PatternHintSettings({
    this.majorityShare = 0.5,
    this.minGroupDevices = 3,
    this.maxNamesListed = 5,
  });

  /// "Most" means a share strictly above this (0 to 1).
  final double majorityShare;

  /// The fewest offline devices that make a subnet or model hint.
  final int minGroupDevices;

  /// How many building names a hint lists before `and N more`.
  final int maxNamesListed;
}

/// Per-building device counts for one poll.
@immutable
final class BuildingCounts {
  /// Creates counts.
  const BuildingCounts({
    required this.buildingId,
    required this.total,
    required this.offline,
  });

  /// The building.
  final String buildingId;

  /// Non-retired devices in the building, whatever their state.
  final int total;

  /// Of those, how many are offline.
  final int offline;

  /// [offline] as a percentage of [total].
  double get percent => total == 0 ? 0 : offline * 100 / total;
}

/// Finds factual patterns in a set of offline devices.
///
/// Every hint is a fact the commander can check ("12 of 14 devices in
/// Science Hall are offline"), never a cause.
final class PatternHintFinder {
  /// Creates a finder.
  const PatternHintFinder({
    this.detection = const DetectionSettings(),
    this.settings = const PatternHintSettings(),
  });

  /// Thresholds shared with the detection rules.
  final DetectionSettings detection;

  /// Thresholds for subnet and model hints.
  final PatternHintSettings settings;

  /// Every hint for [affected] (offline device IDs) in [input] at [now]:
  /// building, multi-building, subnet, model and firmware hints first, then
  /// source-down hints.
  List<PatternHint> find(
    DetectionInput input,
    Set<String> affected,
    DateTime now,
  ) => [
    ...buildingWide(input, affected),
    ?multiBuilding(input, affected),
    ?subnet(input, affected),
    ...modelAndFirmware(input, affected),
    ...sourceDown(input, now),
  ];

  /// Device counts for every building with at least one non-retired device,
  /// sorted by building ID.
  static List<BuildingCounts> countBuildings(DetectionInput input) {
    final total = <String, int>{};
    final offline = <String, int>{};
    for (final device in input.devices.values) {
      if (device.retired) continue;
      final building = input.buildingOf(device);
      if (building == null) continue;
      total.update(building, (n) => n + 1, ifAbsent: () => 1);
      if (input.stateOf(device.id) == DeviceState.offline) {
        offline.update(building, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    final ids = total.keys.toList()..sort();
    return [
      for (final id in ids)
        BuildingCounts(
          buildingId: id,
          total: total[id]!,
          offline: offline[id] ?? 0,
        ),
    ];
  }

  /// Whether [counts] meets the building-share rule.
  bool overBuildingThreshold(BuildingCounts counts) =>
      counts.total >= detection.buildingMinDevices &&
      counts.offline > 0 &&
      counts.offline * 100 >= detection.buildingOfflinePercent * counts.total;

  /// One hint per building over the building-share threshold, most offline
  /// first.
  ///
  /// When [affected] is given, only buildings holding at least one of those
  /// devices are included, so a building that has been mostly offline for
  /// a long time is not offered as a pattern of an unrelated incident.
  List<PatternHint> buildingWide(
    DetectionInput input, [
    Set<String>? affected,
  ]) {
    final relevant = affected == null
        ? null
        : {
            for (final id in affected)
              if (input.devices[id] case final device?)
                ?input.buildingOf(device),
          };
    final over =
        countBuildings(input)
            .where(
              (c) =>
                  overBuildingThreshold(c) &&
                  (relevant == null || relevant.contains(c.buildingId)),
            )
            .toList()
          ..sort((a, b) {
            final byOffline = b.offline.compareTo(a.offline);
            return byOffline != 0
                ? byOffline
                : a.buildingId.compareTo(b.buildingId);
          });
    return [
      for (final c in over)
        PatternHint(
          kind: PatternKind.buildingWide,
          facts: {
            'buildingId': c.buildingId,
            'buildingName': input.buildingName(c.buildingId),
            'offline': c.offline,
            'total': c.total,
          },
          text:
              '${c.offline} of ${countOf(c.total, 'device')} in '
              '${input.buildingName(c.buildingId)} '
              '${c.offline == 1 ? 'is' : 'are'} offline.',
        ),
    ];
  }

  /// A hint when [affected] spans at least `minBuildings` buildings.
  PatternHint? multiBuilding(DetectionInput input, Set<String> affected) {
    final perBuilding = <String, int>{};
    for (final id in affected) {
      final device = input.devices[id];
      final building = device == null ? null : input.buildingOf(device);
      if (building == null) continue;
      perBuilding.update(building, (n) => n + 1, ifAbsent: () => 1);
    }
    if (perBuilding.length < detection.minBuildings || perBuilding.length < 2) {
      return null;
    }
    final ids = perBuilding.keys.toList()
      ..sort((a, b) {
        final byCount = perBuilding[b]!.compareTo(perBuilding[a]!);
        return byCount != 0 ? byCount : a.compareTo(b);
      });
    final names = [for (final id in ids) input.buildingName(id)];
    return PatternHint(
      kind: PatternKind.multiBuilding,
      facts: {
        'buildingCount': ids.length,
        'buildingIds': ids,
        'offline': affected.length,
      },
      text:
          'Offline devices are in ${ids.length} buildings: '
          '${joinNames(names, max: settings.maxNamesListed)}.',
    );
  }

  static Set<int> _subnetsOf(Device device) => {
    for (final ip in device.ips)
      if (Ipv4.parse(ip) case final value?) value & 0xFFFFFF00,
  };

  bool _isMost(int part, int whole) =>
      whole > 0 && part > settings.majorityShare * whole;

  /// A hint when most of [affected] (with a known address) share one /24
  /// and most tracked devices on that /24 are offline.
  PatternHint? subnet(DetectionInput input, Set<String> affected) {
    final affectedPerSubnet = <int, int>{};
    var withAddress = 0;
    for (final id in affected) {
      final device = input.devices[id];
      if (device == null) continue;
      final subnets = _subnetsOf(device);
      if (subnets.isEmpty) continue;
      withAddress++;
      for (final s in subnets) {
        affectedPerSubnet.update(s, (n) => n + 1, ifAbsent: () => 1);
      }
    }
    if (affectedPerSubnet.isEmpty) return null;
    final best = affectedPerSubnet.keys.reduce((a, b) {
      final byCount = affectedPerSubnet[b]!.compareTo(affectedPerSubnet[a]!);
      if (byCount != 0) return byCount < 0 ? a : b;
      return a < b ? a : b;
    });
    final count = affectedPerSubnet[best]!;
    if (count < settings.minGroupDevices || !_isMost(count, withAddress)) {
      return null;
    }
    var tracked = 0;
    var offline = 0;
    for (final device in input.devices.values) {
      if (device.retired || !_subnetsOf(device).contains(best)) continue;
      tracked++;
      if (input.stateOf(device.id) == DeviceState.offline) offline++;
    }
    if (!_isMost(offline, tracked)) return null;
    final cidr = '${Ipv4.format(best)}/24';
    return PatternHint(
      kind: PatternKind.subnet,
      facts: {
        'subnet': cidr,
        'affectedOnSubnet': count,
        'affectedWithAddress': withAddress,
        'offlineOnSubnet': offline,
        'trackedOnSubnet': tracked,
      },
      text:
          '$count of the ${countOf(withAddress, 'offline device')} with a '
          'known address are on $cidr, where $offline of '
          '${countOf(tracked, 'tracked device')} '
          '${offline == 1 ? 'is' : 'are'} offline.',
    );
  }

  static String? _clean(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  /// The model and firmware of [device], taken from its identities in
  /// source-ID order so the choice is stable.
  static ({String? model, String? firmware}) modelOf(Device device) {
    final identities = [...device.identities]
      ..sort((a, b) => a.sourceId.compareTo(b.sourceId));
    String? model;
    String? firmware;
    for (final identity in identities) {
      model ??= _clean(identity.model);
      firmware ??= _clean(identity.firmware);
    }
    return (model: model, firmware: firmware);
  }

  /// Hints when offline devices of one model, or one model and firmware,
  /// span two or more buildings and are most of that model's (or model and
  /// firmware's) tracked devices. A model hint is left out when a firmware
  /// hint already covers every offline device of that model.
  List<PatternHint> modelAndFirmware(
    DetectionInput input,
    Set<String> affected,
  ) {
    final trackedByModel = <String, int>{};
    final trackedByFirmware = <(String, String), int>{};
    final displayModel = <String, String>{};
    for (final device in input.devices.values) {
      if (device.retired) continue;
      final (:model, :firmware) = modelOf(device);
      if (model == null) continue;
      final m = model.toUpperCase();
      displayModel.putIfAbsent(m, () => model);
      trackedByModel.update(m, (n) => n + 1, ifAbsent: () => 1);
      if (firmware != null) {
        trackedByFirmware.update(
          (m, firmware),
          (n) => n + 1,
          ifAbsent: () => 1,
        );
      }
    }

    final offlineByModel = <String, List<Device>>{};
    final offlineByFirmware = <(String, String), List<Device>>{};
    for (final id in affected) {
      final device = input.devices[id];
      if (device == null || device.retired) continue;
      final (:model, :firmware) = modelOf(device);
      if (model == null) continue;
      final m = model.toUpperCase();
      (offlineByModel[m] ??= []).add(device);
      if (firmware != null) {
        (offlineByFirmware[(m, firmware)] ??= []).add(device);
      }
    }

    Set<String> buildingsOf(List<Device> devices) => {
      for (final d in devices) ?input.buildingOf(d),
    };

    final hints = <PatternHint>[];
    final coveredModels = <String>{};
    final firmwareKeys = offlineByFirmware.keys.toList()
      ..sort((a, b) {
        final byModel = a.$1.compareTo(b.$1);
        return byModel != 0 ? byModel : a.$2.compareTo(b.$2);
      });
    for (final key in firmwareKeys) {
      final devices = offlineByFirmware[key]!;
      final buildings = buildingsOf(devices);
      final tracked = trackedByFirmware[key] ?? 0;
      if (devices.length < settings.minGroupDevices ||
          buildings.length < 2 ||
          !_isMost(devices.length, tracked)) {
        continue;
      }
      final model = displayModel[key.$1]!;
      if (devices.length == offlineByModel[key.$1]!.length) {
        coveredModels.add(key.$1);
      }
      hints.add(
        PatternHint(
          kind: PatternKind.sameFirmware,
          facts: {
            'model': model,
            'firmware': key.$2,
            'offline': devices.length,
            'tracked': tracked,
            'buildingCount': buildings.length,
          },
          text:
              '${countOf(devices.length, 'offline device')} in '
              '${buildings.length} buildings share model $model and firmware '
              '${key.$2}; ${devices.length} of the '
              '${countOf(tracked, 'tracked device')} with that model and '
              'firmware are offline.',
        ),
      );
    }

    final modelKeys = offlineByModel.keys.toList()..sort();
    for (final m in modelKeys) {
      if (coveredModels.contains(m)) continue;
      final devices = offlineByModel[m]!;
      final buildings = buildingsOf(devices);
      final tracked = trackedByModel[m] ?? 0;
      if (devices.length < settings.minGroupDevices ||
          buildings.length < 2 ||
          !_isMost(devices.length, tracked)) {
        continue;
      }
      final model = displayModel[m]!;
      hints.add(
        PatternHint(
          kind: PatternKind.sameModel,
          facts: {
            'model': model,
            'offline': devices.length,
            'tracked': tracked,
            'buildingCount': buildings.length,
          },
          text:
              '${countOf(devices.length, 'offline device')} in '
              '${buildings.length} buildings are model $model; '
              '${devices.length} of the ${countOf(tracked, 'tracked device')} '
              'of that model are offline.',
        ),
      );
    }
    return hints;
  }

  /// One hint per enabled source whose last poll is not usable
  /// (unreachable, sign-in rejected or misconfigured), in source-ID order.
  ///
  /// A source that has not run yet, or is turned off, is not down. [now]
  /// decides whether times are worded as today's.
  List<PatternHint> sourceDown(DetectionInput input, DateTime now) {
    final down = [
      for (final health in input.sourceHealth)
        if (_isDown(health.status) &&
            (input.sources[health.sourceId]?.enabled ?? true))
          health,
    ]..sort((a, b) => a.sourceId.compareTo(b.sourceId));
    return [for (final health in down) _sourceDownHint(input, health, now)];
  }

  static bool _isDown(SourceStatus status) => switch (status) {
    SourceStatus.unreachable ||
    SourceStatus.authFailed ||
    SourceStatus.misconfigured => true,
    _ => false,
  };

  PatternHint _sourceDownHint(
    DetectionInput input,
    SourceHealth health,
    DateTime now,
  ) {
    final label = input.sources[health.sourceId]?.label ?? health.sourceId;
    var unknown = 0;
    for (final device in input.devices.values) {
      if (device.retired || !device.sourceIds.contains(health.sourceId)) {
        continue;
      }
      if (input.stateOf(device.id) == DeviceState.unknown) unknown++;
    }
    final last = health.lastSuccess;
    final lastText = last == null ? null : clockText(last, now);
    final String sentence = switch (health.status) {
      SourceStatus.authFailed =>
        lastText == null
            ? '$label did not accept the sign-in and has not returned data '
                  'yet.'
            : '$label did not accept the sign-in; its last data is from '
                  '$lastText.',
      SourceStatus.misconfigured =>
        lastText == null
            ? '$label settings could not be used and it has not returned '
                  'data yet.'
            : '$label settings could not be used; its last data is from '
                  '$lastText.',
      _ =>
        lastText == null
            ? '$label has not returned data yet.'
            : '$label has not answered since $lastText.',
    };
    final unknownText = unknown == 0
        ? ''
        : ' ${countOf(unknown, 'device')} it reports '
              '${unknown == 1 ? 'shows' : 'show'} as Unknown.';
    return PatternHint(
      kind: PatternKind.sourceDown,
      facts: {
        'sourceId': health.sourceId,
        'sourceLabel': label,
        'status': health.status.name,
        'lastSuccess': ?last?.toUtc().toIso8601String(),
        'unknownDevices': unknown,
      },
      text: '$sentence$unknownText',
    );
  }
}

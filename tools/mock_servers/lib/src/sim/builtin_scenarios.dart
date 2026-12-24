import '../campus/fake_campus.dart';
import '../campus/models.dart';
import 'device_selector.dart';
import 'scenario.dart';

/// Building that loses power in `building-power`.
const buildingPowerTarget = 'SCI';

/// Buildings that go dark at +2 min in `partial-campus`.
const partialCampusFirstWave = {'ENG', 'QRY', 'HOLT'};

/// Building whose subnet drops at +5 min in `partial-campus`.
const partialCampusSubnetBuilding = 'TAMK';

/// Buildings that go dark in `staged-recovery`.
const stagedRecoveryBuildings = {'LIB', 'SU'};

/// Number of devices that toggle in `flapping`.
const flappingDeviceCount = 4;

/// The scenarios every simulation offers, in display order.
///
/// Timings are offsets from the moment the scenario is selected.
List<Scenario> builtInScenarios(FakeCampus campus) {
  final tamarackSubnet = campus
      .buildingByCode(partialCampusSubnetBuilding)!
      .subnet;
  return [
    const Scenario(
      name: 'healthy',
      description:
          'A normal day. Only the few devices that are always down are '
          'offline, and every source answers.',
      steps: [],
    ),
    const Scenario(
      name: 'building-power',
      description:
          'One building ($buildingPowerTarget) loses power at +2 min and '
          'stays dark.',
      steps: [
        SetDevices.offline(
          Duration(minutes: 2),
          DeviceSelector(buildings: {buildingPowerTarget}),
        ),
      ],
    ),
    Scenario(
      name: 'partial-campus',
      description:
          'Three buildings drop at +2 min, then a fourth building\'s subnet '
          '($tamarackSubnet) drops at +5 min.',
      steps: [
        const SetDevices.offline(
          Duration(minutes: 2),
          DeviceSelector(buildings: partialCampusFirstWave),
        ),
        SetDevices.offline(
          const Duration(minutes: 5),
          DeviceSelector(subnets: {tamarackSubnet}),
        ),
      ],
    ),
    const Scenario(
      name: 'firmware-brick',
      description:
          'Every ${FakeCampus.brickModel} on firmware '
          '${FakeCampus.brickFirmware}, across campus, goes offline at +2 min.',
      steps: [
        SetDevices.offline(
          Duration(minutes: 2),
          DeviceSelector(
            models: {FakeCampus.brickModel},
            firmware: {FakeCampus.brickFirmware},
          ),
        ),
      ],
    ),
    const Scenario(
      name: 'source-down',
      description:
          'The GVE server fails while every device is fine: HTTP 503 from '
          '+1 min, hanging requests from +10 min, back at +25 min.',
      steps: [
        SetSource(
          Duration(minutes: 1),
          CampusSource.gve,
          SourceStatus.unavailable,
        ),
        SetSource(
          Duration(minutes: 10),
          CampusSource.gve,
          SourceStatus.timeout,
        ),
        SetSource(Duration(minutes: 25), CampusSource.gve, SourceStatus.up),
      ],
    ),
    const Scenario(
      name: 'flapping',
      description:
          '$flappingDeviceCount devices across campus toggle every 90 s from '
          '+1 min for 30 min, then settle online.',
      steps: [
        Flap(
          Duration(minutes: 1),
          DeviceSelector(sample: flappingDeviceCount),
          period: Duration(seconds: 90),
          duration: Duration(minutes: 30),
        ),
      ],
    ),
    const Scenario(
      name: 'staged-recovery',
      description:
          'Two buildings go dark at +1 min. From +6 min their devices return '
          'one by one over 20 min; about 10% need a hands-on visit.',
      steps: [
        SetDevices.offline(
          Duration(minutes: 1),
          DeviceSelector(buildings: stagedRecoveryBuildings),
        ),
        GradualRecovery(
          Duration(minutes: 6),
          DeviceSelector(buildings: stagedRecoveryBuildings),
          over: Duration(minutes: 20),
          stayDownFraction: 0.1,
        ),
      ],
    ),
  ];
}

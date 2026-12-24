/// Naming conventions for the fictional campus.
///
/// Each building picks one style per source, so the same room shows up as
/// `SCI 124` in GVE, `Science Hall - 124` in the schedule and `SCI-124-PROJ1`
/// in a hostname. The variety is deliberate: it exercises the app's room and
/// building matching pipeline.
library;

import 'models.dart';

/// How GVE spells a room.
enum GveRoomStyle {
  /// `SCI 124`
  codeSpaceNumber,

  /// `Science-124`
  shortNameDashNumber,

  /// `SCI124`
  codeNumber,

  /// `Science Hall 124`
  fullNameSpaceNumber,
}

/// How a device hostname is formed.
enum HostnameStyle {
  /// `SCI-124-PROJ1`
  upperDashed,

  /// `sci124-proj1`
  lowerCompact,

  /// `SCI124-PROJ-1`
  upperIndexDashed,
}

/// How schedule exports (Astra, CSV, ICS) print a room location.
enum ScheduleLocationStyle {
  /// `Science Hall - 124`
  fullNameDashNumber,

  /// `SCI 0124` (numbers zero-padded to four characters)
  codePadded,

  /// `Science Hall Room 124`
  fullNameRoomNumber,

  /// `SCI-124`
  codeDashNumber,
}

/// How AV-System-Metrics names a room's client.
enum AvsmClientStyle {
  /// The control processor's hostname, for example `SCI-124-CP1`.
  hostname,

  /// `Science_Hall_124`
  underscoredName,
}

/// The naming styles one building uses across sources.
final class BuildingNaming {
  /// Creates a set of styles.
  const BuildingNaming({
    required this.gve,
    required this.hostname,
    required this.schedule,
    required this.avsm,
    required this.shortName,
  });

  /// GVE room style.
  final GveRoomStyle gve;

  /// Hostname style.
  final HostnameStyle hostname;

  /// Schedule location style.
  final ScheduleLocationStyle schedule;

  /// AVSM client style.
  final AvsmClientStyle avsm;

  /// Short name used by [GveRoomStyle.shortNameDashNumber], for example
  /// `Science`.
  final String shortName;

  /// GVE's name for room [number] of [b].
  String gveRoomName(Building b, String number) {
    final code = b.codeFor(CampusSource.gve);
    return switch (gve) {
      GveRoomStyle.codeSpaceNumber => '$code $number',
      GveRoomStyle.shortNameDashNumber => '$shortName-$number',
      GveRoomStyle.codeNumber => '$code$number',
      GveRoomStyle.fullNameSpaceNumber => '${b.name} $number',
    };
  }

  /// Schedule export location for room [number] of [b].
  String scheduleLocation(Building b, String number) {
    final code = b.codeFor(CampusSource.astra);
    return switch (schedule) {
      ScheduleLocationStyle.fullNameDashNumber => '${b.name} - $number',
      ScheduleLocationStyle.codePadded => '$code ${number.padLeft(4, '0')}',
      ScheduleLocationStyle.fullNameRoomNumber => '${b.name} Room $number',
      ScheduleLocationStyle.codeDashNumber => '$code-$number',
    };
  }

  /// Hostname for device [index] with [role] in room [number] of [b].
  String deviceHostname(Building b, String number, DeviceRole role, int index) {
    final code = b.hostnameCode;
    return switch (hostname) {
      HostnameStyle.upperDashed => '$code-$number-${role.hostTag}$index',
      HostnameStyle.lowerCompact =>
        '$code$number-${role.hostTag}$index'.toLowerCase(),
      HostnameStyle.upperIndexDashed => '$code$number-${role.hostTag}-$index',
    };
  }

  /// AVSM client name for room [number] of [b], given the control
  /// processor's [cpHostname].
  String avsmClientName(Building b, String number, String cpHostname) =>
      switch (avsm) {
        AvsmClientStyle.hostname => cpHostname,
        AvsmClientStyle.underscoredName =>
          '${b.name.replaceAll(' ', '_')}_$number',
      };
}

/// Human label for a device role, as GVE would display it.
String roleLabel(DeviceRole role) => switch (role) {
  DeviceRole.controlProcessor => 'Control Processor',
  DeviceRole.projector => 'Projector',
  DeviceRole.display => 'Display',
  DeviceRole.switcher => 'Switcher',
  DeviceRole.dsp => 'DSP',
  DeviceRole.touchPanel => 'Touch Panel',
};

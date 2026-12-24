import 'package:adr_core/adr_core.dart';
import 'package:meta/meta.dart';

/// The non-secret settings of a GVE source, read from
/// [SourceConfig.options].
///
/// The password is not here: it comes from the secure storage entry named by
/// [SourceConfig.secretRef].
@immutable
final class GveOptions {
  /// Creates options. [deviceTypes] and [ignoreRooms] are normalized.
  GveOptions({
    required this.username,
    Iterable<String> deviceTypes = const [],
    Iterable<String> ignoreRooms = const [],
    this.includeControllers = true,
    this.lookupModels = true,
  }) : deviceTypes = Set.unmodifiable(
         deviceTypes.map(_normalizeType).where((t) => t.isNotEmpty),
       ),
       ignoreRooms = Set.unmodifiable(
         ignoreRooms.map(normalizeRoomName).where((r) => r.isNotEmpty),
       );

  /// Reads the options of [config].
  ///
  /// Throws [SourceConfigException] when the user name is missing or an
  /// option has the wrong type.
  factory GveOptions.fromConfig(SourceConfig config) {
    final options = config.options;
    Never bad(String message) =>
        throw SourceConfigException(message, sourceId: config.id);

    final username = options[usernameOption];
    if (username is! String || username.trim().isEmpty) {
      bad('Enter the GVE user name.');
    }
    List<String> stringList(String key) => switch (options[key]) {
      null => const [],
      String() && final s => s.split(','),
      List() && final l => [
        for (final item in l)
          if (item is String) item else bad('"$key" must be a list of text.'),
      ],
      _ => bad('"$key" must be a list of text.'),
    };
    bool flag(String key, bool fallback) => switch (options[key]) {
      null => fallback,
      bool() && final b => b,
      _ => bad('"$key" must be true or false.'),
    };
    return GveOptions(
      username: username.trim(),
      deviceTypes: stringList(deviceTypesOption),
      ignoreRooms: stringList(ignoreRoomsOption),
      includeControllers: flag(includeControllersOption, true),
      lookupModels: flag(lookupModelsOption, true),
    );
  }

  /// Option key: the GVE user name (not secret).
  static const String usernameOption = 'username';

  /// Option key: GVE `DeviceType` values to include, such as
  /// `Video_Projector`; a list of strings or one comma-separated string.
  /// Empty includes every type. This is the old GVE_Tools `Device_Types`.
  static const String deviceTypesOption = 'deviceTypes';

  /// Option key: GVE room names to leave out, compared after
  /// [normalizeRoomName]. This is the old GVE_Tools `Ignore_Rooms`.
  static const String ignoreRoomsOption = 'ignoreRooms';

  /// Option key: whether controllers are reported as devices (default
  /// true). Controllers are always read, because their state decides
  /// whether their devices can be observed.
  static const String includeControllersOption = 'includeControllers';

  /// Option key: whether device model and manufacturer names are looked up
  /// (default true). The lookups are observed in a third-party client but
  /// not confirmed; turn them off if the server does not offer them.
  static const String lookupModelsOption = 'lookupModels';

  /// The GVE account name used to sign in.
  final String username;

  /// Device types to include, upper-cased and trimmed; empty means all.
  final Set<String> deviceTypes;

  /// Room names to leave out, normalized by [normalizeRoomName].
  final Set<String> ignoreRooms;

  /// Whether controllers are reported as devices.
  final bool includeControllers;

  /// Whether model and manufacturer lookups are made.
  final bool lookupModels;

  /// Whether a device of GVE type [type] is included.
  bool includesDeviceType(String? type) =>
      deviceTypes.isEmpty ||
      (type != null && deviceTypes.contains(_normalizeType(type)));

  /// Whether the room called [roomName] is ignored.
  bool ignoresRoom(String? roomName) =>
      roomName != null && ignoreRooms.contains(normalizeRoomName(roomName));

  /// Upper-cases [name] and removes whitespace, hyphens and underscores, so
  /// `SCI 101`, `sci-101` and `SCI101` compare equal.
  static String normalizeRoomName(String name) =>
      name.toUpperCase().replaceAll(RegExp(r'[\s\-_]'), '');

  static String _normalizeType(String type) => type.trim().toUpperCase();

  @override
  bool operator ==(Object other) =>
      other is GveOptions &&
      other.username == username &&
      other.deviceTypes.length == deviceTypes.length &&
      other.deviceTypes.containsAll(deviceTypes) &&
      other.ignoreRooms.length == ignoreRooms.length &&
      other.ignoreRooms.containsAll(ignoreRooms) &&
      other.includeControllers == includeControllers &&
      other.lookupModels == lookupModels;

  @override
  int get hashCode => Object.hash(
    username,
    Object.hashAllUnordered(deviceTypes),
    Object.hashAllUnordered(ignoreRooms),
    includeControllers,
    lookupModels,
  );

  @override
  String toString() =>
      'GveOptions(types: ${deviceTypes.length}, ignored rooms: '
      '${ignoreRooms.length}, controllers: $includeControllers)';
}

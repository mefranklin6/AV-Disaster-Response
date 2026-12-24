/// Looks up the MAC address of a host on the PC's own subnet.
///
/// MAC addresses are only visible for hosts on a directly attached subnet;
/// callers check `LocalNetwork.isOnLink` first. Routed hosts get their MAC
/// from NetDisco instead.
abstract interface class MacResolver {
  /// The MAC address of [ip] in `MacAddress.normalize` form, or `null` when
  /// it cannot be found. Never throws for unreachable or off-subnet hosts.
  Future<String?> resolve(String ip);

  /// Releases worker isolates. The resolver is unusable afterwards.
  Future<void> close();
}

/// A [MacResolver] that never finds anything, for platforms without one.
final class NoMacResolver implements MacResolver {
  /// Creates the resolver.
  const NoMacResolver();

  @override
  Future<String?> resolve(String ip) async => null;

  @override
  Future<void> close() async {}
}

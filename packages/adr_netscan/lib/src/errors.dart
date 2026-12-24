import 'package:adr_core/adr_core.dart';

/// A failure in the local scanning machinery, such as ICMP being
/// unavailable on this PC, or a sweep that was refused.
///
/// [message] is plain language, safe to show and log. It is passed through
/// [Redaction.redactText] as defence in depth, although scanning never
/// handles secrets.
class NetscanException implements Exception {
  /// Creates the exception.
  NetscanException(String message) : message = Redaction.redactText(message);

  /// Plain-language description.
  final String message;

  @override
  String toString() => 'NetscanException: $message';
}

/// A sweep was refused before any packet was sent, because a subnet is
/// invalid or larger than the limit the user has confirmed.
final class SweepRefusedException extends NetscanException {
  /// Creates the exception.
  SweepRefusedException(super.message, {this.needsConfirmation = false});

  /// Whether the sweep would run if the user confirmed a large sweep (see
  /// `SweepOptions.allowLargeSubnets`).
  final bool needsConfirmation;

  @override
  String toString() => 'SweepRefusedException: $message';
}

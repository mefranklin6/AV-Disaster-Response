import '../model/redaction.dart';
import '../model/source.dart';

/// A failure talking to a data source.
///
/// [message] is safe to show and log: it is passed through
/// [Redaction.redactText], and adapters must build it from the method, host
/// and path only, never from headers, bodies or query strings.
sealed class SourceException implements Exception {
  /// Creates the exception; [message] is redacted before it is stored.
  SourceException(String message, {this.sourceId})
    : message = Redaction.redactText(message);

  /// Plain-language description, free of secrets.
  final String message;

  /// The source involved, when known.
  final String? sourceId;

  /// The health status this failure maps to.
  SourceStatus get status;

  /// Short type name for [toString].
  String get _name;

  /// A health record describing this failure.
  SourceHealth toHealth(
    String sourceId, {
    required DateTime attemptedAt,
    DateTime? lastSuccess,
  }) => SourceHealth(
    sourceId: sourceId,
    status: status,
    lastAttempt: attemptedAt,
    lastSuccess: lastSuccess,
    message: message,
  );

  @override
  String toString() => '$_name: $message';
}

/// The source could not be reached: DNS, connection, TLS, timeout or a 5xx
/// response. Its devices become Unknown, never Offline.
final class SourceUnreachableException extends SourceException {
  /// Creates the exception.
  SourceUnreachableException(super.message, {super.sourceId});

  @override
  SourceStatus get status => SourceStatus.unreachable;

  @override
  String get _name => 'SourceUnreachableException';
}

/// The source rejected the credentials (HTTP 401 or 403, or a failed
/// login).
final class SourceAuthException extends SourceException {
  /// Creates the exception.
  SourceAuthException(super.message, {super.sourceId});

  @override
  SourceStatus get status => SourceStatus.authFailed;

  @override
  String get _name => 'SourceAuthException';
}

/// The source answered with something the adapter cannot read: bad JSON,
/// a missing field or an unexpected status.
final class SourceProtocolException extends SourceException {
  /// Creates the exception.
  SourceProtocolException(super.message, {super.sourceId});

  @override
  SourceStatus get status => SourceStatus.degraded;

  @override
  String get _name => 'SourceProtocolException';
}

/// The source is set up wrongly, such as a plain `http://` address or a
/// missing secret.
final class SourceConfigException extends SourceException {
  /// Creates the exception.
  SourceConfigException(super.message, {super.sourceId});

  @override
  SourceStatus get status => SourceStatus.misconfigured;

  @override
  String get _name => 'SourceConfigException';
}

/// An adapter tried to send a request that could change state on a vendor
/// system. The request was blocked before it left the PC.
///
/// This is always a bug in the adapter: v1 is strictly read-only.
final class ReadOnlyViolation extends SourceException {
  /// Creates the exception for a blocked [method] to [path].
  ReadOnlyViolation(this.method, this.path, {super.sourceId})
    : super('Blocked $method $path: this app only reads from sources.');

  /// The blocked HTTP method.
  final String method;

  /// The path of the blocked request, without query string.
  final String path;

  @override
  SourceStatus get status => SourceStatus.misconfigured;

  @override
  String get _name => 'ReadOnlyViolation';
}

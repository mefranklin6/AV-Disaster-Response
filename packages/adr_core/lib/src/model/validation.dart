import 'package:meta/meta.dart';

/// One problem found while validating settings or configuration.
///
/// [path] names the field in JSON dot notation, for example
/// `settings.detection.minNewOffline`, so the UI can point at it.
@immutable
final class ValidationIssue {
  /// Creates an issue for the field at [path].
  const ValidationIssue(this.path, this.message);

  /// Dot-separated path of the offending field.
  final String path;

  /// Plain-language description of the problem, safe to show to the user.
  final String message;

  /// Returns a copy with [prefix] prepended to [path].
  ValidationIssue under(String prefix) =>
      ValidationIssue(path.isEmpty ? prefix : '$prefix.$path', message);

  @override
  bool operator ==(Object other) =>
      other is ValidationIssue &&
      other.path == path &&
      other.message == message;

  @override
  int get hashCode => Object.hash(path, message);

  @override
  String toString() => '$path: $message';
}

/// Small helpers for building lists of [ValidationIssue]s.
extension ValidationChecks on List<ValidationIssue> {
  /// Adds an issue at [path] unless [ok] is true.
  void check(bool ok, String path, String message) {
    if (!ok) add(ValidationIssue(path, message));
  }

  /// Adds every issue in [issues], each prefixed with [prefix].
  void addAllUnder(String prefix, Iterable<ValidationIssue> issues) =>
      addAll(issues.map((issue) => issue.under(prefix)));
}

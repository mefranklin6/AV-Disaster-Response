import 'package:flutter/foundation.dart';

import '../../data/store_errors.dart';
import '../../state/app_services.dart';

/// Why the app could not open.
enum StartupProblem {
  /// Another copy of the app holds the local data.
  alreadyRunning,

  /// The local data file is not encrypted, or encryption is unavailable.
  notEncrypted,

  /// The key for the local data is missing from Windows secure storage.
  keyMissing,

  /// The saved key does not open the local data.
  keyMismatch,

  /// The local data is from a newer version of the app.
  newerVersion,

  /// The local data could not be opened for another reason.
  openFailed,

  /// Demo mode could not reach the mock servers.
  demoUnavailable,

  /// The demo address on the command line is not on this computer.
  demoUrlNotLocal,

  /// "Delete local data" could not remove everything.
  deleteIncomplete,

  /// Anything else.
  unexpected,
}

/// A start-up failure in plain words, with safe next steps.
///
/// Nothing here shows a key, a secret or a file's contents:
/// [detail] is only ever a `LocalStoreException.message` (plain language by
/// contract) or text written here.
@immutable
final class StartupFailure {
  /// Creates a failure.
  const StartupFailure(
    this.problem, {
    this.detail,
    this.notDeleted = const [],
    this.demoUrl,
  });

  /// Classifies [error] from opening the app.
  factory StartupFailure.from(Object error, {Uri? demoUrl}) => switch (error) {
    AppAlreadyRunningException() => const StartupFailure(
      StartupProblem.alreadyRunning,
    ),
    StoreNotEncryptedException(:final message) => StartupFailure(
      StartupProblem.notEncrypted,
      detail: message,
    ),
    StoreKeyMissingException(:final message) => StartupFailure(
      StartupProblem.keyMissing,
      detail: message,
    ),
    StoreKeyMismatchException(:final message) => StartupFailure(
      StartupProblem.keyMismatch,
      detail: message,
    ),
    StoreVersionException(:final message) => StartupFailure(
      StartupProblem.newerVersion,
      detail: message,
    ),
    StoreOpenException(:final message) => StartupFailure(
      StartupProblem.openFailed,
      detail: message,
    ),
    DemoServersUnavailableException() => StartupFailure(
      StartupProblem.demoUnavailable,
      demoUrl: demoUrl,
    ),
    // DemoMode.checkBaseUrl refuses anything but loopback.
    ArgumentError(name: 'baseUrl') when demoUrl != null => StartupFailure(
      StartupProblem.demoUrlNotLocal,
      demoUrl: demoUrl,
    ),
    _ => const StartupFailure(StartupProblem.unexpected),
  };

  /// What went wrong.
  final StartupProblem problem;

  /// A plain-language detail from the local data layer, or null.
  final String? detail;

  /// What "Delete local data" could not remove.
  final List<String> notDeleted;

  /// Where demo mode looked for the mock servers.
  final Uri? demoUrl;

  /// The command that starts the mock servers, from the repository root.
  static const String mockServersCommand =
      'cd tools/mock_servers; dart run mock_servers';

  /// The page heading.
  String get title => switch (problem) {
    StartupProblem.alreadyRunning => 'The app is already running',
    StartupProblem.notEncrypted => 'The local data is not encrypted',
    StartupProblem.keyMissing => 'The key for the local data is missing',
    StartupProblem.keyMismatch => 'The local data cannot be unlocked',
    StartupProblem.newerVersion => 'The local data is from a newer version',
    StartupProblem.openFailed => 'The local data could not be opened',
    StartupProblem.demoUnavailable => 'Demo mode needs the mock servers',
    StartupProblem.demoUrlNotLocal => 'Demo mode only uses this computer',
    StartupProblem.deleteIncomplete => 'Some local data was not deleted',
    StartupProblem.unexpected => 'The app could not start',
  };

  /// What happened, in one or two sentences.
  String get explanation => switch (problem) {
    StartupProblem.alreadyRunning =>
      'Another copy of AV Disaster Response is open on this computer. Only '
          'one copy can use the local data at a time.',
    StartupProblem.notEncrypted =>
      'The app keeps its data in an encrypted file. The file it found is '
          'not encrypted, or encryption is not available, so the app did not '
          'open it.',
    StartupProblem.keyMissing =>
      'The local data file exists, but its key is not in Windows secure '
          'storage for this Windows user. Without the key the data cannot be '
          'read.',
    StartupProblem.keyMismatch =>
      'The key in Windows secure storage does not open the local data file. '
          'The file may be damaged, or it was made with a different key.',
    StartupProblem.newerVersion =>
      'The local data was saved by a newer version of the app. This version '
          'cannot read it and has not changed it.',
    StartupProblem.openFailed =>
      'The app could not open its local data file. Nothing was changed.',
    StartupProblem.demoUnavailable =>
      'Demo mode reads a fake campus from the mock servers on this computer'
          '${demoUrl == null ? '' : ' at $demoUrl'}. They did not answer.',
    StartupProblem.demoUrlNotLocal =>
      'Demo mode reads its fake campus only from mock servers on this '
          'computer. The address given${demoUrl == null ? '' : ', $demoUrl,'} '
          'is not on this computer, so the app did not connect to it.',
    StartupProblem.deleteIncomplete =>
      'The app could not remove everything. Some files may be in use.',
    StartupProblem.unexpected =>
      'Something went wrong while opening the app. Nothing was deleted.',
  };

  /// Safe next steps, in order.
  List<String> get steps => switch (problem) {
    StartupProblem.alreadyRunning => const [
      'Open the other copy from its icon in the Windows notification area '
          '(next to the clock).',
      'If you closed it a moment ago, wait a few seconds and choose Try '
          'again.',
    ],
    StartupProblem.notEncrypted => const [
      'Choose Try again. If this keeps happening, reinstall the app.',
      'If the data is not needed, delete local data and start over.',
    ],
    StartupProblem.keyMissing => const [
      'If you set up the app as a different Windows user, sign in as that '
          'user.',
      'Otherwise the data cannot be recovered. Delete local data and start '
          'over, then import a configuration backup if you have one.',
    ],
    StartupProblem.keyMismatch => const [
      'Choose Try again once.',
      'If it still fails, delete local data and start over, then import a '
          'configuration backup if you have one.',
    ],
    StartupProblem.newerVersion => const [
      'Install the newer version of the app.',
      'Or delete local data and start over with this version.',
    ],
    StartupProblem.openFailed => const [
      'Choose Try again.',
      'If it keeps failing, restart Windows and open the app again.',
      'As a last resort, delete local data and start over.',
    ],
    StartupProblem.demoUnavailable => const [
      'Open a terminal in the AV-Disaster-Response repository folder.',
      'Run: $mockServersCommand',
      'When it prints the mock servers\' address, choose Try again.',
    ],
    StartupProblem.demoUrlNotLocal => const [
      'Start the app with --demo alone to use http://127.0.0.1:8700, or '
          'with --demo-url=http://127.0.0.1:<port>.',
      'Or choose Open without demo mode.',
    ],
    StartupProblem.deleteIncomplete => const [
      'Close other programs that may use the files, then choose Delete '
          'local data again.',
      'Or restart Windows and try again.',
    ],
    StartupProblem.unexpected => const [
      'Choose Try again.',
      'If it keeps failing, restart Windows and open the app again.',
    ],
  };

  /// Whether "Delete local data and start over" is offered.
  bool get offersDelete => switch (problem) {
    StartupProblem.notEncrypted ||
    StartupProblem.keyMissing ||
    StartupProblem.keyMismatch ||
    StartupProblem.newerVersion ||
    StartupProblem.openFailed ||
    StartupProblem.deleteIncomplete => true,
    _ => false,
  };
}

/// Demo mode could not read the campus from the mock servers.
final class DemoServersUnavailableException implements Exception {
  /// Creates the exception.
  const DemoServersUnavailableException();

  @override
  String toString() => 'The mock servers did not answer.';
}

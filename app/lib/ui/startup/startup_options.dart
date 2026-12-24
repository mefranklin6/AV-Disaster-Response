import 'package:flutter/foundation.dart';

import '../../state/demo_mode.dart';

/// What the app was asked to do on its command line.
///
/// * `--demo` opens demo mode against the mock servers on this computer.
/// * `--demo-url=http://127.0.0.1:8701` uses another loopback address for
///   them (implies `--demo`). Anything that is not loopback is refused by
///   demo mode itself.
///
/// Unknown arguments are ignored, so Windows and the Flutter tool can pass
/// their own.
@immutable
final class StartupOptions {
  /// Creates options.
  StartupOptions({this.demo = false, Uri? demoUrl})
    : demoUrl = demoUrl ?? DemoMode.defaultBaseUrl;

  /// Reads [args].
  factory StartupOptions.parse(List<String> args) {
    var demo = false;
    Uri? url;
    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--demo') {
        demo = true;
      } else if (arg.startsWith('--demo-url=')) {
        demo = true;
        url = Uri.tryParse(arg.substring('--demo-url='.length));
      } else if (arg == '--demo-url' && i + 1 < args.length) {
        demo = true;
        url = Uri.tryParse(args[++i]);
      }
    }
    return StartupOptions(demo: demo, demoUrl: url);
  }

  /// Whether to start in demo mode.
  final bool demo;

  /// Where the mock servers listen.
  final Uri demoUrl;
}

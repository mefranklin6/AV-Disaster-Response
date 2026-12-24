import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../widgets/announcer.dart';
import '../widgets/heading.dart';

/// The words of the [ShutDownPanel], also spoken when it appears.
const String shutDownMessage =
    'Local data was deleted. Restart the app to set it up again.';

/// Covers the whole window after "Delete all local data" until the app
/// restarts or quits: the services and the database are closed, so every
/// page would show old data or fail.
///
/// It shows an icon and [shutDownMessage], with Restart (when [onRestart]
/// is set) and Quit. When it appears, and whenever its route is on top
/// again (such as after a dialog closes), keyboard focus moves to its
/// heading (WCAG 2.4.3); the message is spoken once (WCAG 4.1.3).
class ShutDownPanel extends StatefulWidget {
  /// Creates the panel.
  const ShutDownPanel({super.key, this.onRestart, required this.onQuit});

  /// Starts the app again; no Restart button when null.
  final Future<void> Function()? onRestart;

  /// Quits the app.
  final Future<void> Function() onQuit;

  @override
  State<ShutDownPanel> createState() => _ShutDownPanelState();
}

class _ShutDownPanelState extends State<ShutDownPanel> {
  final FocusNode _heading = FocusNode(debugLabel: 'shut down heading');
  bool _announced = false;
  bool _working = false;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Depends on whether the route is on top, so this runs again when a
    // dialog above it closes.
    if (ModalRoute.of(context)?.isCurrent ?? true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
        final focused = FocusManager.instance.primaryFocus;
        if (focused == null || !_insidePanel(focused)) {
          _heading.requestFocus();
        }
        if (!_announced) {
          _announced = true;
          Announcer.announceNow(context, shutDownMessage);
        }
      });
    }
  }

  bool _insidePanel(FocusNode node) {
    final ctx = node.context;
    if (ctx == null || !ctx.mounted) return false;
    return ctx.findAncestorStateOfType<_ShutDownPanelState>() == this;
  }

  @override
  void dispose() {
    _heading.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action, String failed) async {
    if (_working) return;
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await action();
    } on Object {
      if (!mounted) return;
      setState(() => _error = failed);
      Announcer.announceNow(context, failed);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final restart = widget.onRestart;
    return Material(
      color: cs.surface,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ExcludeSemantics(
                            child: Icon(
                              Icons.delete_forever_outlined,
                              color: cs.onSurface,
                              size: 32,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Heading(
                              'Local data was deleted',
                              focusNode: _heading,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      const Text('Restart the app to set it up again.'),
                      if (_error case final error?) ...[
                        const SizedBox(height: 12),
                        Text(error, style: TextStyle(color: cs.error)),
                      ],
                      const SizedBox(height: 24),
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          if (restart != null)
                            FilledButton.icon(
                              onPressed: _working
                                  ? null
                                  : () => unawaited(
                                      _run(
                                        restart,
                                        'The app could not restart. Quit it '
                                        'and start it again.',
                                      ),
                                    ),
                              icon: const Icon(Icons.restart_alt),
                              label: const Text('Restart'),
                            ),
                          OutlinedButton.icon(
                            onPressed: _working
                                ? null
                                : () => unawaited(
                                    _run(
                                      widget.onQuit,
                                      'The app could not quit. Close the '
                                      'window, or end it in Task Manager.',
                                    ),
                                  ),
                            icon: const Icon(Icons.power_settings_new),
                            label: const Text('Quit'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

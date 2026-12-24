import 'package:material_ui/material_ui.dart';

import '../shell/window_caption.dart';
import '../theme/motion.dart';
import '../widgets/confirm_dialog.dart';
import '../widgets/copy_button.dart';
import '../widgets/heading.dart';
import '../widgets/screen_body.dart';
import '../widgets/status_chip.dart';
import 'startup_controller.dart';
import 'startup_failure.dart';

/// What the window shows while the app opens, or why it could not.
///
/// * Opening: a level 1 heading, "Opening the app", and a progress
///   indicator (a still icon when motion is reduced).
/// * Failed: the problem as the level 1 heading, what happened, numbered
///   next steps, and buttons for the safe actions: Try again, Delete local
///   data and start over (after a confirmation), Open without demo mode,
///   Copy command.
class StartupScreen extends StatelessWidget {
  /// Creates the screen for [controller].
  const StartupScreen({super.key, required this.controller});

  /// The start-up state.
  final StartupController controller;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final failure = controller.failure;
        final Widget body;
        final String page;
        if (controller.phase == StartupPhase.failed && failure != null) {
          page = failure.title;
          body = _FailureBody(controller: controller, failure: failure);
        } else {
          page = 'Opening the app';
          body = _OpeningBody(demo: controller.demoMode);
        }
        return PageTitle(
          page: page,
          child: Scaffold(body: SafeArea(child: body)),
        );
      },
    );
  }
}

class _OpeningBody extends StatelessWidget {
  const _OpeningBody({required this.demo});

  final bool demo;

  @override
  Widget build(BuildContext context) {
    final reduced = Motion.isReduced(context);
    final what = demo
        ? 'Connecting to the mock servers on this computer.'
        : 'Opening the encrypted local data.';
    return ScreenBody(
      title: 'Opening the app',
      maxWidth: 720,
      children: [
        Semantics(
          container: true,
          label: what,
          child: ExcludeSemantics(
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 32,
                  child: reduced
                      ? const Icon(Icons.hourglass_top, size: 32)
                      : const CircularProgressIndicator(),
                ),
                const SizedBox(width: 16),
                Expanded(child: Text(what)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _FailureBody extends StatelessWidget {
  const _FailureBody({required this.controller, required this.failure});

  final StartupController controller;
  final StartupFailure failure;

  Future<void> _confirmDelete(BuildContext context) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete local data?',
      message:
          'This deletes every incident, setting, baseline and saved source '
          'password on this computer, and the key for the local data. It '
          'cannot be undone. The app then starts over with setup.',
      confirmLabel: 'Delete local data',
      destructive: true,
    );
    if (ok) await controller.deleteLocalDataAndStartOver();
  }

  @override
  Widget build(BuildContext context) {
    final detail = failure.detail;
    final steps = failure.steps;
    final demoProblem =
        failure.problem == StartupProblem.demoUnavailable ||
        failure.problem == StartupProblem.demoUrlNotLocal;
    return ScreenBody(
      title: failure.title,
      maxWidth: 820,
      children: [
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: StatusChip(
            label: demoProblem ? 'Not connected' : 'Not opened',
            icon: Icons.error_outline,
            tone: Tone.alert,
          ),
        ),
        const SizedBox(height: 12),
        Text(failure.explanation),
        if (detail != null && detail.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(detail),
        ],
        if (failure.notDeleted.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text('Not deleted: ${failure.notDeleted.join(', ')}.'),
        ],
        const SizedBox(height: 24),
        const Heading('What you can do', level: 2),
        const SizedBox(height: 8),
        for (final (i, step) in steps.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 28, child: Text('${i + 1}.')),
                Expanded(child: Text(step)),
              ],
            ),
          ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            // The same address would be refused again.
            if (failure.problem != StartupProblem.demoUrlNotLocal)
              FilledButton.icon(
                onPressed: controller.retry,
                icon: const Icon(Icons.refresh),
                label: const Text('Try again'),
              ),
            if (failure.problem == StartupProblem.demoUnavailable)
              const CopyToClipboardButton(
                text: StartupFailure.mockServersCommand,
                label: 'Copy command',
              ),
            if (demoProblem)
              OutlinedButton.icon(
                onPressed: controller.switchToReal,
                icon: const Icon(Icons.arrow_back),
                label: const Text('Open without demo mode'),
              ),
            if (failure.offersDelete && controller.deleteLocalData != null)
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: () => _confirmDelete(context),
                icon: const Icon(Icons.delete_forever_outlined),
                label: const Text('Delete local data and start over'),
              ),
          ],
        ),
      ],
    );
  }
}

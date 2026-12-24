import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_services.dart';
import '../../../state/setup_state.dart';
import '../../../state/status_state.dart';
import '../../shell/destinations.dart';
import '../../startup/startup_controller.dart';
import '../../widgets/announcer.dart';
import '../../widgets/heading.dart';
import '../../widgets/status_chip.dart';
import 'setup_map_kit.dart';
import 'wizard_defaults.dart';
import 'steps/buildings_step.dart';
import 'steps/campus_step.dart';
import 'steps/csv_mapping.dart';
import 'steps/finish_step.dart';
import 'steps/network_step.dart';
import 'steps/rooms_step.dart';
import 'steps/source_form.dart';
import 'steps/sources_step.dart';
import 'steps/welcome_step.dart';
import 'steps/wizard_step.dart';
import 'wizard_common.dart';

export 'setup_map_kit.dart';
export 'steps/csv_mapping.dart' show FileBytesReader;
export 'steps/source_form.dart' show ScheduleFilePicker;

/// The steps of the setup wizard, in order.
enum SetupStep {
  /// What the app does; demo mode or a real campus.
  welcome('Welcome'),

  /// Campus name, area and shop.
  campus('Campus'),

  /// Buildings from OpenStreetMap and by hand.
  buildings('Buildings'),

  /// Data sources.
  sources('Data sources'),

  /// Rooms proposed by matching.
  rooms('Rooms'),

  /// The optional network baseline.
  network('Network baseline'),

  /// Summary and start.
  finish('Finish');

  const SetupStep(this.title);

  /// The step's name.
  final String title;

  /// Whether the step can be skipped.
  bool get skippable => switch (this) {
    buildings || sources || rooms || network => true,
    _ => false,
  };
}

/// The first-run setup wizard, also opened from Settings.
///
/// It walks through seven steps with Back and Next, saving as it goes
/// through [SetupState] and the other state objects: welcome, campus,
/// buildings, data sources, rooms, network baseline and finish. The
/// current step is announced by moving focus to its heading.
class SetupWizardScreen extends StatefulWidget {
  /// Creates the wizard.
  const SetupWizardScreen({
    super.key,
    this.onClose,
    this.onTryDemo,
    this.onOpenDestination,
    this.mapKit,
    this.pickScheduleFile,
    this.readScheduleFile,
    this.initialStep = SetupStep.welcome,
  });

  /// Leaves the wizard. Without it, the wizard pops its route.
  final VoidCallback? onClose;

  /// Restarts the app in demo mode. Defaults to the nearest
  /// [StartupController]'s `switchToDemo`; with neither, the "Try demo
  /// mode" button is hidden. It is hidden in demo mode too, where the app
  /// passes null.
  final VoidCallback? onTryDemo;

  /// Leaves the wizard for a shell destination, such as Rooms & devices.
  /// Without it, the wizard selects the destination in the nearest
  /// [ShellNavigation] and pops its route.
  final ValueChanged<AppDestination>? onOpenDestination;

  /// The map widgets. Defaults to the nearest [SetupMapKitScope], then the
  /// shared map widgets.
  final SetupMapKit? mapKit;

  /// Chooses a schedule file. Defaults to the Windows file dialog.
  final ScheduleFilePicker? pickScheduleFile;

  /// Reads a schedule file for the preview. Defaults to reading from disk.
  final FileBytesReader? readScheduleFile;

  /// The step shown first.
  final SetupStep initialStep;

  @override
  State<SetupWizardScreen> createState() => _SetupWizardScreenState();
}

class _SetupWizardScreenState extends State<SetupWizardScreen> {
  late SetupStep _step = widget.initialStep;
  final Set<SetupStep> _skipped = {};
  final Set<SetupStep> _visited = {};
  final SetupSession _session = SetupSession();
  final FocusNode _stepHeading = FocusNode(debugLabel: 'setup step heading');
  final _campusKey = GlobalKey<CampusStepState>();
  final _buildingsKey = GlobalKey<BuildingsStepState>();
  final _sourcesKey = GlobalKey<SourcesStepState>();
  bool _moving = false;
  String? _moveError;

  @override
  void initState() {
    super.initState();
    _visited.add(_step);
  }

  @override
  void dispose() {
    _stepHeading.dispose();
    super.dispose();
  }

  WizardStepState? get _current => switch (_step) {
    SetupStep.campus => _campusKey.currentState,
    SetupStep.buildings => _buildingsKey.currentState,
    SetupStep.sources => _sourcesKey.currentState,
    _ => null,
  };

  Future<void> _goTo(SetupStep target, {bool skip = false}) async {
    if (_moving || target == _step) return;
    _moving = true;
    try {
      final current = _current;
      // Going back keeps valid edits without checking. Skipping still
      // keeps building edits; a half-filled source form is dropped.
      final back = target.index < _step.index;
      bool ok;
      try {
        ok = skip
            ? (_step == SetupStep.buildings
                  ? await current!.leave(check: false)
                  : true)
            : await current?.leave(check: !back) ?? true;
      } on Object {
        // Saving failed (such as a full disk). The edits stay on screen.
        if (!mounted) return;
        const error =
            'This step could not be saved. Your changes are still here; '
            'try again.';
        setState(() => _moveError = error);
        Announcer.announceNow(context, error);
        return;
      }
      if (!ok || !mounted) return;
      setState(() {
        _moveError = null;
        if (skip) _skipped.add(_step);
        if (!skip) _skipped.remove(_step);
        _step = target;
        _visited.add(target);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _stepHeading.requestFocus();
      });
    } finally {
      _moving = false;
    }
  }

  SetupStep? get _next => _step.index + 1 < SetupStep.values.length
      ? SetupStep.values[_step.index + 1]
      : null;

  SetupStep? get _previous =>
      _step.index > 0 ? SetupStep.values[_step.index - 1] : null;

  /// Saves the current step's valid edits without checks, as going back
  /// does. A half-filled source form is dropped.
  Future<void> _saveForClose() async {
    try {
      switch (_step) {
        case SetupStep.campus:
          await _campusKey.currentState?.leave(check: false);
        case SetupStep.buildings:
          await _buildingsKey.currentState?.leave(check: false);
        default:
          break;
      }
    } on Object {
      // Closing still closes; the step shows what was saved next time.
    }
  }

  Future<void> _close() async {
    await _saveForClose();
    if (!mounted) return;
    final onClose = widget.onClose;
    if (onClose != null) {
      onClose();
    } else {
      await Navigator.of(context).maybePop();
    }
  }

  Future<void> _open(AppDestination destination) async {
    final ok = await _current?.leave() ?? true;
    if (!ok || !mounted) return;
    final open = widget.onOpenDestination;
    if (open != null) {
      open(destination);
    } else {
      context.read<ShellNavigation?>()?.go(destination);
      await Navigator.of(context).maybePop(destination);
    }
  }

  VoidCallback? _startupDemo() {
    final startup = context.read<StartupController?>();
    // Already in demo mode: nothing to switch to.
    if (startup == null || startup.demoMode) return null;
    return () => unawaited(startup.switchToDemo());
  }

  Future<void> _startMonitoring() async {
    final status = context.read<StatusState>();
    if (status.monitoringPaused) status.resumeMonitoring();
    unawaited(status.refresh().catchError((Object _) {}));
    await _close();
  }

  bool _done(SetupStep step, SetupState setup) {
    final config = setup.config;
    return switch (step) {
      SetupStep.welcome => _visited.length > 1 || config.isConfigured,
      SetupStep.campus => config.campus != null,
      SetupStep.buildings => config.buildings.isNotEmpty,
      SetupStep.sources => config.sources.isNotEmpty,
      SetupStep.rooms => config.rooms.isNotEmpty,
      SetupStep.network => config.baselines.isNotEmpty,
      SetupStep.finish => false,
    };
  }

  StatusSpec _stateOf(SetupStep step, SetupState setup) {
    if (_done(step, setup)) {
      return const StatusSpec('Done', Icons.task_alt, Tone.good);
    }
    if (_skipped.contains(step)) {
      return const StatusSpec('Skipped', Icons.redo, Tone.neutral);
    }
    return const StatusSpec(
      'Not done',
      Icons.radio_button_unchecked,
      Tone.neutral,
    );
  }

  Widget _stepBody(SetupMapKit kit, bool demoMode) => switch (_step) {
    SetupStep.welcome => WelcomeStep(
      onSetUp: () => _goTo(SetupStep.campus),
      onTryDemo: widget.onTryDemo ?? _startupDemo(),
      demoMode: demoMode,
    ),
    SetupStep.campus => CampusStep(
      key: _campusKey,
      session: _session,
      kit: kit,
    ),
    SetupStep.buildings => BuildingsStep(
      key: _buildingsKey,
      session: _session,
      kit: kit,
      onGoToCampus: () => _goTo(SetupStep.campus),
    ),
    SetupStep.sources => SourcesStep(
      key: _sourcesKey,
      pickFile: widget.pickScheduleFile ?? pickScheduleFileWithDialog,
      readFile: widget.readScheduleFile,
    ),
    SetupStep.rooms => RoomsStep(
      onOpenRooms: () => _open(AppDestination.rooms),
    ),
    SetupStep.network => NetworkStep(
      onOpenNetwork: () => _open(AppDestination.network),
    ),
    SetupStep.finish => const FinishStep(),
  };

  @override
  Widget build(BuildContext context) {
    final setup = context.watch<SetupState>();
    final demoMode =
        (context.read<AppServices?>()?.demoMode ?? false) ||
        (context.read<StartupController?>()?.demoMode ?? false);
    final kit =
        widget.mapKit ??
        SetupMapKitScope.maybeOf(context) ??
        standardSetupMapKit;
    final total = SetupStep.values.length;
    final number = _step.index + 1;
    final cs = Theme.of(context).colorScheme;

    final content = Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 960),
        // A plain scroll view, not a lazy list, so every heading and
        // field of the step is always in the semantics tree.
        child: SingleChildScrollView(
          key: ValueKey(_step),
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  const Heading('Setup'),
                  OutlinedButton.icon(
                    onPressed: _close,
                    icon: const Icon(Icons.close),
                    label: const Text('Close setup'),
                  ),
                ],
              ),
              smallGap,
              Text('Step $number of $total: ${_step.title}'),
              smallGap,
              ExcludeSemantics(
                child: LinearProgressIndicator(value: number / total),
              ),
              gap,
              Heading(_step.title, level: 2, focusNode: _stepHeading),
              if (_step.skippable) ...[
                const SizedBox(height: 4),
                const Text('You can skip this step and come back later.'),
              ],
              gap,
              _stepBody(kit, demoMode),
            ],
          ),
        ),
      ),
    );

    return Title(
      title: pageTitle('Setup'),
      color: cs.primary,
      child: Scaffold(
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final scale = MediaQuery.textScalerOf(context).scale(1);
              final twoPane =
                  constraints.maxWidth >= 1000 * math.max(1.0, scale);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: twoPane
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(
                                width: 280,
                                child: _StepList(
                                  current: _step,
                                  stateOf: (s) => _stateOf(s, setup),
                                  onSelected: _goTo,
                                ),
                              ),
                              VerticalDivider(
                                width: 1,
                                color: cs.outlineVariant,
                              ),
                              Expanded(child: content),
                            ],
                          )
                        : content,
                  ),
                  Divider(height: 1, color: cs.outlineVariant),
                  if (_moveError case final error?)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                      child: Text(error, style: TextStyle(color: cs.error)),
                    ),
                  _ButtonBar(
                    step: _step,
                    canStart: setup.config.isConfigured,
                    onBack: _previous == null ? null : () => _goTo(_previous!),
                    onSkip: _step.skippable && _next != null
                        ? () => _goTo(_next!, skip: true)
                        : null,
                    onNext: _next == null ? null : () => _goTo(_next!),
                    onStart: _startMonitoring,
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _StepList extends StatelessWidget {
  const _StepList({
    required this.current,
    required this.stateOf,
    required this.onSelected,
  });

  final SetupStep current;
  final StatusSpec Function(SetupStep) stateOf;
  final ValueChanged<SetupStep> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16),
            child: Heading('Steps', level: 2),
          ),
          const SizedBox(height: 8),
          for (final step in SetupStep.values)
            Semantics(
              selected: step == current,
              child: ListTile(
                selected: step == current,
                onTap: () => onSelected(step),
                title: Text(
                  '${step.index + 1}. ${step.title}'
                  '${step == current ? ' (current step)' : ''}',
                ),
                subtitle: Align(
                  alignment: Alignment.centerLeft,
                  child: StatusChip.spec(stateOf(step)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ButtonBar extends StatelessWidget {
  const _ButtonBar({
    required this.step,
    required this.canStart,
    required this.onBack,
    required this.onSkip,
    required this.onNext,
    required this.onStart,
  });

  final SetupStep step;
  final bool canStart;
  final VoidCallback? onBack;
  final VoidCallback? onSkip;
  final VoidCallback? onNext;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final last = step == SetupStep.finish;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          OutlinedButton.icon(
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back),
            label: const Text('Back'),
          ),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              if (onSkip != null)
                TextButton(
                  onPressed: onSkip,
                  child: const Text('Skip this step'),
                ),
              if (last)
                FilledButton.icon(
                  onPressed: canStart ? onStart : null,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Start monitoring'),
                )
              else
                FilledButton.icon(
                  onPressed: onNext,
                  icon: const Icon(Icons.arrow_forward),
                  label: const Text('Next'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

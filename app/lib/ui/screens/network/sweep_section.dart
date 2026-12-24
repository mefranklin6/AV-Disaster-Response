import 'dart:async';

import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../services/scan_service.dart';
import '../../../state/app_config_state.dart';
import '../../../state/scan_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/heading.dart';
import '../../widgets/section_card.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import 'network_format.dart';

/// Sweep settings, Start and Cancel, progress and the hosts found.
///
/// The rate and concurrency are saved on this computer as they are
/// changed, and come back the next time the page opens. The hosts found
/// say which MAC addresses came from NetDisco rather than this computer's
/// ARP table.
///
/// Progress is announced through the [Announcer] at most every
/// [progressInterval] while a sweep runs, and the result once when it ends.
class SweepSection extends StatefulWidget {
  /// Creates the section. Sweeps start only when [acknowledged].
  const SweepSection({
    super.key,
    required this.acknowledged,
    this.progressInterval = const Duration(seconds: 10),
  });

  /// Whether network-team sign-off is confirmed.
  final bool acknowledged;

  /// The shortest time between two progress announcements.
  final Duration progressInterval;

  /// The default and largest echo requests per second.
  static const int defaultRate = ScanService.defaultSweepRate,
      maxRate = ScanService.maxSweepRate;

  /// The default and largest number of pings in flight.
  static const int defaultConcurrency = ScanService.defaultSweepConcurrency,
      maxConcurrency = ScanService.maxSweepConcurrency;

  /// The note shown when the sweep settings could not be saved.
  static const String settingsNotSaved =
      'The sweep settings could not be saved on this computer. They still '
      'apply to sweeps started now.';

  @override
  State<SweepSection> createState() => _SweepSectionState();
}

class _SweepSectionState extends State<SweepSection> {
  final TextEditingController _rate = TextEditingController(
    text: '${SweepSection.defaultRate}',
  );
  final TextEditingController _concurrency = TextEditingController(
    text: '${SweepSection.defaultConcurrency}',
  );
  final FocusNode _rateFocus = FocusNode(debugLabel: 'Requests per second');
  final FocusNode _concurrencyFocus = FocusNode(debugLabel: 'Pings at once');
  final FocusNode _startFocus = FocusNode(debugLabel: 'Start sweep');
  final FocusNode _cancelFocus = FocusNode(debugLabel: 'Cancel sweep');

  ScanState? _scan;
  Announcer? _announcer;
  Timer? _throttle;
  bool _progressPending = false;
  bool _wasRunning = false;
  String? _startError;
  String? _settingsError;

  /// Whether the commander has changed a field since the page opened, so
  /// saved settings that load late do not overwrite the change.
  bool _edited = false;

  /// Set while the fields are filled from saved settings, which are not
  /// saved again.
  bool _applying = false;

  /// The field texts last handled by [_fieldChanged]. The controllers also
  /// notify when only the cursor or selection moves, which is no edit.
  String _rateText = '${SweepSection.defaultRate}';
  String _concurrencyText = '${SweepSection.defaultConcurrency}';

  @override
  void initState() {
    super.initState();
    _rate.addListener(_fieldChanged);
    _concurrency.addListener(_fieldChanged);
  }

  void _fieldChanged() {
    if (_rate.text == _rateText && _concurrency.text == _concurrencyText) {
      return;
    }
    _rateText = _rate.text;
    _concurrencyText = _concurrency.text;
    setState(() {});
    if (_applying) return;
    _edited = true;
    _saveSettings();
  }

  /// Fills the fields from [settings] without saving them again.
  void _apply(SweepSettings settings) {
    _applying = true;
    try {
      if (_rate.text != '${settings.rate}') _rate.text = '${settings.rate}';
      if (_concurrency.text != '${settings.concurrency}') {
        _concurrency.text = '${settings.concurrency}';
      }
    } finally {
      _applying = false;
    }
  }

  Future<void> _loadSettings(ScanState scan) async {
    if (scan.sweepSettings case final saved?) {
      _apply(saved);
      return;
    }
    final saved = await scan.loadSweepSettings();
    if (!mounted || _edited || !identical(scan, _scan)) return;
    _apply(saved);
  }

  /// Saves the fields when both hold allowed values.
  Future<void> _saveSettings() async {
    final scan = _scan;
    final rate = _rateValue;
    final concurrency = _concurrencyValue;
    if (scan == null || _rateError != null || _concurrencyError != null) {
      return;
    }
    try {
      await scan.saveSweepSettings(
        SweepSettings(rate: rate!, concurrency: concurrency!),
      );
      if (mounted && _settingsError != null) {
        setState(() => _settingsError = null);
      }
    } on Object {
      if (mounted) {
        setState(() => _settingsError = SweepSection.settingsNotSaved);
      }
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _announcer = Announcer.maybeOf(context);
    final scan = context.read<ScanState>();
    if (!identical(scan, _scan)) {
      _scan?.removeListener(_onScan);
      _scan = scan..addListener(_onScan);
      _wasRunning = scan.running;
      _loadSettings(scan);
    }
  }

  @override
  void dispose() {
    _throttle?.cancel();
    _scan?.removeListener(_onScan);
    _rate.dispose();
    _concurrency.dispose();
    _rateFocus.dispose();
    _concurrencyFocus.dispose();
    _startFocus.dispose();
    _cancelFocus.dispose();
    super.dispose();
  }

  // ------------------------------------------------------------ announcing

  void _onScan() {
    final scan = _scan;
    if (scan == null || !mounted) return;
    final running = scan.running;
    if (running && !_wasRunning) {
      // "Sweep started" was spoken by the button; the first progress
      // report waits a full interval.
      _progressPending = false;
      _throttle?.cancel();
      _throttle = Timer(widget.progressInterval, _onThrottle);
    } else if (running) {
      _progressPending = true;
    } else if (_wasRunning) {
      _throttle?.cancel();
      _throttle = null;
      _progressPending = false;
      _announcer?.announce(sweepResultText(scan.status));
      // The Cancel button disappears; keep keyboard focus in the section.
      if (_cancelFocus.hasFocus) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _startFocus.requestFocus();
        });
      }
    }
    _wasRunning = running;
  }

  void _onThrottle() {
    _throttle = null;
    final scan = _scan;
    if (scan == null || !mounted || !scan.running) return;
    if (_progressPending) {
      _progressPending = false;
      final p = scan.status.progress;
      if (p != null) _announcer?.announce(progressText(p));
    }
    _throttle = Timer(widget.progressInterval, _onThrottle);
  }

  // -------------------------------------------------------------- settings

  int? get _rateValue => int.tryParse(_rate.text.trim());
  int? get _concurrencyValue => int.tryParse(_concurrency.text.trim());

  String? get _rateError {
    final v = _rateValue;
    return v == null || v < 1 || v > SweepSection.maxRate
        ? 'Enter a whole number from 1 to ${SweepSection.maxRate}.'
        : null;
  }

  String? get _concurrencyError {
    final v = _concurrencyValue;
    return v == null || v < 1 || v > SweepSection.maxConcurrency
        ? 'Enter a whole number from 1 to ${SweepSection.maxConcurrency}.'
        : null;
  }

  void _resetDefaults() {
    _rate.text = '${SweepSection.defaultRate}';
    _concurrency.text = '${SweepSection.defaultConcurrency}';
    Announcer.announceNow(context, 'Sweep settings reset to the defaults.');
  }

  // ------------------------------------------------------------------ plan

  List<SubnetSpec>? _plannedSubnets;
  SweepPlan? _plan;

  /// The plan for [subnets], worked out again only when they change, not
  /// on every keystroke in the settings.
  SweepPlan _planFor(List<SubnetSpec> subnets) {
    final cached = _plan;
    if (cached != null && identical(subnets, _plannedSubnets)) return cached;
    _plannedSubnets = subnets;
    _plan = null;
    return _plan = context.read<ScanState>().planSweep(subnets);
  }

  // ----------------------------------------------------------------- start

  Future<void> _start() async {
    final scan = context.read<ScanState>();
    final subnets = context.read<AppConfigState>().config.subnets;
    setState(() => _startError = null);
    if (!widget.acknowledged) {
      setState(
        () => _startError =
            'Confirm network-team sign-off under "Before you scan" first.',
      );
      return;
    }
    if (_rateError != null) {
      _rateFocus.requestFocus();
      return;
    }
    if (_concurrencyError != null) {
      _concurrencyFocus.requestFocus();
      return;
    }
    final SweepPlan plan;
    try {
      plan = scan.planSweep(subnets);
    } on SweepRefusedException catch (e) {
      setState(() => _startError = e.message);
      return;
    }
    var options = SweepOptions(
      concurrency: _concurrencyValue!,
      packetsPerSecond: _rateValue!.toDouble(),
    );
    if (plan.needsConfirmation) {
      final ok = await showConfirmDialog(
        context,
        title: 'Sweep ${formatCount(plan.total)} addresses?',
        message:
            'This sweep is larger than a /20 '
            '(${formatCount(SweepOptions.confirmAboveHosts)} addresses). At '
            '${_rateValue!} requests per second it takes '
            '${durationEstimate(plan.total, _rateValue!.toDouble())}. Make '
            'sure your network and security team expects a sweep this size.',
        confirmLabel: 'Start large sweep',
      );
      if (!ok || !mounted) return;
      options = options.copyWith(allowLargeSubnets: true);
    }
    final started = scan.startSweep(subnets: subnets, options: options);
    if (!mounted) return;
    if (!started) {
      setState(() => _startError = scan.lastError);
      return;
    }
    Announcer.announceNow(
      context,
      'Sweep started: ${countOf(plan.total, 'address', 'addresses')}.',
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _cancelFocus.requestFocus();
    });
  }

  void _cancel() {
    context.read<ScanState>().cancelSweep();
    Announcer.announceNow(context, 'Stopping the sweep.');
  }

  @override
  Widget build(BuildContext context) {
    final running = context.select<ScanState, bool>((s) => s.running);
    final subnets = context.select<AppConfigState, List<SubnetSpec>>(
      (c) => c.config.subnets,
    );
    final rate = _rateValue;
    String? planText;
    String? planProblem;
    if (subnets.isNotEmpty) {
      try {
        final plan = _planFor(subnets);
        planText =
            'Sweeps ${countOf(subnets.length, 'subnet')}, '
            '${countOf(plan.total, 'address', 'addresses')}'
            '${rate != null && _rateError == null ? ', in ${durationEstimate(plan.total, rate.toDouble())}' : ''}.';
      } on SweepRefusedException catch (e) {
        planProblem = e.message;
      }
    }

    final canStart = widget.acknowledged && subnets.isNotEmpty && !running;
    final reason = !widget.acknowledged
        ? 'Confirm network-team sign-off under "Before you scan" to start a '
              'sweep.'
        : subnets.isEmpty
        ? 'Add a subnet to start a sweep.'
        : null;

    return SectionCard(
      title: 'Sweep',
      children: [
        const Text(
          'Pings every address in the subnets, then looks up hostnames, MAC '
          'addresses and their vendors. MAC addresses come from this '
          'computer\'s ARP table on its own subnet, and from NetDisco, when '
          'it is set up, for other subnets.',
        ),
        const SizedBox(height: 16),
        FieldRow(
          children: [
            TextField(
              controller: _rate,
              focusNode: _rateFocus,
              enabled: !running,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Requests per second',
                helperText:
                    'Default ${SweepSection.defaultRate}. Lower is gentler. '
                    'Saved on this computer.',
                helperMaxLines: 3,
                errorText: _rateError,
                errorMaxLines: 3,
              ),
            ),
            TextField(
              controller: _concurrency,
              focusNode: _concurrencyFocus,
              enabled: !running,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: 'Pings at once',
                helperText:
                    'Default ${SweepSection.defaultConcurrency}. Lower is '
                    'gentler. Saved on this computer.',
                helperMaxLines: 3,
                errorText: _concurrencyError,
                errorMaxLines: 3,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            if (running)
              FilledButton.icon(
                focusNode: _cancelFocus,
                onPressed: _cancel,
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text('Cancel sweep'),
              )
            else
              FilledButton.icon(
                focusNode: _startFocus,
                onPressed: canStart ? _start : null,
                icon: const Icon(Icons.play_arrow),
                label: const Text('Start sweep'),
              ),
            OutlinedButton.icon(
              onPressed: running ? null : _resetDefaults,
              icon: const Icon(Icons.restart_alt),
              label: const Text('Use default settings'),
            ),
          ],
        ),
        if (reason != null) InlineNote(text: reason),
        if (_settingsError case final error?)
          InlineNote(
            text: error,
            icon: Icons.warning_amber_outlined,
            tone: Tone.attention,
          ),
        if (planText != null) InlineNote(text: planText),
        if (planProblem != null) InlineNote.error(planProblem),
        if (_startError case final error?) InlineNote.error(error),
        const SizedBox(height: 16),
        const _SweepProgressView(),
        const SizedBox(height: 20),
        const _SweepResultsView(),
      ],
    );
  }
}

/// "120 of 254 addresses probed, 12 hosts found."
String progressText(SweepProgress p) => switch (p.phase) {
  SweepPhase.enriching =>
    'Looking up names and MAC addresses of '
        '${countOf(p.found, 'host')} found in '
        '${countOf(p.total, 'address', 'addresses')}.',
  _ =>
    '${formatCount(p.done)} of '
        '${countOf(p.total, 'address', 'addresses')} probed, '
        '${countOf(p.found, 'host')} found.',
};

/// The end of a sweep in words, for the screen and the announcement.
String sweepResultText(ScanStatus status) {
  final outcome = status.outcome;
  if (status.error case final error?) return 'Sweep stopped: $error';
  if (outcome == null) return 'No sweep has run yet.';
  final found = countOf(outcome.results.length, 'host');
  if (outcome.cancelled && outcome.probed >= outcome.total) {
    // Every address was probed; the cancel came during the lookups.
    return 'Sweep cancelled while looking up hostnames and MAC addresses: '
        '$found found in ${countOf(outcome.total, 'address', 'addresses')}. '
        'Some hostnames and MAC addresses were not looked up.';
  }
  if (outcome.cancelled) {
    return 'Sweep cancelled after ${formatCount(outcome.probed)} of '
        '${countOf(outcome.total, 'address', 'addresses')}: $found found. '
        'Hostnames and MAC addresses were not looked up.';
  }
  return 'Sweep finished: $found found in '
      '${countOf(outcome.total, 'address', 'addresses')}.';
}

/// Where the MAC addresses of [outcome] came from, in words: how many from
/// this computer's ARP table, how many from NetDisco and how many are
/// unknown, and why. Null when there is nothing to say (no hosts, or MAC
/// addresses were not looked up).
String? macSourceText(SweepOutcome outcome) {
  final report = outcome.remoteMacs;
  final results = outcome.results;
  if (report == null || results.isEmpty) return null;
  final remote = report.found.length;
  final withMac = results.where((r) => r.mac != null).length;
  final arp = withMac - remote;
  final unknown = results.length - withMac;
  final source = report.source ?? 'NetDisco';
  final parts = [
    if (arp > 0) '${formatCount(arp)} from this computer\'s ARP table',
    if (remote > 0) '${formatCount(remote)} from $source',
    if (unknown > 0) '${formatCount(unknown)} unknown',
  ];
  final counts = 'MAC addresses: ${parts.join(', ')}.';
  if (unknown == 0) return counts;
  final why = switch (report.state) {
    RemoteMacState.notNeeded => null,
    RemoteMacState.notConfigured =>
      'NetDisco is not set up or is turned off, so MAC addresses this '
          'computer\'s ARP table does not have, such as those of hosts on '
          'other subnets, are unknown.',
    RemoteMacState.complete => '$source did not know the others.',
    RemoteMacState.limited =>
      '$source was asked about the first '
          '${countOf(report.asked, 'host')} only; the others are unknown.',
    RemoteMacState.failed =>
      '${report.error ?? '$source could not be read.'} MAC addresses it did '
          'not give are unknown. The sweep itself is complete.',
    RemoteMacState.cancelled =>
      'The $source lookup was cancelled; the others are unknown.',
  };
  return why == null ? counts : '$counts $why';
}

/// Whether the NetDisco lookup of [outcome] failed or stopped early, so
/// its note is drawn as a warning.
bool macLookupFellShort(SweepOutcome outcome) =>
    switch (outcome.remoteMacs?.state) {
      RemoteMacState.failed ||
      RemoteMacState.limited ||
      RemoteMacState.cancelled => true,
      _ => false,
    };

/// The MAC address cell of [r]: the address, with the system it came from
/// when that was not this computer's ARP table.
String macCellText(ScanResult r, SweepOutcome? outcome) {
  final mac = r.mac;
  if (mac == null) return 'Not found';
  if (outcome == null || !outcome.macFromRemote(r.ip)) return mac;
  return '$mac (from ${outcome.remoteMacs?.source ?? 'NetDisco'})';
}

/// The state of the sweep as a chip spec.
StatusSpec sweepStateSpec(ScanStatus status) {
  if (status.running) {
    return const StatusSpec('Sweeping', Icons.radar, Tone.info);
  }
  if (status.error != null) {
    return const StatusSpec('Stopped', Icons.error_outline, Tone.alert);
  }
  final outcome = status.outcome;
  if (outcome == null) {
    return const StatusSpec('Not run yet', Icons.schedule, Tone.neutral);
  }
  if (outcome.cancelled) {
    return const StatusSpec('Cancelled', Icons.cancel_outlined, Tone.attention);
  }
  return const StatusSpec('Finished', Icons.check_circle_outline, Tone.good);
}

class _SweepProgressView extends StatelessWidget {
  const _SweepProgressView();

  @override
  Widget build(BuildContext context) {
    final status = context.watch<ScanState>().status;
    final progress = status.progress;
    final finishedAt = status.outcome?.finishedAt;
    final text = status.running && progress != null
        ? progressText(progress)
        : sweepResultText(status);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusChip.spec(sweepStateSpec(status)),
            if (!status.running && finishedAt != null)
              Text('Ended ${dateTimeText(context, finishedAt)}'),
          ],
        ),
        const SizedBox(height: 8),
        Text(text),
        if (!status.running && status.outcome != null)
          if (macSourceText(status.outcome!) case final macs?)
            macLookupFellShort(status.outcome!)
                ? InlineNote(
                    text: macs,
                    icon: Icons.warning_amber_outlined,
                    tone: Tone.attention,
                  )
                : InlineNote(text: macs),
        if (status.running && progress != null) ...[
          const SizedBox(height: 8),
          // Determinate, so it never animates on its own. The semantics
          // value must be a plain number from 0 to 100; screen readers say
          // it as a percentage.
          LinearProgressIndicator(
            value: progress.fraction,
            semanticsLabel: 'Sweep progress',
            semanticsValue: '${(progress.fraction * 100).round()}',
          ),
        ],
      ],
    );
  }
}

class _SweepResultsView extends StatefulWidget {
  const _SweepResultsView();

  /// The most rows drawn at once.
  static const int maxRows = 250;

  @override
  State<_SweepResultsView> createState() => _SweepResultsViewState();
}

class _SweepResultsViewState extends State<_SweepResultsView> {
  final TextEditingController _filter = TextEditingController();

  @override
  void initState() {
    super.initState();
    _filter.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _filter.dispose();
    super.dispose();
  }

  bool _matches(ScanResult r, String q, SweepOutcome? outcome) =>
      r.ip.contains(q) ||
      (r.hostname?.toLowerCase().contains(q) ?? false) ||
      macCellText(r, outcome).toLowerCase().contains(q) ||
      (r.ouiVendor?.toLowerCase().contains(q) ?? false);

  @override
  Widget build(BuildContext context) {
    final results = context.select<ScanState, List<ScanResult>>(
      (s) => s.lastResults,
    );
    final outcome = context.select<ScanState, SweepOutcome?>(
      (s) => s.status.outcome,
    );
    final q = _filter.text.trim().toLowerCase();
    final matching = q.isEmpty
        ? results
        : [
            for (final r in results)
              if (_matches(r, q, outcome)) r,
          ];
    final shown = matching.take(_SweepResultsView.maxRows).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Heading('Hosts found', level: 3),
        const SizedBox(height: 8),
        if (results.isEmpty)
          const EmptyState(
            icon: Icons.travel_explore,
            text: 'No hosts yet. Hosts that answer a sweep are listed here.',
          )
        else ...[
          FieldRow(
            base: 400,
            children: [
              TextField(
                controller: _filter,
                decoration: const InputDecoration(
                  labelText: 'Filter hosts found',
                  helperText:
                      'Address, hostname, MAC address, NetDisco or vendor.',
                  helperMaxLines: 2,
                  prefixIcon: Icon(Icons.filter_list),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            shown.length < matching.length
                ? 'Showing the first ${formatCount(shown.length)} of '
                      '${countOf(matching.length, 'host')}. Filter to see '
                      'others.'
                : q.isEmpty
                ? countOf(results.length, 'host')
                : '${formatCount(matching.length)} of '
                      '${countOf(results.length, 'host')} match.',
          ),
          if (shown.isNotEmpty)
            SortableTable<ScanResult>(
              rowKey: (r) => r.ip,
              initialSortColumn: 0,
              rows: shown,
              columns: [
                TableColumnSpec(
                  label: 'IP address',
                  cell: (r) => Text(r.ip),
                  compare: (a, b) => compareIp(a.ip, b.ip),
                ),
                TableColumnSpec(
                  label: 'Hostname',
                  cell: (r) => Text(r.hostname ?? 'Not found'),
                  compare: (a, b) => compareText(a.hostname, b.hostname),
                ),
                TableColumnSpec(
                  label: 'MAC address',
                  cell: (r) => Text(macCellText(r, outcome)),
                  compare: (a, b) => compareText(a.mac, b.mac),
                ),
                TableColumnSpec(
                  label: 'Vendor',
                  cell: (r) => Text(r.ouiVendor ?? 'Unknown'),
                  compare: (a, b) => compareText(a.ouiVendor, b.ouiVendor),
                ),
                TableColumnSpec(
                  label: 'Round trip',
                  numeric: true,
                  cell: (r) => Text(roundTripText(r.roundTrip)),
                  compare: (a, b) => (a.roundTrip ?? Duration.zero).compareTo(
                    b.roundTrip ?? Duration.zero,
                  ),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

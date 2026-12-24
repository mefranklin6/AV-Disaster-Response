import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../../state/scan_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/fact_row.dart';
import '../../widgets/heading.dart';
import '../../widgets/section_card.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import 'network_format.dart';
import 'ping_monitoring_section.dart';

/// Which baseline hosts the hosts table shows.
enum BaselineFilter {
  /// Every host.
  all('All hosts'),

  /// Hosts that are not retired.
  tracked('Tracked'),

  /// Retired hosts.
  retired('Retired'),

  /// Hosts another source reports.
  covered('Covered by another source'),

  /// Hosts no other source reports.
  notCovered('Not covered');

  const BaselineFilter(this.label);

  /// The visible name.
  final String label;

  /// Whether [e] is shown.
  bool includes(BaselineEntry e) => switch (this) {
    all => true,
    tracked => !e.retired,
    retired => e.retired,
    covered => e.isCovered,
    notCovered => !e.isCovered,
  };
}

/// The saved baseline: create one from a sweep, compare the last sweep
/// with it and act on the differences, and retire or restore its hosts.
///
/// Differences the commander ignores are saved per baseline on this
/// computer, so they stay hidden after later sweeps until the commander
/// stops ignoring them. A changed MAC address or hostname is ignored only
/// for the value seen, so a further change shows again.
class BaselineSection extends StatefulWidget {
  /// Creates the section showing [baseline] (null when none is saved).
  const BaselineSection({
    super.key,
    required this.baselines,
    required this.baseline,
    required this.onSelect,
  });

  /// Every saved baseline.
  final List<NetworkBaseline> baselines;

  /// The baseline shown, or null.
  final NetworkBaseline? baseline;

  /// Shows another baseline (null after a delete).
  final ValueChanged<String?> onSelect;

  /// The most rows drawn at once in the hosts table.
  static const int maxRows = 250;

  /// The most rows drawn at once in each group of differences.
  static const int maxDiffRows = 100;

  @override
  State<BaselineSection> createState() => _BaselineSectionState();
}

class _BaselineSectionState extends State<BaselineSection> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _filter = TextEditingController();
  final FocusNode _compareHeading = FocusNode(debugLabel: 'Compare');
  final FocusNode _createButton = FocusNode(debugLabel: 'Create baseline');
  BaselineFilter _show = BaselineFilter.all;
  bool _showIgnored = false;
  bool _busy = false;
  String? _createError;
  String? _compareError;
  String? _hostsError;

  @override
  void initState() {
    super.initState();
    _filter.addListener(() => setState(() {}));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Loads once per state; a no-op after that.
    context.read<ScanState>().loadIgnoredRows();
  }

  @override
  void dispose() {
    _name.dispose();
    _filter.dispose();
    _compareHeading.dispose();
    _createButton.dispose();
    super.dispose();
  }

  String _sourceLabel(AppConfig config, String id) =>
      config.sourceById(id)?.label ?? id;

  String _coveredText(AppConfig config, BaselineEntry e) {
    if (!e.isCovered) return 'Not covered';
    final names = [
      for (final id in e.coveredBySourceIds) _sourceLabel(config, id),
    ]..sort();
    return 'Covered by ${names.join(', ')}';
  }

  String _hostName(BaselineEntry e) =>
      e.hostname == null ? e.ip : '${e.ip} (${e.hostname})';

  Future<bool> _run(
    Future<Object?> Function() action,
    void Function(String? error) setError,
  ) async {
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) setState(() => setError(null));
      return true;
    } on Object {
      if (mounted) {
        setState(() => setError('The change could not be saved. Try again.'));
      }
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---------------------------------------------------------------- create

  String _newId() {
    final taken = {for (final b in widget.baselines) b.id};
    var n = widget.baselines.length + 1;
    while (taken.contains('baseline-$n')) {
      n++;
    }
    return 'baseline-$n';
  }

  Future<void> _create() async {
    final scan = context.read<ScanState>();
    final id = _newId();
    final name = _name.text.trim();
    final ok = await _run(
      () => scan.createBaseline(id: id, label: name.isEmpty ? null : name),
      (e) => _createError = e,
    );
    if (!ok || !mounted) return;
    _name.clear();
    widget.onSelect(id);
    Announcer.announceNow(
      context,
      'Baseline saved with '
      '${countOf(scan.lastResults.length, 'host')}.',
    );
  }

  Future<void> _delete(NetworkBaseline b) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Delete ${b.label ?? b.id}?',
      message:
          'The baseline and every saved version of it are deleted from this '
          'computer. Ping monitoring of its hosts stops.',
      confirmLabel: 'Delete baseline',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final scan = context.read<ScanState>();
    final configState = context.read<AppConfigState>();
    // The ping sources that watch it would otherwise report errors for a
    // baseline that no longer exists.
    final watching = {
      for (final s in pingSourcesFor(configState.config, b))
        if (s.enabled) s.id,
    };
    final done = await _run(() async {
      await scan.deleteBaseline(b.id);
      if (watching.isEmpty) return null;
      final issues = await configState.edit(
        (c) => c.copyWith(
          sources: [
            for (final s in c.sources)
              if (watching.contains(s.id)) s.copyWith(enabled: false) else s,
          ],
        ),
      );
      if (issues.isNotEmpty) throw StateError('not saved');
      return null;
    }, (e) => _hostsError = e);
    if (!done || !mounted) return;
    widget.onSelect(null);
    Announcer.announceNow(
      context,
      watching.isEmpty
          ? 'Baseline deleted.'
          : 'Baseline deleted. Ping monitoring of its hosts is off.',
    );
    _createButton.requestFocus();
  }

  // --------------------------------------------------------------- compare

  Future<void> _afterDiffAction(String message) async {
    if (!mounted) return;
    Announcer.announceNow(context, message);
    // The row that held the button is gone; keep focus in the section.
    _compareHeading.requestFocus();
  }

  Future<void> _acceptNew(NetworkBaseline b, Iterable<String> ips) async {
    final list = ips.toSet();
    final scan = context.read<ScanState>();
    final ok = await _run(
      () => scan.merge(b.id, acceptNew: list),
      (e) => _compareError = e,
    );
    if (ok) {
      await _afterDiffAction(
        list.length == 1
            ? 'Added ${list.single} to the baseline.'
            : 'Added ${countOf(list.length, 'host')} to the baseline.',
      );
    }
  }

  Future<void> _acceptChange(NetworkBaseline b, String ip) async {
    final scan = context.read<ScanState>();
    final ok = await _run(
      () => scan.merge(b.id, acceptChangesFor: {ip}),
      (e) => _compareError = e,
    );
    if (ok) await _afterDiffAction('Baseline updated for $ip.');
  }

  Future<void> _retireMissing(NetworkBaseline b, BaselineEntry e) async {
    if (!await _confirmRetire(e)) return;
    if (!mounted) return;
    final scan = context.read<ScanState>();
    final ok = await _run(
      () => scan.retire(b.id, [e.ip]),
      (err) => _compareError = err,
    );
    if (ok) await _afterDiffAction('Retired ${e.ip}.');
  }

  Future<void> _ignore(NetworkBaseline b, String key, String ip) async {
    final scan = context.read<ScanState>();
    final ok = await _run(
      () => scan.ignoreRow(b.id, key),
      (e) => _compareError = e,
    );
    if (ok) {
      await _afterDiffAction(
        'Ignored $ip. It stays hidden after later sweeps until you stop '
        'ignoring it.',
      );
    }
  }

  Future<void> _unignore(
    NetworkBaseline b,
    Iterable<String> keys,
    String message,
  ) async {
    final scan = context.read<ScanState>();
    final ok = await _run(
      () => scan.unignoreRows(b.id, keys),
      (e) => _compareError = e,
    );
    if (ok) await _afterDiffAction(message);
  }

  Future<bool> _confirmRetire(BaselineEntry e) => showConfirmDialog(
    context,
    title: 'Retire ${e.ip}?',
    message:
        'The app stops tracking ${_hostName(e)} and does not alert on it. '
        'You can track it again later.',
    confirmLabel: 'Retire host',
  );

  // ----------------------------------------------------------------- hosts

  Future<void> _toggleRetired(NetworkBaseline b, BaselineEntry e) async {
    final retiring = !e.retired;
    final ok = retiring
        ? await _confirmRetire(e)
        : await showConfirmDialog(
            context,
            title: 'Track ${e.ip} again?',
            message:
                'The app tracks ${_hostName(e)} again and reports it when it '
                'does not answer.',
            confirmLabel: 'Track again',
          );
    if (!ok || !mounted) return;
    final scan = context.read<ScanState>();
    final done = await _run(
      () => retiring ? scan.retire(b.id, [e.ip]) : scan.unretire(b.id, [e.ip]),
      (err) => _hostsError = err,
    );
    if (done && mounted) {
      Announcer.announceNow(
        context,
        retiring ? 'Retired ${e.ip}.' : 'Tracking ${e.ip} again.',
      );
    }
  }

  Future<void> _markCoverage(NetworkBaseline b) async {
    final scan = context.read<ScanState>();
    NetworkBaseline? marked;
    final ok = await _run(
      () async => marked = await scan.markCoverage(b.id),
      (e) => _hostsError = e,
    );
    if (!ok || !mounted) return;
    final covered = marked?.entries.where((e) => e.isCovered).length ?? 0;
    Announcer.announceNow(
      context,
      'Covered by labels updated: ${countOf(covered, 'host')} covered by '
      'another source.',
    );
  }

  // ----------------------------------------------------------------- build

  @override
  Widget build(BuildContext context) {
    final (outcome, running) = context.select<ScanState, (SweepOutcome?, bool)>(
      (s) => (s.status.outcome, s.running),
    );
    final config = context.watch<AppConfigState>().config;
    final b = widget.baseline;
    return SectionCard(
      title: 'Baseline',
      children: [
        const Text(
          'A baseline is the set of hosts that normally answer. Later sweeps '
          'are compared with it, and its hosts can be monitored by ping.',
        ),
        const SizedBox(height: 12),
        if (b == null)
          const InlineNote(text: 'No baseline saved yet.')
        else ...[
          if (widget.baselines.length > 1) ...[
            FieldRow(
              base: 360,
              children: [
                DropdownButtonFormField<String>(
                  key: ValueKey('baseline-shown-${b.id}'),
                  initialValue: b.id,
                  isExpanded: true,
                  decoration: const InputDecoration(
                    labelText: 'Baseline shown',
                  ),
                  items: [
                    for (final x in widget.baselines)
                      DropdownMenuItem(
                        value: x.id,
                        child: Text(
                          x.label ?? x.id,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => widget.onSelect(id),
                ),
              ],
            ),
            const SizedBox(height: 8),
          ],
          ..._facts(context, b),
          const SizedBox(height: 20),
          ..._compare(context, config, b, outcome, running),
          const SizedBox(height: 20),
          ..._hosts(context, config, b),
        ],
        const SizedBox(height: 20),
        ..._createForm(context, outcome, running, b != null),
      ],
    );
  }

  List<Widget> _facts(BuildContext context, NetworkBaseline b) {
    final retired = b.entries.where((e) => e.retired).length;
    final covered = b.entries.where((e) => e.isCovered && !e.retired).length;
    final tracked = b.entries.length - retired;
    return [
      FactRow(label: 'Name', value: b.label ?? b.id),
      FactRow(
        label: 'Version',
        value:
            'Version ${b.version}, saved ${dateTimeText(context, b.createdAt)}',
      ),
      FactRow(
        label: 'Hosts',
        value:
            '${countOf(b.entries.length, 'host')}: ${formatCount(tracked)} '
            'tracked, ${formatCount(retired)} retired, '
            '${formatCount(covered)} covered by another source.',
      ),
      FactRow(
        label: 'Subnets',
        value: b.subnets.isEmpty
            ? 'None recorded'
            : b.subnets.map((s) => s.cidr).join(', '),
      ),
    ];
  }

  List<Widget> _createForm(
    BuildContext context,
    SweepOutcome? outcome,
    bool running,
    bool hasBaseline,
  ) {
    final reason = running
        ? 'Wait for the sweep to finish.'
        : outcome == null
        ? 'Run a sweep first. The baseline is made from its results.'
        : outcome.cancelled
        ? 'The last sweep was cancelled. Run a full sweep first.'
        : outcome.results.isEmpty
        ? 'The last sweep found no hosts.'
        : null;
    return [
      Heading(
        hasBaseline ? 'Save a new baseline' : 'Create a baseline',
        level: 3,
      ),
      const SizedBox(height: 8),
      FieldRow(
        base: 360,
        children: [
          TextField(
            controller: _name,
            enabled: reason == null,
            decoration: const InputDecoration(
              labelText: 'Baseline name (optional)',
              helperText: 'Such as Fall term.',
              helperMaxLines: 2,
            ),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        children: [
          FilledButton.icon(
            focusNode: _createButton,
            onPressed: reason == null && !_busy ? _create : null,
            icon: const Icon(Icons.save_outlined),
            label: const Text('Create baseline from the last sweep'),
          ),
          if (widget.baseline case final b?)
            OutlinedButton.icon(
              onPressed: _busy ? null : () => _delete(b),
              icon: const Icon(Icons.delete_outline),
              label: const Text('Delete this baseline'),
            ),
        ],
      ),
      if (reason != null) InlineNote(text: reason),
      if (_createError case final e?) InlineNote.error(e),
    ];
  }

  List<Widget> _compare(
    BuildContext context,
    AppConfig config,
    NetworkBaseline b,
    SweepOutcome? outcome,
    bool running,
  ) {
    final head = Heading(
      'Compare with the last sweep',
      level: 3,
      focusNode: _compareHeading,
    );
    if (outcome == null || running) {
      return [
        head,
        const SizedBox(height: 8),
        InlineNote(
          text: running
              ? 'The comparison shows when the sweep ends.'
              : 'Run a sweep to compare it with this baseline.',
        ),
      ];
    }
    if (outcome.cancelled) {
      return [
        head,
        const SizedBox(height: 8),
        const InlineNote(
          text:
              'The last sweep was cancelled, so it is not compared. Run a '
              'full sweep.',
        ),
      ];
    }
    final BaselineDiff diff;
    try {
      diff = context.read<ScanState>().diff(b.id);
    } on Object {
      return [head, const InlineNote.error('The comparison is not available.')];
    }
    final ignored = context.select<ScanState, Set<String>>(
      (s) => s.ignoredRows(b.id),
    );
    bool visible(String key) => _showIgnored || !ignored.contains(key);
    final newHosts = [
      for (final h in diff.newHosts)
        if (visible(_newKey(h))) h,
    ];
    final missing = [
      for (final e in diff.missingHosts)
        if (visible(_missingKey(e))) e,
    ];
    final macs = [
      for (final c in diff.changedMac)
        if (visible(_macKey(c))) c,
    ];
    final names = [
      for (final c in diff.changedHostname)
        if (visible(_nameKey(c))) c,
    ];
    // Only rows of this comparison count; a host ignored as missing that
    // answers again is not shown, so it is not counted.
    final ignoredHere = {
      for (final h in diff.newHosts) _newKey(h),
      for (final e in diff.missingHosts) _missingKey(e),
      for (final c in diff.changedMac) _macKey(c),
      for (final c in diff.changedHostname) _nameKey(c),
    }.where(ignored.contains).toList();
    final ignoredCount = ignoredHere.length;
    final summary =
        '${countOf(diff.newHosts.length, 'new host')}, '
        '${formatCount(diff.missingHosts.length)} missing, '
        '${countOf(diff.changedMac.length, 'MAC address', 'MAC addresses')} '
        'changed, '
        '${countOf(diff.changedHostname.length, 'hostname')} changed, '
        '${formatCount(diff.unchanged.length)} unchanged.';

    return [
      head,
      const SizedBox(height: 8),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          diff.isClean
              ? const StatusChip(
                  label: 'Matches the baseline',
                  icon: Icons.check_circle_outline,
                  tone: Tone.good,
                )
              : const StatusChip(
                  label: 'Differences found',
                  icon: Icons.difference_outlined,
                  tone: Tone.attention,
                ),
          Text(summary),
        ],
      ),
      if (diff.retiredSeen.isNotEmpty)
        InlineNote(
          text:
              '${countOf(diff.retiredSeen.length, 'retired host')} answered. '
              'Retired hosts stay retired.',
        ),
      if (ignoredCount > 0) ...[
        const SizedBox(height: 8),
        InlineNote(
          text:
              '${countOf(ignoredCount, 'difference')} ignored for this '
              'baseline. Ignored differences stay ignored after later sweeps '
              'until you stop ignoring them.',
          icon: Icons.visibility_off_outlined,
        ),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: () => setState(() => _showIgnored = !_showIgnored),
              icon: Icon(
                _showIgnored
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
              ),
              label: Text(_showIgnored ? 'Hide ignored' : 'Show ignored'),
            ),
            OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => _unignore(
                      b,
                      ignoredHere,
                      'Stopped ignoring '
                      '${countOf(ignoredCount, 'difference')}.',
                    ),
              icon: const Icon(Icons.undo),
              label: const Text('Stop ignoring all'),
            ),
          ],
        ),
      ],
      if (_compareError case final e?) InlineNote.error(e),
      if (diff.newHosts.isNotEmpty) ...[
        const SizedBox(height: 12),
        Heading('New hosts (${formatCount(diff.newHosts.length)})', level: 4),
        const InlineNote(
          text: 'Answered the sweep but are not in the baseline.',
        ),
        if (newHosts.length > 1)
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: OutlinedButton.icon(
              onPressed: _busy
                  ? null
                  : () => _acceptNew(b, newHosts.map((h) => h.ip)),
              icon: const Icon(Icons.playlist_add),
              label: Text('Add all ${countOf(newHosts.length, 'listed host')}'),
            ),
          ),
        for (final h in newHosts.take(BaselineSection.maxDiffRows))
          _DiffRow(
            text: [h.ip, ?h.hostname, ?h.mac, ?h.ouiVendor].join(', '),
            ignored: ignored.contains(_newKey(h)),
            actions: [
              RowAction(
                label: 'Add to baseline',
                target: h.ip,
                filled: true,
                onPressed: _busy ? null : () => _acceptNew(b, [h.ip]),
              ),
              _ignoreAction(b, ignored, _newKey(h), h.ip),
            ],
          ),
        ?_allIgnored(diff.newHosts.length, newHosts.length),
        ?_moreRows(newHosts.length),
      ],
      if (diff.missingHosts.isNotEmpty) ...[
        const SizedBox(height: 12),
        Heading(
          'Missing hosts (${formatCount(diff.missingHosts.length)})',
          level: 4,
        ),
        const InlineNote(text: 'In the baseline but did not answer the sweep.'),
        for (final e in missing.take(BaselineSection.maxDiffRows))
          _DiffRow(
            text:
                '${_hostName(e)}, last seen '
                '${dateTimeText(context, e.lastSeen)}',
            ignored: ignored.contains(_missingKey(e)),
            actions: [
              RowAction(
                label: 'Retire',
                target: e.ip,
                filled: true,
                onPressed: _busy ? null : () => _retireMissing(b, e),
              ),
              _ignoreAction(b, ignored, _missingKey(e), e.ip),
            ],
          ),
        ?_allIgnored(diff.missingHosts.length, missing.length),
        ?_moreRows(missing.length),
      ],
      if (diff.changedMac.isNotEmpty) ...[
        const SizedBox(height: 12),
        Heading(
          'MAC address changed (${formatCount(diff.changedMac.length)})',
          level: 4,
        ),
        for (final c in macs.take(BaselineSection.maxDiffRows))
          _changeRow(b, c, 'MAC address', _macKey(c), ignored),
        ?_allIgnored(diff.changedMac.length, macs.length),
        ?_moreRows(macs.length),
      ],
      if (diff.changedHostname.isNotEmpty) ...[
        const SizedBox(height: 12),
        Heading(
          'Hostname changed (${formatCount(diff.changedHostname.length)})',
          level: 4,
        ),
        for (final c in names.take(BaselineSection.maxDiffRows))
          _changeRow(b, c, 'Hostname', _nameKey(c), ignored),
        ?_allIgnored(diff.changedHostname.length, names.length),
        ?_moreRows(names.length),
      ],
    ];
  }

  // Ignored-row keys. A changed value is ignored only for the value seen,
  // so a further change shows again.
  static String _newKey(ScanResult h) => 'new:${h.ip}';
  static String _missingKey(BaselineEntry e) => 'missing:${e.ip}';
  static String _macKey(BaselineChange c) => 'mac:${c.entry.ip}:${c.after}';
  static String _nameKey(BaselineChange c) =>
      'name:${c.entry.ip}:${c.after.toLowerCase()}';

  /// "Ignore", or "Stop ignoring" for a row that is ignored (shown only
  /// with Show ignored).
  Widget _ignoreAction(
    NetworkBaseline b,
    Set<String> ignored,
    String key,
    String ip,
  ) => ignored.contains(key)
      ? RowAction(
          label: 'Stop ignoring',
          target: ip,
          onPressed: _busy
              ? null
              : () => _unignore(b, [key], 'Stopped ignoring $ip.'),
        )
      : RowAction(
          label: 'Ignore',
          target: ip,
          onPressed: _busy ? null : () => _ignore(b, key, ip),
        );

  /// A note for a group whose every row is ignored and hidden, or null.
  Widget? _allIgnored(int total, int shown) => total > 0 && shown == 0
      ? const InlineNote(
          text: 'All ignored. Select Show ignored to see them.',
          icon: Icons.visibility_off_outlined,
        )
      : null;

  /// "Showing the first 100 of 340." when a group has more rows than are
  /// drawn, or null.
  Widget? _moreRows(int count) => count > BaselineSection.maxDiffRows
      ? InlineNote(
          text:
              'Showing the first ${formatCount(BaselineSection.maxDiffRows)} '
              'of ${formatCount(count)}. Act on these to see the rest.',
        )
      : null;

  Widget _changeRow(
    NetworkBaseline b,
    BaselineChange c,
    String what,
    String key,
    Set<String> ignored,
  ) {
    final ip = c.entry.ip;
    return _DiffRow(
      text: '$ip: $what ${c.before} in the baseline, ${c.after} in the sweep',
      ignored: ignored.contains(key),
      actions: [
        RowAction(
          label: 'Accept change',
          target: ip,
          filled: true,
          onPressed: _busy ? null : () => _acceptChange(b, ip),
        ),
        _ignoreAction(b, ignored, key, ip),
      ],
    );
  }

  List<Widget> _hosts(
    BuildContext context,
    AppConfig config,
    NetworkBaseline b,
  ) {
    final q = _filter.text.trim().toLowerCase();
    bool matches(BaselineEntry e) =>
        q.isEmpty ||
        e.ip.contains(q) ||
        (e.hostname?.toLowerCase().contains(q) ?? false) ||
        (e.mac?.toLowerCase().contains(q) ?? false) ||
        (e.ouiVendor?.toLowerCase().contains(q) ?? false) ||
        _coveredText(config, e).toLowerCase().contains(q);
    final matching = [
      for (final e in b.entries)
        if (_show.includes(e) && matches(e)) e,
    ];
    final shown = matching.take(BaselineSection.maxRows).toList();
    return [
      const Heading('Hosts in this baseline', level: 3),
      const SizedBox(height: 8),
      FieldRow(
        base: 300,
        children: [
          TextField(
            controller: _filter,
            decoration: const InputDecoration(
              labelText: 'Filter baseline hosts',
              helperText: 'Address, hostname, MAC, vendor or source.',
              helperMaxLines: 2,
              prefixIcon: Icon(Icons.filter_list),
            ),
          ),
          DropdownButtonFormField<BaselineFilter>(
            initialValue: _show,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Show'),
            items: [
              for (final f in BaselineFilter.values)
                DropdownMenuItem(
                  value: f,
                  child: Text(f.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (f) => setState(() => _show = f ?? BaselineFilter.all),
          ),
        ],
      ),
      const SizedBox(height: 8),
      Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(
            shown.length < matching.length
                ? 'Showing the first ${formatCount(shown.length)} of '
                      '${countOf(matching.length, 'host')}.'
                : '${formatCount(matching.length)} of '
                      '${countOf(b.entries.length, 'host')} shown.',
          ),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _markCoverage(b),
            icon: const Icon(Icons.link),
            label: const Text('Update Covered by labels'),
          ),
        ],
      ),
      if (_hostsError case final e?) InlineNote.error(e),
      if (shown.isNotEmpty)
        SortableTable<BaselineEntry>(
          rowKey: (e) => e.ip,
          initialSortColumn: 0,
          rows: shown,
          columns: [
            TableColumnSpec(
              label: 'IP address',
              cell: (e) => Text(e.ip),
              compare: (x, y) => compareIp(x.ip, y.ip),
            ),
            TableColumnSpec(
              label: 'Hostname',
              cell: (e) => Text(e.hostname ?? 'Not found'),
              compare: (x, y) => compareText(x.hostname, y.hostname),
            ),
            TableColumnSpec(
              label: 'MAC address',
              cell: (e) => Text(e.mac ?? 'Not found'),
              compare: (x, y) => compareText(x.mac, y.mac),
            ),
            TableColumnSpec(
              label: 'Vendor',
              cell: (e) => Text(e.ouiVendor ?? 'Unknown'),
              compare: (x, y) => compareText(x.ouiVendor, y.ouiVendor),
            ),
            TableColumnSpec(
              label: 'Coverage',
              cell: (e) => Text(_coveredText(config, e)),
              compare: (x, y) =>
                  compareText(_coveredText(config, x), _coveredText(config, y)),
            ),
            TableColumnSpec(
              label: 'State',
              cell: (e) => e.retired
                  ? const StatusChip(
                      label: 'Retired',
                      icon: Icons.archive_outlined,
                      tone: Tone.neutral,
                    )
                  : const StatusChip(
                      label: 'Tracked',
                      icon: Icons.visibility_outlined,
                      tone: Tone.good,
                    ),
              compare: (x, y) =>
                  (x.retired ? 1 : 0).compareTo(y.retired ? 1 : 0),
            ),
            TableColumnSpec(
              label: 'Action',
              cell: (e) => RowAction(
                label: e.retired ? 'Track again' : 'Retire',
                target: e.ip,
                onPressed: _busy ? null : () => _toggleRetired(b, e),
              ),
            ),
          ],
        ),
    ];
  }
}

class _DiffRow extends StatelessWidget {
  const _DiffRow({
    required this.text,
    required this.actions,
    required this.ignored,
  });

  final String text;
  final List<Widget> actions;
  final bool ignored;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [Text(ignored ? '$text (ignored)' : text), ...actions],
      ),
    );
  }
}

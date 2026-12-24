import 'package:adr_core/adr_core.dart';
import 'package:adr_netscan/adr_netscan.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/section_card.dart';
import '../../widgets/sortable_table.dart';
import '../../widgets/status_chip.dart';
import 'network_format.dart';

/// The id of the baseline ping source [s] monitors: the one named by its
/// `baselineId` option, or the first saved baseline when it names none
/// (as the app's source registry does).
String? watchedBaselineId(AppConfig config, SourceConfig s) {
  final id = s.options[PingSourceSettings.baselineIdOption];
  return id is String ? id : config.baselines.firstOrNull?.id;
}

/// The ping sources that monitor [baseline].
List<SourceConfig> pingSourcesFor(AppConfig config, NetworkBaseline baseline) =>
    [
      for (final s in config.sources)
        if (s.kind == SourceKind.ping &&
            watchedBaselineId(config, s) == baseline.id)
          s,
    ];

/// The ping source that monitors [baseline], if one is configured: an
/// enabled one when there is one.
SourceConfig? pingSourceFor(AppConfig config, NetworkBaseline baseline) {
  final watching = pingSourcesFor(config, baseline);
  return watching.where((s) => s.enabled).firstOrNull ?? watching.firstOrNull;
}

/// Returns [config] with ping monitoring of [baseline] turned on or off.
///
/// Turning it on enables the ping source that watches the baseline, or
/// reuses a ping source whose baseline was deleted, or adds a new ping
/// source. A source that watches another saved baseline is never moved,
/// so turning one baseline on never turns another off. Turning it off
/// disables every source that watches the baseline.
AppConfig withPingMonitoring(
  AppConfig config,
  NetworkBaseline baseline, {
  required bool on,
}) {
  if (!on) {
    final ids = {for (final s in pingSourcesFor(config, baseline)) s.id};
    if (ids.isEmpty) return config;
    return config.copyWith(
      sources: [
        for (final s in config.sources)
          if (ids.contains(s.id)) s.copyWith(enabled: false) else s,
      ],
    );
  }
  final saved = {for (final b in config.baselines) b.id};
  final existing =
      pingSourceFor(config, baseline) ??
      config.sources
          .where(
            (s) =>
                s.kind == SourceKind.ping &&
                !saved.contains(watchedBaselineId(config, s)),
          )
          .firstOrNull;
  if (existing == null) {
    final taken = {for (final s in config.sources) s.id};
    var id = 'ping';
    for (var n = 2; taken.contains(id); n++) {
      id = 'ping-$n';
    }
    return config.copyWith(
      sources: [
        ...config.sources,
        SourceConfig(
          id: id,
          kind: SourceKind.ping,
          label: 'Ping (${baseline.label ?? baseline.id})',
          options: {PingSourceSettings.baselineIdOption: baseline.id},
        ),
      ],
    );
  }
  final updated = existing.copyWith(
    enabled: true,
    options: {
      ...existing.options,
      PingSourceSettings.baselineIdOption: baseline.id,
    },
  );
  return config.copyWith(
    sources: [
      for (final s in config.sources)
        if (s.id == existing.id) updated else s,
    ],
  );
}

/// Which baseline hosts are pinged, and the switch that turns it on.
class PingMonitoringSection extends StatefulWidget {
  /// Creates the section for [baseline] (null when none is saved).
  const PingMonitoringSection({super.key, required this.baseline});

  /// The baseline shown on the screen.
  final NetworkBaseline? baseline;

  @override
  State<PingMonitoringSection> createState() => _PingMonitoringSectionState();
}

class _PingMonitoringSectionState extends State<PingMonitoringSection> {
  bool _showHosts = false;
  bool _saving = false;
  String? _error;

  Future<void> _set(NetworkBaseline baseline, bool on) async {
    final config = context.read<AppConfigState>();
    setState(() {
      _saving = true;
      _error = null;
    });
    List<ValidationIssue> issues;
    try {
      issues = await config.edit(
        (c) => withPingMonitoring(c, baseline, on: on),
      );
    } on Object {
      issues = const [ValidationIssue('', 'The setting could not be saved.')];
    }
    if (!mounted) return;
    setState(() {
      _saving = false;
      _error = issues.isEmpty
          ? null
          : issues.map((i) => i.message).toSet().join(' ');
    });
    Announcer.announceNow(
      context,
      _error ?? (on ? 'Ping monitoring on.' : 'Ping monitoring off.'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final config = context.watch<AppConfigState>().config;
    final baseline = widget.baseline;
    if (baseline == null) {
      return const SectionCard(
        title: 'Ping monitoring',
        children: [
          InlineNote(
            text:
                'Save a baseline first. Ping monitoring watches the baseline '
                'hosts that no other source reports.',
          ),
        ],
      );
    }
    final monitored = monitoredEntries(baseline);
    final retired = baseline.entries.where((e) => e.retired).length;
    final covered = baseline.entries
        .where((e) => !e.retired && e.isCovered)
        .length;
    final source = pingSourceFor(config, baseline);
    final on = source != null && source.enabled;
    return SectionCard(
      title: 'Ping monitoring',
      trailing: on
          ? const StatusChip(
              label: 'Monitoring on',
              icon: Icons.monitor_heart_outlined,
              tone: Tone.good,
            )
          : const StatusChip(
              label: 'Monitoring off',
              icon: Icons.toggle_off_outlined,
              tone: Tone.neutral,
            ),
      children: [
        Text(
          '${formatCount(monitored.length)} of '
          '${countOf(baseline.entries.length, 'host')} in '
          '${baseline.label ?? baseline.id} are monitored. '
          '${formatCount(covered)} are covered by another source and '
          '${formatCount(retired)} are retired.',
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Monitor these hosts by ping'),
          subtitle: Text(
            source == null
                ? 'Adds a ping source that checks them on each polling cycle.'
                : 'Uses the source ${source.label}.',
          ),
          value: on,
          onChanged: _saving ? null : (v) => _set(baseline, v),
        ),
        if (_error case final e?) InlineNote.error(e),
        if (monitored.isNotEmpty) ...[
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: TextButton(
              onPressed: () => setState(() => _showHosts = !_showHosts),
              child: Text(
                _showHosts
                    ? 'Hide the monitored hosts'
                    : 'Show the ${countOf(monitored.length, 'monitored host')}',
              ),
            ),
          ),
          if (_showHosts)
            SortableTable<BaselineEntry>(
              rowKey: (e) => e.ip,
              initialSortColumn: 0,
              rows: monitored.take(500).toList(),
              columns: [
                TableColumnSpec(
                  label: 'IP address',
                  cell: (e) => Text(e.ip),
                  compare: (a, b) => compareIp(a.ip, b.ip),
                ),
                TableColumnSpec(
                  label: 'Hostname',
                  cell: (e) => Text(e.hostname ?? 'Not found'),
                  compare: (a, b) => compareText(a.hostname, b.hostname),
                ),
                TableColumnSpec(
                  label: 'Vendor',
                  cell: (e) => Text(e.ouiVendor ?? 'Unknown'),
                  compare: (a, b) => compareText(a.ouiVendor, b.ouiVendor),
                ),
              ],
            ),
        ],
      ],
    );
  }
}

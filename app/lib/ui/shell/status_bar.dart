// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../widgets/status_chip.dart';
import '../widgets/time_text.dart';
import 'shell_models.dart';

/// The bar above every screen: how current the data is, a control to pause
/// updates (WCAG 2.2.2), and the open incident, if any.
///
/// It takes plain values and callbacks, so it can be tested and reused
/// without the app state. The freshness chip and the incident banner are
/// live regions, so screen readers hear when they change (WCAG 4.1.3),
/// unless [liveRegions] is false (the "Announce changes" setting is off).
/// The pause button is the first control after the chip. While [paused],
/// the chip reads "Paused" whatever [freshness] says, so it never claims
/// the frozen data is live.
class StatusBar extends StatelessWidget {
  /// Creates the bar.
  const StatusBar({
    super.key,
    required this.freshness,
    required this.lastUpdated,
    required this.paused,
    required this.onPause,
    required this.onResume,
    this.incident,
    this.onOpenIncident,
    this.liveRegions = true,
  });

  /// How current the data is.
  final FreshnessState freshness;

  /// When the data was last updated, or null.
  final DateTime? lastUpdated;

  /// Whether updates are paused; shows "Resume updates" instead of "Pause
  /// updates".
  final bool paused;

  /// Called by "Pause updates".
  final VoidCallback onPause;

  /// Called by "Resume updates".
  final VoidCallback onResume;

  /// The open incident, or null for no banner.
  final OpenIncidentSummary? incident;

  /// Called by "Open incident".
  final VoidCallback? onOpenIncident;

  /// Whether the freshness chip and the incident banner are live regions.
  /// The shell turns them off with the "Announce changes" setting.
  final bool liveRegions;

  /// The banner text, such as "Incident active since 10:05 - 23 rooms
  /// affected".
  static String incidentText(OpenIncidentSummary incident, TimeText time) {
    final state = incidentStateSpec(incident.state).label.toLowerCase();
    final rooms = plural(incident.roomsAffected, 'room');
    return 'Incident $state since ${time.clock(incident.since)}'
        ' - $rooms affected';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final time = TimeText.of(context);
    final updated = lastUpdated;
    final open = incident;
    final shown = paused ? FreshnessState.paused : freshness;
    return Material(
      color: cs.surfaceContainer,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Semantics(
                  liveRegion: liveRegions,
                  container: true,
                  child: StatusChip.spec(
                    freshnessSpec(shown),
                    key: const ValueKey('freshness-chip'),
                  ),
                ),
                paused
                    ? FilledButton.tonalIcon(
                        onPressed: onResume,
                        icon: const Icon(Icons.play_arrow),
                        label: const Text('Resume updates'),
                      )
                    : OutlinedButton.icon(
                        onPressed: onPause,
                        icon: const Icon(Icons.pause),
                        label: const Text('Pause updates'),
                      ),
                if (updated != null)
                  Text(
                    paused
                        ? 'Showing data from ${time.clockSeconds(updated)}'
                        : 'Updated ${time.clockSeconds(updated)}',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  )
                else if (shown == FreshnessState.notConfigured)
                  Text(
                    'No data sources are set up.',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  )
                else
                  Text(
                    'No data yet',
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          if (open != null)
            _IncidentBanner(
              incident: open,
              onOpen: onOpenIncident,
              liveRegion: liveRegions,
            ),
        ],
      ),
    );
  }
}

class _IncidentBanner extends StatelessWidget {
  const _IncidentBanner({
    required this.incident,
    required this.onOpen,
    required this.liveRegion,
  });

  final OpenIncidentSummary incident;
  final VoidCallback? onOpen;
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final spec = incidentStateSpec(incident.state);
    final (bg, fg) = toneColors(cs, spec.tone);
    final active = incident.state != IncidentState.closed;
    return Container(
      key: const ValueKey('incident-banner'),
      decoration: BoxDecoration(
        color: bg,
        border: Border(
          top: BorderSide(color: toneBorder(cs, spec.tone)),
          bottom: BorderSide(color: toneBorder(cs, spec.tone)),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Wrap(
        spacing: 12,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Semantics(
            liveRegion: liveRegion,
            container: true,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(child: Icon(spec.icon, color: fg)),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    StatusBar.incidentText(incident, TimeText.of(context)),
                    style: TextStyle(color: fg, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
          ),
          if (active && onOpen != null)
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: fg,
                foregroundColor: bg,
              ),
              onPressed: onOpen,
              child: const Text('Open incident'),
            ),
        ],
      ),
    );
  }
}

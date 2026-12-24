import 'package:adr_core/adr_core.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../widgets/status_chip.dart';
import '../../widgets/time_text.dart';

/// Small formatting helpers and widgets shared by the network sections.

/// "4,094".
String formatCount(int value) => NumberFormat.decimalPattern().format(value);

/// "1 host" or "4,094 hosts", with thousands separators.
String countOf(int count, String noun, [String? pluralNoun]) =>
    '${formatCount(count)} ${count == 1 ? noun : (pluralNoun ?? '${noun}s')}';

/// The usable host addresses in [network]: every address except the
/// network and broadcast addresses (both addresses of a /31, the single
/// address of a /32).
int hostCountOf(Ipv4Cidr network) =>
    network.prefixLength >= 31 ? network.size : network.size - 2;

/// The usable host addresses of [subnets], each counted once when subnets
/// overlap. Invalid subnets and subnets larger than a /16 (never swept)
/// are left out. Works on address ranges, so it stays fast for /16s.
int distinctHostCount(Iterable<SubnetSpec> subnets) {
  final ranges = <(int, int)>[];
  for (final s in subnets) {
    final n = s.network;
    if (n == null || n.prefixLength < 16) continue;
    ranges.add(
      n.prefixLength >= 31
          ? (n.network, n.network + n.size - 1)
          : (n.network + 1, n.network + n.size - 2),
    );
  }
  ranges.sort((a, b) => a.$1.compareTo(b.$1));
  var total = 0;
  int? start, end;
  for (final (from, to) in ranges) {
    if (end != null && from <= end + 1) {
      if (to > end) end = to;
      continue;
    }
    if (start != null) total += end! - start + 1;
    start = from;
    end = to;
  }
  if (start != null) total += end! - start + 1;
  return total;
}

/// Whether [network] is larger than a /20 and needs explicit confirmation.
bool isLargeSubnet(Ipv4Cidr network) => network.prefixLength < 20;

/// Orders dotted-quad addresses numerically; invalid ones sort first.
int compareIp(String a, String b) =>
    (Ipv4.parse(a) ?? -1).compareTo(Ipv4.parse(b) ?? -1);

/// Orders optional text, with empty values last.
int compareText(String? a, String? b) {
  if (a == null || a.isEmpty) return (b == null || b.isEmpty) ? 0 : 1;
  if (b == null || b.isEmpty) return -1;
  return a.toLowerCase().compareTo(b.toLowerCase());
}

/// "3 ms" or "0.4 ms", or a dash when there is no round trip.
String roundTripText(Duration? roundTrip) {
  if (roundTrip == null) return 'Not recorded';
  final ms = roundTrip.inMicroseconds / 1000;
  return ms < 10 ? '${ms.toStringAsFixed(1)} ms' : '${ms.round()} ms';
}

/// "23 Dec 2026, 14:05" in local time, following the 12 or 24 hour
/// setting.
String dateTimeText(BuildContext context, DateTime time) {
  final local = time.toLocal();
  return '${DateFormat('d MMM y').format(local)}, '
      '${TimeText.of(context).clock(local)}';
}

/// About how long a sweep of [addresses] takes at [perSecond] requests per
/// second, in words ("under a minute", "about 5 minutes").
String durationEstimate(int addresses, double perSecond) {
  if (perSecond <= 0) return 'as fast as the network allows';
  final seconds = addresses / perSecond;
  if (seconds < 60) return 'under a minute';
  final minutes = (seconds / 60).round();
  return minutes == 1 ? 'about 1 minute' : 'about $minutes minutes';
}

/// A short line of text with an icon, for hints, notes and errors next to
/// the control they are about. The icon is decorative; the words carry
/// the meaning.
class InlineNote extends StatelessWidget {
  /// Creates a note.
  const InlineNote({
    super.key,
    required this.text,
    this.icon = Icons.info_outline,
    this.tone = Tone.neutral,
    this.liveRegion = false,
  });

  /// An error note, announced when it appears because it follows the
  /// commander's own action.
  const InlineNote.error(this.text, {super.key})
    : icon = Icons.error_outline,
      tone = Tone.alert,
      liveRegion = true;

  /// The words.
  final String text;

  /// The decorative icon.
  final IconData icon;

  /// [Tone.alert] draws the text in the error colour; anything else uses
  /// the secondary text colour.
  final Tone tone;

  /// Whether screen readers hear the note when it appears.
  final bool liveRegion;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final color = tone == Tone.alert ? cs.error : cs.onSurfaceVariant;
    return Semantics(
      container: true,
      liveRegion: liveRegion,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(child: Icon(icon, size: 20, color: color)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(text, style: TextStyle(color: color)),
            ),
          ],
        ),
      ),
    );
  }
}

/// A button in a list or table row. The visible [label] ("Accept") is the
/// start of the spoken name, which adds the row ("Accept 10.9.0.3"), so
/// voice control and screen readers agree (WCAG 2.5.3).
class RowAction extends StatelessWidget {
  /// Creates the button.
  const RowAction({
    super.key,
    required this.label,
    required this.target,
    required this.onPressed,
    this.icon,
    this.filled = false,
  });

  /// The visible word.
  final String label;

  /// What the action applies to, added to the spoken name.
  final String target;

  /// Called on press; null disables the button.
  final VoidCallback? onPressed;

  /// An optional icon before the label.
  final IconData? icon;

  /// Whether to use the filled style for the main action of the row.
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final text = Text(label, semanticsLabel: '$label $target');
    final iconWidget = icon == null ? null : Icon(icon);
    if (filled) {
      return iconWidget == null
          ? FilledButton.tonal(onPressed: onPressed, child: text)
          : FilledButton.tonalIcon(
              onPressed: onPressed,
              icon: iconWidget,
              label: text,
            );
    }
    return iconWidget == null
        ? OutlinedButton(onPressed: onPressed, child: text)
        : OutlinedButton.icon(
            onPressed: onPressed,
            icon: iconWidget,
            label: text,
          );
  }
}

/// The width for a text field: [base] logical pixels at 100% text, grown
/// with the text size so its label is never cut off, and never wider than
/// [available].
double fieldWidth(BuildContext context, double available, [double base = 280]) {
  final scale = MediaQuery.textScalerOf(context).scale(1);
  final wanted = base * (scale < 1 ? 1 : scale);
  return wanted < available ? wanted : available;
}

/// Lays out text fields side by side, each [fieldWidth] wide, wrapping
/// onto new lines when space runs out.
class FieldRow extends StatelessWidget {
  /// Creates the row.
  const FieldRow({super.key, required this.children, this.base = 280});

  /// The fields.
  final List<Widget> children;

  /// The width of each field at 100% text.
  final double base;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = fieldWidth(context, constraints.maxWidth, base);
      return Wrap(
        spacing: 16,
        runSpacing: 16,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}

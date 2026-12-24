import 'dart:math' as math;

import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../../services/osm/overpass_client.dart';
import '../../widgets/status_chip.dart';

/// What the wizard remembers between steps while it is open. Nothing here
/// is secret; the configuration itself is saved through the state objects.
class SetupSession {
  /// The campus area chosen in the campus step, used for the building
  /// import.
  GeoBounds? area;
}

/// A text block with an icon, for notes and warnings next to controls.
///
/// The icon is decorative; the words carry the meaning (WCAG 1.4.1).
class WizardNote extends StatelessWidget {
  /// Creates a note.
  const WizardNote({
    super.key,
    required this.text,
    this.icon = Icons.info_outline,
    this.tone = Tone.neutral,
    this.title,
  });

  /// The note.
  final String text;

  /// An optional bold first line, such as "Warning".
  final String? title;

  /// The icon before the text.
  final IconData icon;

  /// The colour family of the border and icon.
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (bg, fg) = toneColors(cs, tone);
    final plain = tone == Tone.neutral;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: plain ? cs.surfaceContainerLow : bg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: plain ? cs.outline : toneBorder(cs, tone)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ExcludeSemantics(child: Icon(icon, color: plain ? cs.onSurface : fg)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title case final title?)
                  Text(
                    title,
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      color: plain ? cs.onSurface : fg,
                    ),
                  ),
                Text(text, style: TextStyle(color: plain ? cs.onSurface : fg)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A row of buttons that wraps onto more lines when space is short.
class ButtonRow extends StatelessWidget {
  /// Creates the row.
  const ButtonRow({super.key, required this.children});

  /// The buttons, in reading and focus order.
  final List<Widget> children;

  @override
  Widget build(BuildContext context) =>
      Wrap(spacing: 12, runSpacing: 8, children: children);
}

/// Vertical space between blocks of a step.
const Widget gap = SizedBox(height: 16);

/// Smaller vertical space between related lines.
const Widget smallGap = SizedBox(height: 8);

/// The words, icon and tone for a connection test result.
///
/// The result is said in words: connected, could not reach, sign-in
/// rejected or misconfigured. It never guesses at a cause.
StatusSpec testResultSpec(SourceStatus status) => switch (status) {
  SourceStatus.ok => const StatusSpec(
    'Connected',
    Icons.check_circle_outline,
    Tone.good,
  ),
  SourceStatus.degraded => const StatusSpec(
    'Connected, partial data',
    Icons.warning_amber,
    Tone.attention,
  ),
  SourceStatus.unreachable => const StatusSpec(
    'Could not reach',
    Icons.cloud_off,
    Tone.alert,
  ),
  SourceStatus.authFailed => const StatusSpec(
    'Sign-in rejected',
    Icons.lock_outline,
    Tone.alert,
  ),
  SourceStatus.misconfigured => const StatusSpec(
    'Misconfigured',
    Icons.settings_outlined,
    Tone.alert,
  ),
  SourceStatus.disabled => const StatusSpec(
    'Turned off',
    Icons.toggle_off_outlined,
    Tone.neutral,
  ),
  SourceStatus.neverRun => const StatusSpec(
    'Not tested',
    Icons.schedule,
    Tone.neutral,
  ),
};

/// One sentence describing a connection test result.
String testResultSentence(SourceHealth health) {
  final base = switch (health.status) {
    SourceStatus.ok => 'The connection test passed.',
    SourceStatus.degraded => 'The server answered with partial data.',
    SourceStatus.unreachable => 'The app could not reach the server.',
    SourceStatus.authFailed => 'The server rejected the sign-in.',
    SourceStatus.misconfigured => 'The settings are not valid.',
    SourceStatus.disabled => 'The source is turned off.',
    SourceStatus.neverRun => 'The source has not been tested.',
  };
  final detail = health.message?.trim();
  return detail == null || detail.isEmpty ? base : '$base $detail';
}

/// How [kind] has been tested, in words. Never claims a live test that
/// has not been recorded (CLAUDE.md, rule 7).
StatusSpec testingStatusSpec(SourceKind kind) => switch (kind) {
  SourceKind.gve || SourceKind.avsm => const StatusSpec(
    'Available for live testing; verification in progress',
    Icons.pending_outlined,
    Tone.neutral,
  ),
  SourceKind.netdisco || SourceKind.astra => const StatusSpec(
    'Built from vendor docs; tested against mock servers only',
    Icons.science_outlined,
    Tone.attention,
  ),
  SourceKind.ping => const StatusSpec(
    'Runs on this PC',
    Icons.computer,
    Tone.neutral,
  ),
  SourceKind.scheduleFile => const StatusSpec(
    'Reads a file on this PC',
    Icons.description_outlined,
    Tone.neutral,
  ),
  _ => const StatusSpec(
    'Not supported in this version',
    Icons.help_outline,
    Tone.neutral,
  ),
};

/// What sources of [kind] read, in one sentence.
String kindDescription(SourceKind kind) => switch (kind) {
  SourceKind.gve =>
    'Extron Global Viewer Enterprise: rooms, devices and controllers. '
        'Signs in with a read-only account.',
  SourceKind.avsm =>
    'AV-System-Metrics v2: room and device status with live updates. '
        'Uses an API token.',
  SourceKind.netdisco =>
    'NetDisco network inventory: MAC and IP addresses and switch ports. '
        'Uses an API key or a sign-in.',
  SourceKind.ping =>
    'Pings the devices of a saved network baseline from this PC.',
  SourceKind.astra =>
    "Astra Schedule 8: today's room bookings. Signs in with a read-only "
        'account.',
  SourceKind.scheduleFile =>
    "A CSV or iCalendar (ICS) export of today's schedule, read from a file.",
  _ => 'This version of the app cannot read this kind of source.',
};

/// Checks a server address. Returns an error sentence, or null when it is
/// usable: `https`, with a server name. Plain `http` is accepted only for
/// this computer (loopback), as the configuration check does.
String? checkServerAddress(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 'Enter the server address.';
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme) {
    return 'Enter a full address that starts with https://.';
  }
  if (uri.host.isEmpty) {
    return 'Include the server name, such as https://server.tallowmere.example.';
  }
  // The address is saved in the configuration and shown on screen, so it
  // must not carry a user name, password or token.
  if (uri.userInfo.isNotEmpty) {
    return 'Leave the user name and password out of the address. Enter '
        'them in their own fields.';
  }
  if (uri.hasQuery || uri.hasFragment) {
    return 'Leave out anything after "?" or "#" in the address.';
  }
  if (uri.scheme == 'https') return null;
  if (uri.scheme == 'http' && isLoopbackHost(uri.host)) return null;
  return 'Use an https:// address.';
}

/// Whether [host] names this computer.
bool isLoopbackHost(String host) {
  final h = host.toLowerCase();
  return h == 'localhost' ||
      h == '::1' ||
      h == '[::1]' ||
      RegExp(r'^127\.\d{1,3}\.\d{1,3}\.\d{1,3}$').hasMatch(h);
}

/// Splits [text] on commas and new lines, trimming and dropping blanks.
List<String> splitList(String text) => [
  for (final part in text.split(RegExp(r'[,\n\r]')))
    if (part.trim().isNotEmpty) part.trim(),
];

/// Splits [text] into its non-blank lines, trimmed.
List<String> splitLines(String text) => [
  for (final line in text.split(RegExp(r'\r?\n')))
    if (line.trim().isNotEmpty) line.trim(),
];

/// Reads a list option written as a list or a comma-separated string.
List<String> optionList(Object? value) => switch (value) {
  List() => [for (final v in value) '$v'],
  String() => splitList(value),
  _ => const [],
};

/// Parses a decimal degree. Returns null when [text] is not a number.
double? parseDegrees(String text) {
  final value = double.tryParse(text.trim());
  return value != null && value.isFinite ? value : null;
}

/// Checks a latitude field. Returns an error sentence or null.
String? checkLatitude(String text) {
  final v = parseDegrees(text);
  if (v == null) return 'Enter a latitude, such as 45.0012.';
  if (v < -90 || v > 90) return 'Latitude must be from -90 to 90.';
  return null;
}

/// Checks a longitude field. Returns an error sentence or null.
String? checkLongitude(String text) {
  final v = parseDegrees(text);
  if (v == null) return 'Enter a longitude, such as -120.0034.';
  if (v < -180 || v > 180) return 'Longitude must be from -180 to 180.';
  return null;
}

/// Formats a coordinate for a text field or a sentence.
String formatDegrees(double value) => value.toStringAsFixed(6);

/// Formats [point] as "lat, lon".
String formatPoint(GeoPoint point) =>
    '${formatDegrees(point.lat)}, ${formatDegrees(point.lon)}';

/// Formats [area] as words.
String formatArea(GeoBounds area) =>
    'South-west corner ${formatDegrees(area.south)}, '
    '${formatDegrees(area.west)}; north-east corner '
    '${formatDegrees(area.north)}, ${formatDegrees(area.east)}';

/// The centre of [area].
GeoPoint areaCenter(GeoBounds area) =>
    GeoPoint((area.south + area.north) / 2, (area.west + area.east) / 2);

/// A map zoom level that shows [area].
double zoomFor(GeoBounds area) {
  final span = math.max(area.north - area.south, area.east - area.west);
  if (span <= 0) return 16;
  final zoom = math.log(360 / span) / math.ln2;
  return zoom.clamp(12, 18).floorToDouble();
}

/// A first guess at the campus area: around the buildings' outlines when
/// they fit a campus, else a small box around the campus centre.
GeoBounds? initialArea(AppConfig config) {
  final points = [
    for (final b in config.buildings) ...b.outline,
    for (final b in config.buildings) ?b.entrance,
  ];
  if (points.isNotEmpty) {
    final around = GeoBounds.around(points);
    if (around.problem == null) return around;
  }
  final center = config.campus?.center;
  if (center == null) return null;
  const half = 0.005;
  return GeoBounds(
    south: center.lat - half,
    west: center.lon - half,
    north: center.lat + half,
    east: center.lon + half,
  );
}

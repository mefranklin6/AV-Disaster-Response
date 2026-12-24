import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';

import '../../shell/destinations.dart';
import '../../widgets/fact_row.dart';
import '../../widgets/heading.dart';
import '../../widgets/section_card.dart';
import 'settings_form.dart';

/// What the app sends over the network, in plain words. Keep it in step
/// with docs/security/network-calls.md and with the code: every outbound
/// call is one of these.
const List<String> networkCalls = [
  'Requests to the data sources you set up (Extron GVE, '
      'AV-System-Metrics, NetDisco and Astra Schedule): read-only polling '
      'and connection tests, and signing in where a source needs it. A '
      'NetDisco source set to sign in with a user name and password is '
      'also signed out again. Nothing on a source is ever changed.',
  'Pings and reverse DNS lookups for the subnets you sweep, and regular '
      "pings of a saved baseline's hosts when ping monitoring is on.",
  "ARP lookups on this computer's own subnet during a sweep, to read "
      'hardware addresses.',
  'Map tiles while a map is on screen: from OpenStreetMap unless you set '
      'another tile server. You can turn map tiles off with "Map tiles" on '
      'the Map page.',
  'Building outlines from the OpenStreetMap Overpass API, only during '
      'setup, when you fetch buildings.',
  'The IEEE MAC vendor lists, only when you ask to download them.',
];

/// "About": version, license, open-source licenses and what the app sends
/// over the network.
class AboutSection extends StatelessWidget {
  /// Creates the section.
  const AboutSection({super.key});

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      title: 'About',
      children: [
        FactRow(label: 'App', value: appName),
        const FactRow(label: 'Version', value: adrVersion),
        const FactRow(label: 'License', value: 'MIT License'),
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton.icon(
            onPressed: () => showLicensePage(
              context: context,
              applicationName: appName,
              applicationVersion: adrVersion,
              applicationLegalese: 'MIT License',
            ),
            icon: const Icon(Icons.description_outlined),
            label: const Text('View open-source licenses'),
          ),
        ),
        const SizedBox(height: 16),
        const Heading('What the app sends over the network', level: 3),
        const SizedBox(height: 8),
        for (final (i, line) in networkCalls.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text('${i + 1}. $line'),
          ),
        const SizedBox(height: 8),
        const SettingsNote(
          'The app sends no telemetry or usage data and does not check for '
          'updates.',
        ),
      ],
    );
  }
}

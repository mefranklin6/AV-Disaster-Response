// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'package:material_ui/material_ui.dart';

import '../../../state/ui_prefs.dart';
import '../../widgets/section_card.dart';

/// The "Display and accessibility" settings: theme, high contrast, text
/// size, reduce motion and change announcements.
///
/// Every control has a visible label that is also its accessible name, and
/// the text size slider reads its value as a percentage.
class AccessibilitySettings extends StatelessWidget {
  /// Creates the section for [prefs].
  const AccessibilitySettings({super.key, required this.prefs});

  /// The preferences to show and change.
  final UiPrefs prefs;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: prefs,
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final percent = (prefs.textScale * 100).round();
        return SectionCard(
          title: 'Display and accessibility',
          children: [
            Text('Theme', style: Theme.of(context).textTheme.titleSmall),
            const SizedBox(height: 8),
            Semantics(
              label: 'Theme',
              container: true,
              explicitChildNodes: true,
              child: SegmentedButton<ThemeMode>(
                segments: const [
                  ButtonSegment(
                    value: ThemeMode.system,
                    label: Text('System'),
                    icon: Icon(Icons.computer),
                  ),
                  ButtonSegment(
                    value: ThemeMode.light,
                    label: Text('Light'),
                    icon: Icon(Icons.light_mode_outlined),
                  ),
                  ButtonSegment(
                    value: ThemeMode.dark,
                    label: Text('Dark'),
                    icon: Icon(Icons.dark_mode_outlined),
                  ),
                ],
                selected: {prefs.themeMode},
                onSelectionChanged: (s) => prefs.themeMode = s.first,
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              title: const Text('High contrast'),
              subtitle: const Text(
                'Black or white backgrounds and stronger borders. The '
                'Windows contrast setting also turns this on.',
              ),
              value: prefs.highContrast,
              onChanged: (v) => prefs.highContrast = v,
            ),
            const SizedBox(height: 8),
            // The visible label; the slider below carries the same name.
            ExcludeSemantics(
              child: Text(
                'Text size: $percent%',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            Text(
              'Multiplies the Windows text size.',
              style: TextStyle(color: cs.onSurfaceVariant),
            ),
            // One node named "Text size" with a value such as "150 percent".
            MergeSemantics(
              child: Semantics(
                label: 'Text size',
                child: Slider(
                  value: prefs.textScale,
                  min: UiPrefs.minTextScale,
                  max: UiPrefs.maxTextScale,
                  divisions: 10,
                  semanticFormatterCallback: (v) =>
                      '${(v * 100).round()} percent',
                  onChanged: (v) => prefs.textScale = v,
                ),
              ),
            ),
            SwitchListTile(
              title: const Text('Reduce motion'),
              subtitle: const Text(
                'Turns animations off. The Windows animation setting also '
                'turns them off.',
              ),
              value: prefs.reduceMotion,
              onChanged: (v) => prefs.reduceMotion = v,
            ),
            SwitchListTile(
              title: const Text('Announce changes'),
              subtitle: const Text(
                'Screen readers hear a short summary of changes at most '
                'every 10 seconds. Nothing is announced while updates are '
                'paused.',
              ),
              value: prefs.announceChanges,
              onChanged: (v) => prefs.announceChanges = v,
            ),
          ],
        );
      },
    );
  }
}

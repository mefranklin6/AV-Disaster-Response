import 'package:material_ui/material_ui.dart';

import '../../../state/desktop_state.dart';
import '../../widgets/section_card.dart';
import 'settings_form.dart';

/// "Desktop": start with Windows, keep running in the tray, notifications.
/// Each switch applies at once.
class DesktopSection extends StatelessWidget {
  /// Creates the section for [desktop].
  const DesktopSection({super.key, required this.desktop});

  /// The desktop options.
  final DesktopState desktop;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: desktop,
      builder: (context, _) => SectionCard(
        title: 'Desktop',
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Start with Windows'),
            subtitle: const Text(
              'Opens the app in the tray when you sign in to Windows.',
            ),
            value: desktop.launchAtLogin,
            onChanged: desktop.setLaunchAtLogin,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Keep running in the tray when closed'),
            subtitle: const Text(
              'Monitoring carries on after the window closes. Quit from the '
              'tray menu.',
            ),
            value: desktop.closeToTray,
            onChanged: desktop.setCloseToTray,
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Desktop notifications'),
            subtitle: const Text(
              'Short Windows notifications when a source fails or recovers, '
              'or an incident is suggested. They show counts only.',
            ),
            value: desktop.notificationsEnabled,
            onChanged: desktop.setNotificationsEnabled,
          ),
          if (desktop.lastError case final e?) ...[
            const SizedBox(height: 8),
            SettingsMessage(e, isError: true),
          ],
        ],
      ),
    );
  }
}

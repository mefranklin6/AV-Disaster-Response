import 'package:material_ui/material_ui.dart';

import '../../widgets/section_card.dart';
import '../../widgets/status_chip.dart';
import 'network_format.dart';

/// The warning shown before any sweep, with the sign-off checkbox that
/// must be ticked before the first sweep.
class ScanWarningSection extends StatelessWidget {
  /// Creates the section.
  const ScanWarningSection({
    super.key,
    required this.acknowledgedAt,
    required this.loaded,
    required this.onChanged,
    this.error,
  });

  /// The warning text.
  static const String warning =
      'Scanning subnets can trigger security alerts. Get sign-off from your '
      'network and security team first.';

  /// The checkbox label.
  static const String checkboxLabel =
      'I have sign-off from the network and security team to scan these '
      'subnets';

  /// When sign-off was confirmed, or null.
  final DateTime? acknowledgedAt;

  /// Whether the saved sign-off has been read yet.
  final bool loaded;

  /// Called with the new checkbox value.
  final ValueChanged<bool> onChanged;

  /// Why saving the sign-off failed, or null.
  final String? error;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final at = acknowledgedAt;
    return SectionCard(
      title: 'Before you scan',
      trailing: at == null
          ? const StatusChip(
              label: 'Sign-off needed',
              icon: Icons.gpp_maybe_outlined,
              tone: Tone.attention,
            )
          : const StatusChip(
              label: 'Sign-off confirmed',
              icon: Icons.verified_user_outlined,
              tone: Tone.good,
            ),
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ExcludeSemantics(
              child: Icon(Icons.warning_amber, color: cs.onSurface),
            ),
            const SizedBox(width: 8),
            const Expanded(child: Text(warning)),
          ],
        ),
        const SizedBox(height: 8),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: at != null,
          onChanged: loaded ? (v) => onChanged(v ?? false) : null,
          title: const Text(checkboxLabel),
          subtitle: Text(
            at == null
                ? 'Required before the first sweep. Saved on this computer.'
                : 'Confirmed on ${dateTimeText(context, at)}.',
          ),
        ),
        if (error case final error?) InlineNote.error(error),
      ],
    );
  }
}

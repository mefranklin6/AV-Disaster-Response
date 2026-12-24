import 'package:adr_netscan/adr_netscan.dart' show OuiDownloader;
import 'package:file_selector/file_selector.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../services/scan_service.dart';
import '../../../state/scan_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/section_card.dart';
import '../../widgets/status_chip.dart';
import 'network_format.dart';

/// Picks a vendor list file and returns its path, or null when cancelled.
typedef VendorFilePicker = Future<String?> Function();

/// The system "Open" dialog for CSV files.
Future<String?> pickCsvFile() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(label: 'CSV files', extensions: ['csv']),
    ],
    confirmButtonText: 'Load vendor list',
  );
  return file?.path;
}

/// What a vendor list download that worked says: how many entries are
/// loaded, and how many of the files had not changed since the last
/// download (so were not downloaded again).
String downloadDoneText(int entries, int unchanged) {
  final count = countOf(entries, 'entry', 'entries');
  final files = OuiDownloader.registries.length;
  if (unchanged >= files) {
    return 'The vendor list is already up to date: $count.';
  }
  if (unchanged == 0) return 'Vendor list downloaded: $count.';
  return 'Vendor list downloaded: $count. '
      '${formatCount(unchanged)} of ${formatCount(files)} files had not '
      'changed, so they were not downloaded again.';
}

/// The IEEE MAC vendor list: whether it is saved and how, and the two ways
/// to get it (download from the IEEE, or load a file downloaded
/// elsewhere).
class VendorListSection extends StatefulWidget {
  /// Creates the section.
  const VendorListSection({super.key, this.pickFile = pickCsvFile});

  /// Picks the file for "Load from file".
  final VendorFilePicker pickFile;

  /// The note under the download button.
  static const String downloadNote =
      'Downloads the public vendor list files from standards-oui.ieee.org. '
      'Nothing about this computer or your network is sent.';

  @override
  State<VendorListSection> createState() => _VendorListSectionState();
}

class _VendorListSectionState extends State<VendorListSection> {
  final FocusNode _downloadFocus = FocusNode(
    debugLabel: 'Download vendor list',
  );
  final FocusNode _loadFocus = FocusNode(debugLabel: 'Load vendor list file');
  OuiSaved? _saved;
  String? _pickerError;
  String? _done;

  @override
  void initState() {
    super.initState();
    _refreshDate();
  }

  @override
  void dispose() {
    _downloadFocus.dispose();
    _loadFocus.dispose();
    super.dispose();
  }

  /// Both buttons are disabled while an action runs, which takes focus
  /// off the one just pressed. Puts it back on [node] when the action
  /// ends, if it was there, so keyboard and screen reader users keep their
  /// place.
  void _restoreFocus(FocusNode node, bool hadFocus) {
    if (!hadFocus || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && node.canRequestFocus) node.requestFocus();
    });
  }

  Future<void> _refreshDate() async {
    try {
      final saved = await context.read<ScanState>().ouiSavedAt();
      if (mounted) setState(() => _saved = saved);
    } on Object {
      // The date is a convenience; the entry count still shows.
    }
  }

  Future<void> _download() async {
    final scan = context.read<ScanState>();
    if (scan.ouiBusy) return;
    final hadFocus = _downloadFocus.hasFocus;
    setState(() {
      _pickerError = null;
      _done = null;
    });
    // Every IEEE registry, so smaller blocks (MA-M, MA-S, IAB) get names
    // too. A failed file does not stop the others.
    final failed = await scan.downloadAllOui();
    if (!mounted) return;
    final error = scan.ouiError;
    final done = failed.isEmpty && error == null
        ? downloadDoneText(scan.oui.length, scan.ouiUnchanged.length)
        : null;
    setState(() => _done = done);
    Announcer.announceNow(context, error ?? done ?? ScanState.downloadFailed);
    _restoreFocus(_downloadFocus, hadFocus);
    await _refreshDate();
  }

  Future<void> _load() async {
    final scan = context.read<ScanState>();
    if (scan.ouiBusy) return;
    final hadFocus = _loadFocus.hasFocus;
    setState(() {
      _pickerError = null;
      _done = null;
    });
    final String? path;
    try {
      path = await widget.pickFile();
    } on Object {
      if (mounted) {
        setState(() => _pickerError = 'The file picker could not be opened.');
      }
      return;
    }
    if (path == null || !mounted) return;
    final result = await scan.importOuiFile(path);
    if (!mounted) return;
    final message = result == null
        ? scan.ouiError ?? 'The file could not be loaded.'
        : 'Loaded ${countOf(result.entries, 'vendor entry', 'vendor entries')}'
              ' as ${result.fileName}.';
    setState(() => _done = result == null ? null : message);
    Announcer.announceNow(context, message);
    _restoreFocus(_loadFocus, hadFocus);
    await _refreshDate();
  }

  String _statusText(BuildContext context, int entries) {
    final saved = _saved;
    final count = countOf(entries, 'entry', 'entries');
    if (entries == 0) {
      return 'Not downloaded. Vendor names stay blank until a list is loaded.';
    }
    if (saved == null) return '$count loaded.';
    final when = dateTimeText(context, saved.at);
    return switch (saved.origin) {
      OuiOrigin.downloaded => 'Downloaded on $when, $count.',
      OuiOrigin.file => 'Loaded from a file on $when, $count.',
      OuiOrigin.unknown => 'Saved on $when, $count.',
    };
  }

  @override
  Widget build(BuildContext context) {
    final (downloading, importing, entries, ouiError) = context
        .select<ScanState, (bool, bool, int, String?)>(
          (s) => (s.downloadingOui, s.importingOui, s.oui.length, s.ouiError),
        );
    final busy = downloading || importing;
    return SectionCard(
      title: 'MAC vendor list',
      trailing: entries == 0
          ? const StatusChip(
              label: 'Not downloaded',
              icon: Icons.cloud_download_outlined,
              tone: Tone.neutral,
            )
          : const StatusChip(
              label: 'Loaded',
              icon: Icons.check_circle_outline,
              tone: Tone.good,
            ),
      children: [
        const Text(
          'The IEEE list names the maker of each MAC address. The app never '
          'downloads it on its own.',
        ),
        const SizedBox(height: 8),
        Text(_statusText(context, entries)),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              focusNode: _downloadFocus,
              onPressed: busy ? null : _download,
              icon: const Icon(Icons.download),
              label: const Text('Download vendor list from IEEE'),
            ),
            OutlinedButton.icon(
              focusNode: _loadFocus,
              onPressed: busy ? null : _load,
              icon: const Icon(Icons.upload_file),
              label: const Text('Load from file'),
            ),
          ],
        ),
        const InlineNote(text: VendorListSection.downloadNote),
        if (downloading)
          const InlineNote(
            text: 'Downloading the vendor list.',
            icon: Icons.downloading,
          ),
        if (importing)
          const InlineNote(
            text: 'Loading the vendor list file.',
            icon: Icons.hourglass_empty,
          ),
        if (_done case final done?)
          InlineNote(text: done, icon: Icons.check_circle_outline),
        if (_pickerError ?? ouiError case final error?) InlineNote.error(error),
      ],
    );
  }
}

import 'package:adr_core/adr_core.dart';
import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../../state/scan_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/screen_body.dart';
import 'baseline_section.dart';
import 'ping_monitoring_section.dart';
import 'scan_warning_section.dart';
import 'subnets_section.dart';
import 'sweep_section.dart';
import 'vendor_list_section.dart';

/// The Network page: the subnets to sweep, sweeps with progress and
/// results, the saved network baseline and its comparison with the last
/// sweep, the MAC vendor list, and ping monitoring of baseline hosts.
///
/// Sweeps stay disabled until the commander confirms network-team
/// sign-off, which is saved on this computer. Reads [ScanState] and
/// [AppConfigState]; without them it shows that the network tools are not
/// available.
class NetworkScreen extends StatefulWidget {
  /// Creates the page.
  const NetworkScreen({
    super.key,
    this.headingFocusNode,
    this.pickVendorFile = pickCsvFile,
    this.progressInterval = const Duration(seconds: 10),
  });

  /// Lets the shell move focus to the page heading.
  final FocusNode? headingFocusNode;

  /// Picks the file for "Load from file" in the vendor list section.
  final VendorFilePicker pickVendorFile;

  /// The shortest time between two sweep progress announcements.
  final Duration progressInterval;

  @override
  State<NetworkScreen> createState() => _NetworkScreenState();
}

class _NetworkScreenState extends State<NetworkScreen> {
  ScanState? _scan;
  bool _scanResolved = false;
  DateTime? _acknowledgedAt;
  bool _ackLoaded = false;
  String? _ackError;
  String? _selectedBaselineId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_scanResolved) return;
    _scanResolved = true;
    _scan = Provider.of<ScanState?>(context, listen: false);
    _loadAcknowledgement();
  }

  Future<void> _loadAcknowledgement() async {
    final scan = _scan;
    DateTime? at;
    String? error;
    if (scan != null) {
      try {
        at = await scan.loadScanSignOff();
      } on Object {
        error = 'The saved sign-off could not be read. Confirm it again.';
      }
    }
    if (!mounted) return;
    setState(() {
      _acknowledgedAt = at;
      _ackError = error;
      _ackLoaded = true;
    });
  }

  Future<void> _setAcknowledged(bool value) async {
    final at = value ? clock.now() : null;
    final before = _acknowledgedAt;
    setState(() {
      _acknowledgedAt = at;
      _ackError = null;
    });
    try {
      await _scan?.saveScanSignOff(at);
      if (!mounted) return;
      Announcer.announceNow(
        context,
        value ? 'Sign-off confirmed. Sweeps can start.' : 'Sign-off cleared.',
      );
    } on Object {
      if (!mounted) return;
      setState(() {
        _acknowledgedAt = before;
        _ackError = 'The sign-off could not be saved. Try again.';
      });
    }
  }

  NetworkBaseline? _selected(List<NetworkBaseline> baselines) {
    for (final b in baselines) {
      if (b.id == _selectedBaselineId) return b;
    }
    // Remember the baseline shown, so a change to the list (such as a new
    // or deleted baseline) never switches the page to another one.
    final first = baselines.firstOrNull;
    _selectedBaselineId = first?.id;
    return first;
  }

  @override
  Widget build(BuildContext context) {
    final scan = Provider.of<ScanState?>(context, listen: false);
    final configState = context.watch<AppConfigState?>();
    if (scan == null || configState == null) {
      return ScreenBody(
        title: 'Network',
        headingFocusNode: widget.headingFocusNode,
        children: const [
          EmptyState(
            icon: Icons.lan_outlined,
            title: 'Network tools are not available',
            text:
                'The app\'s services are not running, so subnets, sweeps and '
                'baselines cannot be shown. Restart the app.',
          ),
        ],
      );
    }
    final baselines = configState.config.baselines;
    final baseline = _selected(baselines);
    return ScreenBody(
      title: 'Network',
      headingFocusNode: widget.headingFocusNode,
      children: [
        ScanWarningSection(
          acknowledgedAt: _acknowledgedAt,
          loaded: _ackLoaded,
          onChanged: _setAcknowledged,
          error: _ackError,
        ),
        const SizedBox(height: 16),
        const SubnetsSection(),
        const SizedBox(height: 16),
        SweepSection(
          acknowledged: _acknowledgedAt != null,
          progressInterval: widget.progressInterval,
        ),
        const SizedBox(height: 16),
        BaselineSection(
          baselines: baselines,
          baseline: baseline,
          onSelect: (id) => setState(() => _selectedBaselineId = id),
        ),
        const SizedBox(height: 16),
        VendorListSection(pickFile: widget.pickVendorFile),
        const SizedBox(height: 16),
        PingMonitoringSection(baseline: baseline),
      ],
    );
  }
}

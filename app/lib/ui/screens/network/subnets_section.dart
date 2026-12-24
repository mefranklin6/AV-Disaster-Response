import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../state/app_config_state.dart';
import '../../widgets/announcer.dart';
import '../../widgets/confirm_dialog.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/section_card.dart';
import '../../widgets/status_chip.dart';
import 'network_format.dart';

/// The subnets to sweep: add, edit and remove, with the size of each.
class SubnetsSection extends StatefulWidget {
  /// Creates the section.
  const SubnetsSection({super.key});

  @override
  State<SubnetsSection> createState() => _SubnetsSectionState();
}

class _SubnetsSectionState extends State<SubnetsSection> {
  final FocusNode _addFocus = FocusNode(debugLabel: 'Add subnet');
  String? _error;

  @override
  void dispose() {
    _addFocus.dispose();
    super.dispose();
  }

  Future<String?> _save(int? index, SubnetSpec spec) async {
    final config = context.read<AppConfigState>();
    final issues = await config.edit((c) {
      final list = [...c.subnets];
      if (index == null) {
        list.add(spec);
      } else {
        list[index] = spec;
      }
      return c.copyWith(subnets: list);
    });
    if (issues.isEmpty) return null;
    return issues.map((i) => i.message).toSet().join(' ');
  }

  Future<void> _openEditor({int? index}) async {
    final config = context.read<AppConfigState>().config;
    final saved = await showDialog<SubnetSpec>(
      context: context,
      builder: (context) => SubnetDialog(
        initial: index == null ? null : config.subnets[index],
        buildings: config.buildings,
        otherSubnets: [
          for (final (i, s) in config.subnets.indexed)
            if (i != index) s,
        ],
        onSave: (spec) => _save(index, spec),
      ),
    );
    if (saved != null && mounted) {
      setState(() => _error = null);
      Announcer.announceNow(
        context,
        index == null
            ? 'Added subnet ${saved.label}.'
            : 'Saved subnet ${saved.label}.',
      );
    }
  }

  Future<void> _remove(int index, SubnetSpec spec) async {
    final ok = await showConfirmDialog(
      context,
      title: 'Remove ${spec.label}?',
      message:
          '${spec.cidr} will no longer be swept. Saved baselines keep their '
          'hosts.',
      confirmLabel: 'Remove subnet',
      destructive: true,
    );
    if (!ok || !mounted) return;
    final config = context.read<AppConfigState>();
    final issues = await config.edit(
      (c) => c.copyWith(
        subnets: [
          for (final (i, s) in c.subnets.indexed)
            if (i != index) s,
        ],
      ),
    );
    if (!mounted) return;
    setState(
      () => _error = issues.isEmpty
          ? null
          : 'The subnet could not be removed: '
                '${issues.map((i) => i.message).toSet().join(' ')}',
    );
    if (issues.isEmpty) {
      Announcer.announceNow(context, 'Removed subnet ${spec.label}.');
      _addFocus.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final config = context.watch<AppConfigState>().config;
    final subnets = config.subnets;
    final total = distinctHostCount(subnets);
    return SectionCard(
      title: 'Subnets',
      trailing: FilledButton.icon(
        focusNode: _addFocus,
        onPressed: _openEditor,
        icon: const Icon(Icons.add),
        label: const Text('Add subnet'),
      ),
      children: [
        if (subnets.isEmpty)
          const EmptyState(
            icon: Icons.lan_outlined,
            text: 'No subnets yet. Add the subnets your AV devices use.',
          )
        else ...[
          Text(
            '${countOf(subnets.length, 'subnet')}, '
            '${countOf(total, 'host address', 'host addresses')} in '
            'all.',
          ),
          const SizedBox(height: 8),
          for (final (i, spec) in subnets.indexed) ...[
            if (i > 0) const Divider(),
            _SubnetRow(
              spec: spec,
              building: spec.buildingId == null
                  ? null
                  : config.buildingById(spec.buildingId!)?.name,
              onEdit: () => _openEditor(index: i),
              onRemove: () => _remove(i, spec),
            ),
          ],
        ],
        if (_error case final error?) InlineNote.error(error),
      ],
    );
  }
}

class _SubnetRow extends StatelessWidget {
  const _SubnetRow({
    required this.spec,
    required this.building,
    required this.onEdit,
    required this.onRemove,
  });

  final SubnetSpec spec;
  final String? building;
  final VoidCallback onEdit;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final network = spec.network;
    final size = network == null
        ? 'Not a valid IPv4 subnet'
        : countOf(hostCountOf(network), 'host');
    final where = building ?? 'No building';
    final large = network != null && isLargeSubnet(network);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 240),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(spec.label, style: Theme.of(context).textTheme.titleSmall),
                Text('${spec.cidr}, $size, $where'),
              ],
            ),
          ),
          if (large)
            const StatusChip(
              label: 'Larger than /20',
              icon: Icons.open_in_full,
              tone: Tone.attention,
            ),
          RowAction(
            label: 'Edit',
            target: spec.label,
            icon: Icons.edit_outlined,
            onPressed: onEdit,
          ),
          RowAction(
            label: 'Remove',
            target: spec.label,
            icon: Icons.delete_outline,
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}

/// Adds or edits one subnet: CIDR, name and optional building. Subnets
/// larger than a /20 need the confirmation box ticked.
///
/// Pops with the saved [SubnetSpec] after [onSave] succeeds; Escape or
/// Cancel pops with null.
class SubnetDialog extends StatefulWidget {
  /// Creates the dialog.
  const SubnetDialog({
    super.key,
    required this.initial,
    required this.buildings,
    required this.otherSubnets,
    required this.onSave,
  });

  /// The subnet being edited, or null to add one.
  final SubnetSpec? initial;

  /// The buildings to choose from.
  final List<Building> buildings;

  /// The other configured subnets, to refuse duplicates.
  final List<SubnetSpec> otherSubnets;

  /// Saves the subnet; returns an error message, or null on success.
  final Future<String?> Function(SubnetSpec spec) onSave;

  @override
  State<SubnetDialog> createState() => _SubnetDialogState();
}

class _SubnetDialogState extends State<SubnetDialog> {
  late final TextEditingController _cidr = TextEditingController(
    text: widget.initial?.cidr ?? '',
  );
  late final TextEditingController _label = TextEditingController(
    text: widget.initial?.label ?? '',
  );
  final FocusNode _cidrFocus = FocusNode(debugLabel: 'Subnet');
  final FocusNode _labelFocus = FocusNode(debugLabel: 'Subnet name');
  late String? _buildingId = widget.initial?.buildingId;
  late bool _largeConfirmed = _initialIsLarge;
  bool _submitted = false;
  bool _saving = false;
  String? _saveError;

  bool get _initialIsLarge {
    final n = widget.initial?.network;
    return n != null && isLargeSubnet(n);
  }

  @override
  void initState() {
    super.initState();
    _cidr.addListener(_changed);
    _label.addListener(_changed);
  }

  void _changed() => setState(() {});

  @override
  void dispose() {
    _cidr.dispose();
    _label.dispose();
    _cidrFocus.dispose();
    _labelFocus.dispose();
    super.dispose();
  }

  Ipv4Cidr? get _network => Ipv4Cidr.tryParse(_cidr.text);

  String? get _cidrError {
    final text = _cidr.text.trim();
    if (text.isEmpty) return 'Enter a subnet, such as 10.20.30.0/24.';
    if (!text.contains('/')) {
      return 'Include the prefix length, such as /24.';
    }
    final network = _network;
    if (network == null) {
      return 'Not a valid IPv4 subnet. Use the form 10.20.30.0/24.';
    }
    if (network.prefixLength < 16) {
      return 'Subnets larger than /16 are never swept.';
    }
    final duplicate = widget.otherSubnets.any((s) => s.network == network);
    if (duplicate) return '$network is already in the list.';
    return null;
  }

  String? get _labelError => _label.text.trim().isEmpty
      ? 'Enter a name, such as Science Hall AV.'
      : null;

  bool get _isLarge {
    final n = _network;
    return n != null && isLargeSubnet(n) && n.prefixLength >= 16;
  }

  String? get _largeError => _isLarge && !_largeConfirmed
      ? 'Tick the box to confirm this large subnet.'
      : null;

  Future<void> _submit() async {
    setState(() {
      _submitted = true;
      _saveError = null;
    });
    if (_cidrError != null) {
      _cidrFocus.requestFocus();
      return;
    }
    if (_labelError != null) {
      _labelFocus.requestFocus();
      return;
    }
    if (_largeError != null) return;
    final spec = SubnetSpec(
      cidr: _network.toString(),
      label: _label.text.trim(),
      buildingId: _buildingId,
    );
    setState(() => _saving = true);
    final error = await widget.onSave(spec);
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop(spec);
      return;
    }
    setState(() {
      _saving = false;
      _saveError = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final network = _network;
    final cidrError = _submitted ? _cidrError : null;
    final liveProblem = _cidr.text.trim().isNotEmpty ? _cidrError : null;
    final helper = network != null && liveProblem == null
        ? 'Network ${network.toString()}, '
              '${countOf(hostCountOf(network), 'host')}.'
        : 'Such as 10.20.30.0/24.';
    final buildingIds = {for (final b in widget.buildings) b.id};
    return AlertDialog(
      title: Semantics(
        header: true,
        child: Text(widget.initial == null ? 'Add subnet' : 'Edit subnet'),
      ),
      scrollable: true,
      content: SizedBox(
        width: 480,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _cidr,
              focusNode: _cidrFocus,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Subnet (CIDR)',
                helperText: helper,
                helperMaxLines: 3,
                errorText: cidrError,
                errorMaxLines: 3,
              ),
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _label,
              focusNode: _labelFocus,
              decoration: InputDecoration(
                labelText: 'Name',
                helperText: 'Shown in lists, such as Science Hall AV.',
                helperMaxLines: 3,
                errorText: _submitted ? _labelError : null,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => _submit(),
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String?>(
              initialValue: buildingIds.contains(_buildingId)
                  ? _buildingId
                  : null,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Building (optional)',
              ),
              items: [
                const DropdownMenuItem<String?>(
                  value: null,
                  child: Text('No building'),
                ),
                for (final b in widget.buildings)
                  DropdownMenuItem<String?>(
                    value: b.id,
                    child: Text(
                      b.acronym == null ? b.name : '${b.name} (${b.acronym})',
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
              ],
              onChanged: (v) => setState(() => _buildingId = v),
            ),
            if (_isLarge) ...[
              const SizedBox(height: 16),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _largeConfirmed,
                onChanged: (v) => setState(() => _largeConfirmed = v ?? false),
                title: Text(
                  'Sweep this large subnet '
                  '(${countOf(hostCountOf(network!), 'host')})',
                ),
                subtitle: const Text(
                  'It is larger than a /20. Make sure your network and '
                  'security team expects sweeps this size.',
                ),
              ),
              if (_submitted && _largeError != null)
                InlineNote.error(_largeError!),
            ],
            if (_saveError case final error?) InlineNote.error(error),
          ],
        ),
      ),
      actions: [
        OutlinedButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(widget.initial == null ? 'Add subnet' : 'Save subnet'),
        ),
      ],
    );
  }
}

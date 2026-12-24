import 'package:adr_core/adr_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../../../services/osm/overpass_client.dart';
import '../../../../state/setup_state.dart';
import '../../../widgets/announcer.dart';
import '../../../widgets/heading.dart';
import '../../../widgets/status_chip.dart';
import '../setup_map_kit.dart';
import '../wizard_common.dart';
import 'wizard_step.dart';

/// Step 2: the campus name, its area on the map and the default shop.
///
/// Nothing is saved until the commander moves on; then the campus is
/// written through [SetupState.setCampus].
class CampusStep extends StatefulWidget {
  /// Creates the step.
  const CampusStep({super.key, required this.session, required this.kit});

  /// Remembers the chosen area for the building import.
  final SetupSession session;

  /// The map widgets.
  final SetupMapKit kit;

  @override
  State<CampusStep> createState() => CampusStepState();
}

/// The state of [CampusStep]; the wizard calls [leave] before moving on.
class CampusStepState extends State<CampusStep> implements WizardStepState {
  final _name = TextEditingController();
  final _shopLabel = TextEditingController();
  final _shopLat = TextEditingController();
  final _shopLon = TextEditingController();
  final _nameFocus = FocusNode();
  final _shopLatFocus = FocusNode();
  final _shopLonFocus = FocusNode();
  GeoBounds? _area;
  String? _nameError;
  String? _areaError;
  String? _shopLatError;
  String? _shopLonError;
  String? _saved;

  @override
  void initState() {
    super.initState();
    final config = context.read<SetupState>().config;
    final campus = config.campus;
    _name.text = campus?.name ?? '';
    final shop = campus?.defaultShop;
    _shopLabel.text = shop?.label ?? 'AV shop';
    if (shop != null) {
      _shopLat.text = formatDegrees(shop.point.lat);
      _shopLon.text = formatDegrees(shop.point.lon);
    }
    _area = widget.session.area ?? initialArea(config);
  }

  @override
  void dispose() {
    for (final c in [_name, _shopLabel, _shopLat, _shopLon]) {
      c.dispose();
    }
    _nameFocus.dispose();
    _shopLatFocus.dispose();
    _shopLonFocus.dispose();
    super.dispose();
  }

  void _setShop(GeoPoint point) {
    setState(() {
      _shopLat.text = formatDegrees(point.lat);
      _shopLon.text = formatDegrees(point.lon);
      _shopLatError = null;
      _shopLonError = null;
    });
    // A map click or the crosshair button changes fields elsewhere on the
    // page; say where the shop went (WCAG 4.1.3).
    Announcer.announceNow(context, 'Shop location: ${formatPoint(point)}.');
  }

  GeoPoint? get _shopPoint {
    final lat = parseDegrees(_shopLat.text);
    final lon = parseDegrees(_shopLon.text);
    if (lat == null || lon == null) return null;
    final p = GeoPoint(lat, lon);
    return p.isValid ? p : null;
  }

  @override
  Future<bool> leave({bool check = true}) async {
    final setup = context.read<SetupState>();
    final existing = setup.config.campus;
    final name = _name.text.trim();
    final area = _area;
    final shopBlank =
        _shopLat.text.trim().isEmpty && _shopLon.text.trim().isEmpty;
    final nameError = name.isEmpty ? 'Enter the campus name.' : null;
    final areaError = area == null && existing == null
        ? 'Choose the campus area on the map, or type its corners.'
        : area?.problem;
    final latError = shopBlank ? null : checkLatitude(_shopLat.text);
    final lonError = shopBlank ? null : checkLongitude(_shopLon.text);
    final valid =
        nameError == null &&
        areaError == null &&
        latError == null &&
        lonError == null;
    if (!check) {
      // Going back: keep valid edits, drop the rest quietly.
      if (valid) await _save(setup, existing, name, area);
      return true;
    }
    setState(() {
      _nameError = nameError;
      _areaError = areaError;
      _shopLatError = latError;
      _shopLonError = lonError;
    });
    if (_nameError != null) {
      _nameFocus.requestFocus();
      return false;
    }
    if (_areaError case final error?) {
      // The area has no single field to focus, so the problem is spoken.
      Announcer.announceNow(context, error);
      return false;
    }
    if (_shopLatError != null) {
      _shopLatFocus.requestFocus();
      return false;
    }
    if (_shopLonError != null) {
      _shopLonFocus.requestFocus();
      return false;
    }
    await _save(setup, existing, name, area);
    if (mounted) setState(() => _saved = 'Campus saved.');
    return true;
  }

  Future<void> _save(
    SetupState setup,
    Campus? existing,
    String name,
    GeoBounds? area,
  ) async {
    final shop = _shopPoint;
    final label = _shopLabel.text.trim().isEmpty
        ? 'AV shop'
        : _shopLabel.text.trim();
    final others = [...?existing?.shopLocations.skip(1)];
    final shopId = existing?.defaultShop?.id ?? 'shop';
    final center = area != null ? areaCenter(area) : existing!.center;
    final campus = Campus(
      name: name,
      center: center,
      defaultZoom: area != null ? zoomFor(area) : existing!.defaultZoom,
      shopLocations: [
        if (shop != null) NamedPlace(id: shopId, label: label, point: shop),
        ...others,
      ],
    );
    widget.session.area = area;
    if (campus != existing) await setup.setCampus(campus);
  }

  @override
  Widget build(BuildContext context) {
    final setup = context.watch<SetupState>();
    final config = setup.config;
    final area = _area;
    final shop = _shopPoint;
    final center = area != null ? areaCenter(area) : config.campus?.center;
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Name the campus, choose the area it covers on the map, and say '
          'where technicians start from.',
        ),
        gap,
        TextField(
          controller: _name,
          focusNode: _nameFocus,
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: 'Campus name (required)',
            hintText: 'Such as Example State University',
            errorText: _nameError,
          ),
          onChanged: (_) {
            if (_nameError != null) setState(() => _nameError = null);
          },
        ),
        gap,
        const Heading('Campus area', level: 3),
        smallGap,
        const Text(
          'Pan and zoom the map so it shows the whole campus, then choose '
          '"Use this view as the campus area". You can also type the '
          'corners. The building import in the next step uses this area.',
        ),
        smallGap,
        widget.kit.areaPicker(
          context,
          initialCenter: center,
          initialZoom: area != null ? zoomFor(area) : 15,
          initialArea: area,
          // A problem with the chosen area (such as one larger than a
          // campus) shows at once, next to the area text.
          onChanged: (next) => setState(() {
            _area = next;
            _areaError = next.problem;
          }),
        ),
        smallGap,
        Text(
          area == null
              ? 'Campus area: not chosen yet.'
              : 'Campus area: ${formatArea(area)}.',
        ),
        if (_areaError case final error?) ...[
          smallGap,
          Text(error, style: TextStyle(color: cs.error)),
        ],
        gap,
        const Heading('Default shop location', level: 3),
        smallGap,
        const Text(
          'Technicians start from here unless you set another start. Type '
          'the coordinates, click the map or a building on it, or choose a '
          'building in the list. Leave the coordinates blank to set it '
          'later.',
        ),
        smallGap,
        TextField(
          controller: _shopLabel,
          decoration: const InputDecoration(labelText: 'Shop name'),
        ),
        smallGap,
        Wrap(
          spacing: 12,
          runSpacing: 8,
          children: [
            SizedBox(
              width: 280,
              child: TextField(
                controller: _shopLat,
                focusNode: _shopLatFocus,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Shop latitude',
                  errorText: _shopLatError,
                ),
                onChanged: (_) => setState(() => _shopLatError = null),
              ),
            ),
            SizedBox(
              width: 280,
              child: TextField(
                controller: _shopLon,
                focusNode: _shopLonFocus,
                keyboardType: const TextInputType.numberWithOptions(
                  signed: true,
                  decimal: true,
                ),
                decoration: InputDecoration(
                  labelText: 'Shop longitude',
                  errorText: _shopLonError,
                ),
                onChanged: (_) => setState(() => _shopLonError = null),
              ),
            ),
          ],
        ),
        smallGap,
        ButtonRow(
          children: [
            if (area != null)
              OutlinedButton.icon(
                onPressed: () => _setShop(areaCenter(area)),
                icon: const Icon(Icons.center_focus_strong_outlined),
                label: const Text('Use the centre of the campus area'),
              ),
          ],
        ),
        if (config.buildings.isNotEmpty) ...[
          smallGap,
          _ShopBuildingPicker(
            buildings: config.buildings,
            onPicked: (b) {
              final p = b.travelPoint;
              if (p != null) _setShop(p);
            },
          ),
        ],
        // The map needs somewhere to open: the buildings, or the campus.
        if (config.buildings.isNotEmpty || shop != null || center != null) ...[
          smallGap,
          widget.kit.campusMap(
            context,
            buildings: config.buildings,
            center: shop ?? center,
            onBuildingTap: (id) {
              final p = config.buildingById(id)?.travelPoint;
              if (p != null) _setShop(p);
            },
            // Any other point on the map, such as a shop outside the
            // buildings drawn.
            onMapTap: _setShop,
            markers: [
              if (shop != null)
                (id: 'shop', point: shop, label: _shopLabel.text.trim()),
            ],
          ),
        ],
        smallGap,
        Text(
          shop == null
              ? 'Shop location: not set.'
              : 'Shop location: ${formatPoint(shop)}.',
        ),
        if (_saved case final saved?) ...[smallGap, Text(saved)],
      ],
    );
  }
}

class _ShopBuildingPicker extends StatefulWidget {
  const _ShopBuildingPicker({required this.buildings, required this.onPicked});

  final List<Building> buildings;
  final ValueChanged<Building> onPicked;

  @override
  State<_ShopBuildingPicker> createState() => _ShopBuildingPickerState();
}

class _ShopBuildingPickerState extends State<_ShopBuildingPicker> {
  String? _id;

  @override
  Widget build(BuildContext context) {
    final placed = [
      for (final b in widget.buildings)
        if (b.travelPoint != null) b,
    ]..sort((a, b) => a.name.compareTo(b.name));
    if (placed.isEmpty) {
      return const WizardNote(
        tone: Tone.neutral,
        text: 'No building has a location yet, so none can hold the shop.',
      );
    }
    return Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: DropdownButtonFormField<String>(
            initialValue: _id,
            isExpanded: true,
            decoration: const InputDecoration(
              labelText: 'Building the shop is in',
            ),
            items: [
              for (final b in placed)
                DropdownMenuItem(
                  value: b.id,
                  child: Text(
                    b.acronym == null ? b.name : '${b.name} (${b.acronym})',
                  ),
                ),
            ],
            onChanged: (id) => setState(() => _id = id),
          ),
        ),
        OutlinedButton(
          onPressed: _id == null
              ? null
              : () {
                  for (final b in placed) {
                    if (b.id == _id) widget.onPicked(b);
                  }
                },
          child: const Text('Put the shop at this building'),
        ),
      ],
    );
  }
}

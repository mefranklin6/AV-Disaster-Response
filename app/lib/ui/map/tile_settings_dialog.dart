import 'package:material_ui/material_ui.dart';

import '../widgets/announcer.dart';
import 'map_tiles.dart';
import 'tile_settings.dart';

/// Shows the "Map tiles" dialog for [tiles] (default: the kit for
/// [context]). Returns whether the settings were saved.
Future<bool> showMapTilesDialog(BuildContext context, {MapTiles? tiles}) async {
  final kit = tiles ?? MapTiles.of(context);
  final saved = await showDialog<bool>(
    context: context,
    builder: (_) => MapTilesDialog(tiles: kit),
  );
  return saved ?? false;
}

/// Edits where map tiles come from: the address template, the credit and
/// its link, and whether tiles load at all. Also deletes saved tiles.
///
/// The first field has focus when it opens; Escape closes it without
/// saving. Problems show under the field they belong to.
class MapTilesDialog extends StatefulWidget {
  /// Creates the dialog.
  const MapTilesDialog({super.key, required this.tiles});

  /// The tile kit whose settings are edited.
  final MapTiles tiles;

  @override
  State<MapTilesDialog> createState() => _MapTilesDialogState();
}

class _MapTilesDialogState extends State<MapTilesDialog> {
  late final MapTileSettings _start = widget.tiles.settings.settings;
  late final TextEditingController _url = TextEditingController(
    text: _start.urlTemplate,
  );
  late final TextEditingController _credit = TextEditingController(
    text: _start.attribution,
  );
  late final TextEditingController _link = TextEditingController(
    text: _start.attributionUrl ?? '',
  );
  final FocusNode _urlFocus = FocusNode(debugLabel: 'Tile address');
  final FocusNode _creditFocus = FocusNode(debugLabel: 'Map credit');
  final FocusNode _linkFocus = FocusNode(debugLabel: 'Map credit link');
  late bool _enabled = _start.enabled;
  Map<String, String> _problems = const {};
  bool _saving = false;
  int? _cacheBytes;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _readCacheSize();
  }

  Future<void> _readCacheSize() async {
    try {
      final size = await widget.tiles.cache.sizeBytes();
      if (mounted) setState(() => _cacheBytes = size);
    } on Object {
      // Leave the size unknown.
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _credit.dispose();
    _link.dispose();
    _urlFocus.dispose();
    _creditFocus.dispose();
    _linkFocus.dispose();
    super.dispose();
  }

  MapTileSettings get _draft {
    final link = _link.text.trim();
    return MapTileSettings(
      urlTemplate: _url.text,
      attribution: _credit.text.trim(),
      attributionUrl: link.isEmpty ? null : link,
      enabled: _enabled,
    );
  }

  void _restoreDefaults() {
    setState(() {
      _url.text = MapTileSettings.osmUrlTemplate;
      _credit.text = MapTileSettings.osmAttribution;
      _link.text = MapTileSettings.osmCopyrightUrl;
      _problems = const {};
    });
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final problems = await widget.tiles.settings.save(_draft);
    if (!mounted) return;
    setState(() {
      _saving = false;
      _problems = problems;
    });
    if (problems.isEmpty) {
      // A storage failure still applies the settings for this session;
      // say so after the dialog closes, rather than closing silently.
      final error = widget.tiles.settings.lastError;
      final messenger = ScaffoldMessenger.maybeOf(context);
      if (error != null) Announcer.announceNow(context, error);
      Navigator.of(context).pop(true);
      if (error != null) {
        messenger?.showSnackBar(SnackBar(content: Text(error)));
      }
      return;
    }
    // Move to the first field that needs a change (WCAG 3.3.1).
    final first = problems.containsKey('urlTemplate')
        ? _urlFocus
        : problems.containsKey('attribution')
        ? _creditFocus
        : _linkFocus;
    first.requestFocus();
    Announcer.announceNow(
      context,
      'Map tiles not saved. ${problems.length == 1 ? 'One field needs' : '${problems.length} fields need'} '
      'a change.',
    );
  }

  Future<void> _clearCache() async {
    setState(() => _clearing = true);
    try {
      await widget.tiles.cache.clear();
    } on Object {
      // The size read below shows what is left.
    }
    if (!mounted) return;
    setState(() => _clearing = false);
    await _readCacheSize();
    if (mounted) Announcer.announceNow(context, 'Saved map tiles deleted.');
  }

  static String _megabytes(int bytes) {
    final mb = bytes / (1024 * 1024);
    return mb < 0.1 && bytes > 0
        ? 'under 0.1 MB'
        : '${mb.toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final size = _cacheBytes;
    return AlertDialog(
      title: const Text('Map tiles'),
      scrollable: true,
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'The map draws building outlines over background tiles from a '
              'tile server. The app asks only for the tiles on screen, keeps '
              'them on this computer for as long as the server allows, and '
              'identifies itself to the server. Without the server, the map '
              'shows building outlines and any tiles the server allows to be '
              'used offline.',
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _url,
              focusNode: _urlFocus,
              autofocus: true,
              decoration: InputDecoration(
                labelText: 'Tile address',
                helperText:
                    'An https address with {z}, {x} and {y}, such as '
                    '${MapTileSettings.osmUrlTemplate}',
                helperMaxLines: 3,
                errorText: _problems['urlTemplate'],
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _credit,
              focusNode: _creditFocus,
              decoration: InputDecoration(
                labelText: 'Credit shown on the map',
                helperText: 'The attribution the tile provider asks for.',
                helperMaxLines: 2,
                errorText: _problems['attribution'],
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _link,
              focusNode: _linkFocus,
              decoration: InputDecoration(
                labelText: 'Credit link (optional)',
                helperText: 'An https page the credit opens.',
                helperMaxLines: 2,
                errorText: _problems['attributionUrl'],
                errorMaxLines: 3,
                border: const OutlineInputBorder(),
              ),
              keyboardType: TextInputType.url,
              autocorrect: false,
              enableSuggestions: false,
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              value: _enabled,
              onChanged: (v) => setState(() => _enabled = v),
              title: const Text('Load map tiles'),
              subtitle: const Text(
                'Off, the map shows building outlines on a plain background '
                'and makes no tile requests.',
              ),
              contentPadding: EdgeInsets.zero,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton(
                  onPressed: _restoreDefaults,
                  child: const Text('Use OpenStreetMap'),
                ),
                OutlinedButton(
                  onPressed: _clearing || size == 0 ? null : _clearCache,
                  child: const Text('Delete saved tiles'),
                ),
                Text(
                  size == null
                      ? 'Saved tiles: checking size.'
                      : size == 0
                      ? 'No saved tiles.'
                      : 'Saved tiles: ${_megabytes(size)} of '
                            '${_megabytes(widget.tiles.cache.maxBytes)}.',
                  style: TextStyle(color: cs.onSurfaceVariant),
                ),
              ],
            ),
            if (widget.tiles.settings.lastError case final error?) ...[
              const SizedBox(height: 8),
              Text(error, style: TextStyle(color: cs.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

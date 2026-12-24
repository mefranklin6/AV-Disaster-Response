import 'package:flutter/foundation.dart';

import '../../data/local_store.dart';

/// Where map background tiles come from and how they are credited.
///
/// Saved with the local store's preference API under [MapTileSettingsStore.prefsKey].
/// It holds no secrets: secrets live only in the Windows Credential
/// Manager, so [tileUrlTemplateProblem] refuses an address that carries a
/// key or token in its query.
@immutable
class MapTileSettings {
  /// Creates settings.
  const MapTileSettings({
    this.urlTemplate = osmUrlTemplate,
    this.attribution = osmAttribution,
    this.attributionUrl = osmCopyrightUrl,
    this.enabled = true,
  });

  /// Reads saved settings; anything missing or unusable reads as the
  /// default, so a damaged preference never breaks the map.
  factory MapTileSettings.fromJson(Map<String, Object?>? json) {
    if (json == null) return const MapTileSettings();
    final template = json['urlTemplate'];
    final attribution = json['attribution'];
    final link = json['attributionUrl'];
    final enabled = json['enabled'];
    final usable =
        template is String &&
        tileUrlTemplateProblem(template) == null &&
        attribution is String &&
        attributionProblem(attribution) == null &&
        (link == null ||
            (link is String && attributionUrlProblem(link) == null));
    final candidate = usable
        ? MapTileSettings(
            urlTemplate: template,
            attribution: attribution,
            attributionUrl: (link as String?)?.trim().isEmpty ?? true
                ? null
                : link,
          )
        : null;
    final base = candidate != null && candidate.validate().isEmpty
        ? candidate
        : const MapTileSettings();
    return base.copyWith(enabled: enabled is bool ? enabled : true);
  }

  /// The standard OpenStreetMap tile server.
  static const String osmUrlTemplate =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';

  /// The credit the OpenStreetMap licence requires.
  static const String osmAttribution = '© OpenStreetMap contributors';

  /// The page the OpenStreetMap credit links to.
  static const String osmCopyrightUrl =
      'https://www.openstreetmap.org/copyright';

  /// The tile address with `{z}`, `{x}` and `{y}` placeholders.
  final String urlTemplate;

  /// The credit shown on the map, always visible.
  final String attribution;

  /// Where the credit links to, or null for plain text.
  final String? attributionUrl;

  /// Whether the map loads tiles at all. Off, the map shows building
  /// outlines on a plain background and makes no tile requests.
  final bool enabled;

  /// Whether these are the OpenStreetMap defaults (ignoring [enabled]).
  bool get isOsmDefault =>
      urlTemplate == osmUrlTemplate &&
      attribution == osmAttribution &&
      attributionUrl == osmCopyrightUrl;

  /// Returns a copy with the given fields replaced. Set [clearAttributionUrl]
  /// to remove the link.
  MapTileSettings copyWith({
    String? urlTemplate,
    String? attribution,
    String? attributionUrl,
    bool clearAttributionUrl = false,
    bool? enabled,
  }) => MapTileSettings(
    urlTemplate: urlTemplate ?? this.urlTemplate,
    attribution: attribution ?? this.attribution,
    attributionUrl: clearAttributionUrl
        ? null
        : attributionUrl ?? this.attributionUrl,
    enabled: enabled ?? this.enabled,
  );

  /// Encodes the settings for the preference store.
  Map<String, Object?> toJson() => {
    'urlTemplate': urlTemplate,
    'attribution': attribution,
    'attributionUrl': attributionUrl,
    'enabled': enabled,
  };

  /// Every problem with these settings, keyed by field name. Empty when
  /// they can be saved.
  Map<String, String> validate() => {
    'urlTemplate': ?tileUrlTemplateProblem(urlTemplate),
    'attribution':
        ?attributionProblem(attribution) ??
        (isOsmTileServer(urlTemplate) &&
                !attribution.toLowerCase().contains('openstreetmap')
            ? 'OpenStreetMap tiles need the credit "$osmAttribution".'
            : null),
    if (attributionUrl case final link?)
      'attributionUrl': ?attributionUrlProblem(link),
  };

  @override
  bool operator ==(Object other) =>
      other is MapTileSettings &&
      other.urlTemplate == urlTemplate &&
      other.attribution == attribution &&
      other.attributionUrl == attributionUrl &&
      other.enabled == enabled;

  @override
  int get hashCode =>
      Object.hash(urlTemplate, attribution, attributionUrl, enabled);
}

/// Whether [urlTemplate] points at the OpenStreetMap Foundation's own
/// tile servers, whose tile policy forbids offline use: tiles from them
/// are shown only within their cache lifetime, and their credit must name
/// OpenStreetMap.
bool isOsmTileServer(String urlTemplate) {
  final host = Uri.tryParse(
    urlTemplate.trim().replaceAllMapped(_placeholder, (_) => 'a'),
  )?.host.toLowerCase();
  return host != null &&
      (host == 'tile.openstreetmap.org' ||
          host.endsWith('.tile.openstreetmap.org'));
}

/// The placeholders a tile address may use.
const Set<String> tilePlaceholders = {'z', 'x', 'y', 's', 'r'};

final RegExp _placeholder = RegExp(r'\{([^{}]*)\}');

/// The problem with a tile address template, or null when it is usable.
///
/// It must be an https address with a server name, no user name or
/// password, and the `{z}`, `{x}` and `{y}` placeholders. `{s}` and `{r}`
/// are allowed too.
String? tileUrlTemplateProblem(String template) {
  final t = template.trim();
  if (t.isEmpty) return 'Enter a tile address.';
  if (t != template) return 'Remove the spaces before or after the address.';
  if (t.contains(RegExp(r'\s'))) return 'Remove the spaces in the address.';
  final names = [for (final m in _placeholder.allMatches(t)) m.group(1)!];
  for (final name in names) {
    if (!tilePlaceholders.contains(name)) {
      return 'Unknown placeholder {$name}. Use only {z}, {x}, {y}, {s} and '
          '{r}.';
    }
  }
  final concrete = t.replaceAllMapped(_placeholder, (_) => '0');
  if (concrete.contains('{') || concrete.contains('}')) {
    return 'Each { needs a matching }.';
  }
  final Uri uri;
  try {
    uri = Uri.parse(concrete);
  } on FormatException {
    return 'This is not a valid web address.';
  }
  if (uri.scheme.toLowerCase() != 'https') {
    return 'Use an address that starts with https://.';
  }
  if (uri.host.isEmpty) {
    return 'Add the server name, such as tiles.example.org.';
  }
  if (uri.userInfo.isNotEmpty) {
    return 'Remove the user name and password from the address.';
  }
  if (_credentialParameter(uri) case final name?) {
    return 'Remove "$name" from the address. The app does not save keys '
        'or tokens in its settings, so use a tile server that needs no key.';
  }
  final missing = [
    for (final p in const ['z', 'x', 'y'])
      if (!names.contains(p)) '{$p}',
  ];
  if (missing.isNotEmpty) {
    return 'Add ${missing.join(', ')}. The address needs {z}, {x} and {y} '
        'where the tile numbers go.';
  }
  return null;
}

final RegExp _credentialName = RegExp(
  r'(^|[-_])(key|apikey|token|secret|password|passwd|pwd|sig|signature|'
  r'auth|authorization|credential|credentials|session)$|'
  r'^(api|access|auth|app|client|subscription)[-_]?(key|token|id|secret)$',
  caseSensitive: false,
);

/// Whether a query parameter [name] usually carries a key, token or
/// password, such as `apikey`, `api_key`, `access_token` or `key`.
bool looksLikeCredential(String name) => _credentialName.hasMatch(name.trim());

/// The first query parameter of [uri] that looks like a credential, or
/// null. A query that cannot be decoded is checked as raw text.
String? _credentialParameter(Uri uri) {
  Iterable<String> names;
  try {
    names = uri.queryParametersAll.keys;
  } on FormatException {
    names = [for (final part in uri.query.split('&')) part.split('=').first];
  }
  for (final name in names) {
    if (looksLikeCredential(name)) return name;
  }
  return null;
}

/// The problem with the credit text, or null when it is usable.
String? attributionProblem(String text) {
  final t = text.trim();
  if (t.isEmpty) {
    return 'Enter the credit the tile provider asks for, such as '
        '"© OpenStreetMap contributors".';
  }
  if (t.length > 200) return 'Keep the credit under 200 characters.';
  return null;
}

/// The problem with the credit link, or null when it is usable. An empty
/// link is allowed and means "no link".
String? attributionUrlProblem(String text) {
  final t = text.trim();
  if (t.isEmpty) return null;
  final uri = Uri.tryParse(t);
  if (uri == null || uri.host.isEmpty) {
    return 'This is not a valid web address.';
  }
  if (uri.scheme.toLowerCase() != 'https') {
    return 'Use an address that starts with https://.';
  }
  if (uri.userInfo.isNotEmpty) {
    return 'Remove the user name and password from the address.';
  }
  if (_credentialParameter(uri) case final name?) {
    return 'Remove "$name" from the link. The app does not save keys or '
        'tokens in its settings.';
  }
  return null;
}

/// Loads and saves [MapTileSettings] through a preference store.
class MapTileSettingsStore extends ChangeNotifier {
  /// Creates a store over [load] and [save] callbacks. Without them the
  /// settings live in memory only.
  MapTileSettingsStore({
    this._load,
    this._save,
    MapTileSettings initial = const MapTileSettings(),
  }) : _settings = initial;

  /// A store over the local store's preference group [prefsKey].
  factory MapTileSettingsStore.local(LocalStore store) => MapTileSettingsStore(
    load: () => store.loadPreferences(prefsKey),
    save: (values) => store.savePreferences(prefsKey, values),
  );

  /// The preference group the settings are saved under.
  static const String prefsKey = 'mapTiles';

  final Future<Map<String, Object?>?> Function()? _load;
  final Future<void> Function(Map<String, Object?> values)? _save;
  MapTileSettings _settings;
  Future<void>? _loading;
  bool _loaded = false;
  bool _disposed = false;

  /// The current settings.
  MapTileSettings get settings => _settings;

  /// Whether the saved settings have been read.
  bool get loaded => _loaded || _load == null;

  /// The error from the last failed load or save, in plain words.
  String? get lastError => _lastError;
  String? _lastError;

  /// Reads the saved settings once; later calls return the same future.
  Future<void> load() => _loading ??= _doLoad();

  Future<void> _doLoad() async {
    final load = _load;
    if (load == null) return;
    try {
      final saved = await load();
      if (_disposed) return;
      _settings = MapTileSettings.fromJson(saved);
      _lastError = null;
    } on Object {
      _lastError =
          'The saved map tile settings could not be read. The '
          'defaults are in use.';
    }
    _loaded = true;
    if (!_disposed) notifyListeners();
  }

  /// Saves [next] when it is valid. Returns the problems by field; empty
  /// means it was applied. A storage failure keeps the new settings for
  /// this session and sets [lastError].
  Future<Map<String, String>> save(MapTileSettings next) async {
    final problems = next.validate();
    if (problems.isNotEmpty) return problems;
    _settings = next;
    _lastError = null;
    if (!_disposed) notifyListeners();
    final save = _save;
    if (save != null) {
      try {
        await save(next.toJson());
      } on Object {
        _lastError =
            'The map tile settings could not be saved. They apply '
            'until the app closes.';
        if (!_disposed) notifyListeners();
      }
    }
    return const {};
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

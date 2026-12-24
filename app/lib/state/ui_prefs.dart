// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'package:material_ui/material_ui.dart';

/// Where [UiPrefs] keeps its values. The app's database implements it; the
/// default keeps them in memory only.
///
/// The values are a flat map of strings, booleans and numbers. They are
/// display preferences only and never hold secrets.
abstract interface class UiPrefsStore {
  /// The saved values, or null when nothing is saved yet.
  Future<Map<String, Object?>?> load();

  /// Saves [values], replacing what was saved before.
  Future<void> save(Map<String, Object?> values);
}

/// A [UiPrefsStore] that forgets everything when the app closes.
class InMemoryUiPrefsStore implements UiPrefsStore {
  /// Creates a store, optionally with [initial] values.
  InMemoryUiPrefsStore([Map<String, Object?>? initial])
    : _values = initial == null ? null : Map.of(initial);

  Map<String, Object?>? _values;

  /// The last saved values. For tests.
  Map<String, Object?>? get values => _values;

  @override
  Future<Map<String, Object?>?> load() async =>
      _values == null ? null : Map.of(_values!);

  @override
  Future<void> save(Map<String, Object?> values) async =>
      _values = Map.of(values);
}

/// A [UiPrefsStore] that calls the given functions, so the composition root
/// can plug in the database without this file depending on it.
class CallbackUiPrefsStore implements UiPrefsStore {
  /// Creates a store from [onLoad] and [onSave].
  CallbackUiPrefsStore({required this.onLoad, required this.onSave});

  /// Reads the saved values.
  final Future<Map<String, Object?>?> Function() onLoad;

  /// Writes the values.
  final Future<void> Function(Map<String, Object?> values) onSave;

  @override
  Future<Map<String, Object?>?> load() => onLoad();

  @override
  Future<void> save(Map<String, Object?> values) => onSave(values);
}

/// The commander's display and accessibility preferences.
///
/// The app root reads these to pick the theme, scale text, turn motion off
/// and switch screen reader announcements of live changes on or off. Each
/// change is saved through the [UiPrefsStore] straight away. Saves run one
/// at a time and always write the latest values, so a quick run of changes
/// (dragging the text size slider) can never leave an older value saved.
class UiPrefs extends ChangeNotifier {
  /// Creates preferences with default values, saved to [store] (in memory
  /// when null). Use [UiPrefs.load] to start from saved values.
  UiPrefs({UiPrefsStore? store}) : _store = store ?? InMemoryUiPrefsStore();

  UiPrefs._fromJson(this._store, Map<String, Object?> json) {
    _themeMode =
        ThemeMode.values.asNameMap()[json[_kTheme]] ?? ThemeMode.system;
    _highContrast = _bool(json[_kHighContrast], false);
    _reduceMotion = _bool(json[_kReduceMotion], false);
    _announceChanges = _bool(json[_kAnnounce], true);
    final scale = json[_kTextScale];
    _textScale = scale is num && scale.isFinite
        ? clampTextScale(scale.toDouble())
        : 1.0;
  }

  /// Reads saved preferences from [store]. Missing or unreadable values
  /// fall back to the defaults; a store that fails to load gives the
  /// defaults too, so the app always starts.
  static Future<UiPrefs> load(UiPrefsStore store) async {
    Map<String, Object?>? json;
    Object? error;
    try {
      json = await store.load();
    } on Object catch (e) {
      json = null;
      error = e;
    }
    return UiPrefs._fromJson(store, json ?? const {}).._loadError = error;
  }

  static bool _bool(Object? v, bool fallback) => v is bool ? v : fallback;

  final UiPrefsStore _store;

  static const _kTheme = 'themeMode';
  static const _kHighContrast = 'highContrast';
  static const _kReduceMotion = 'reduceMotion';
  static const _kTextScale = 'textScale';
  static const _kAnnounce = 'announceChanges';

  /// The smallest in-app text size: 100%.
  static const double minTextScale = 1.0;

  /// The largest in-app text size: 200%.
  static const double maxTextScale = 2.0;

  /// Clamps [value] to [minTextScale]..[maxTextScale].
  static double clampTextScale(double value) =>
      value.clamp(minTextScale, maxTextScale).toDouble();

  ThemeMode _themeMode = ThemeMode.system;
  bool _highContrast = false;
  bool _reduceMotion = false;
  double _textScale = 1.0;
  bool _announceChanges = true;
  Object? _saveError;
  Object? _loadError;
  Future<void>? _saving;
  bool _dirty = false;

  /// System, light or dark.
  ThemeMode get themeMode => _themeMode;
  set themeMode(ThemeMode v) => _set(_themeMode != v, () => _themeMode = v);

  /// Whether the high-contrast themes are used. The operating system's high
  /// contrast setting also selects them.
  bool get highContrast => _highContrast;
  set highContrast(bool v) => _set(_highContrast != v, () => _highContrast = v);

  /// Whether animations are turned off. The operating system's setting also
  /// turns them off.
  bool get reduceMotion => _reduceMotion;
  set reduceMotion(bool v) => _set(_reduceMotion != v, () => _reduceMotion = v);

  /// The in-app text size, 1.0 (100%) to 2.0 (200%). It multiplies the
  /// operating system's text scale.
  double get textScale => _textScale;
  set textScale(double v) {
    final c = clampTextScale(v);
    _set(_textScale != c, () => _textScale = c);
  }

  /// Whether screen readers hear a short summary of live changes, at most
  /// every 10 seconds. Nothing is announced while updates are paused.
  bool get announceChanges => _announceChanges;
  set announceChanges(bool v) =>
      _set(_announceChanges != v, () => _announceChanges = v);

  /// The error from the most recent failed save, or null. Preferences stay
  /// in effect for this session even when they cannot be saved.
  Object? get saveError => _saveError;

  /// The error from [load] when the store could not be read, or null. The
  /// defaults are in effect when it is set.
  Object? get loadError => _loadError;

  /// Completes when every change so far has been handed to the store. The
  /// composition root can await it before the app closes.
  Future<void> flush() => _saving ?? Future<void>.value();

  /// The values as saved.
  Map<String, Object?> toJson() => {
    _kTheme: _themeMode.name,
    _kHighContrast: _highContrast,
    _kReduceMotion: _reduceMotion,
    _kTextScale: _textScale,
    _kAnnounce: _announceChanges,
  };

  void _set(bool changed, void Function() apply) {
    if (!changed) return;
    apply();
    notifyListeners();
    _dirty = true;
    _saving ??= _drain();
  }

  /// Saves until nothing is left to save, one write at a time.
  Future<void> _drain() async {
    try {
      while (_dirty) {
        _dirty = false;
        try {
          await _store.save(toJson());
          _saveError = null;
        } on Object catch (e) {
          _saveError = e;
        }
      }
    } finally {
      _saving = null;
    }
  }
}

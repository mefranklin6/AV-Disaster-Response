import 'dart:async';

import 'package:av_disaster_response/state/ui_prefs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

class _FailingStore implements UiPrefsStore {
  @override
  Future<Map<String, Object?>?> load() async => throw StateError('locked');

  @override
  Future<void> save(Map<String, Object?> values) async =>
      throw StateError('locked');
}

void main() {
  test('defaults', () {
    final p = UiPrefs();
    expect(p.themeMode, ThemeMode.system);
    expect(p.highContrast, isFalse);
    expect(p.reduceMotion, isFalse);
    expect(p.textScale, 1.0);
    expect(p.announceChanges, isTrue);
  });

  test('changes notify once and are saved', () async {
    final store = InMemoryUiPrefsStore();
    final p = UiPrefs(store: store);
    var notified = 0;
    p.addListener(() => notified++);
    p
      ..themeMode = ThemeMode.dark
      ..highContrast = true
      ..reduceMotion = true
      ..textScale = 1.5
      ..announceChanges = false;
    p.highContrast = true; // no change, no notification
    await pumpEventQueue();
    expect(notified, 5);
    expect(store.values, {
      'themeMode': 'dark',
      'highContrast': true,
      'reduceMotion': true,
      'textScale': 1.5,
      'announceChanges': false,
    });
    final again = await UiPrefs.load(store);
    expect(again.toJson(), p.toJson());
  });

  test('text size is clamped to 100% to 200%', () {
    final p = UiPrefs()..textScale = 3;
    expect(p.textScale, 2.0);
    p.textScale = 0.5;
    expect(p.textScale, 1.0);
  });

  test('unreadable saved values fall back to defaults', () async {
    final p = await UiPrefs.load(
      InMemoryUiPrefsStore({
        'themeMode': 'purple',
        'highContrast': 'yes',
        'textScale': double.nan,
        'announceChanges': 0,
      }),
    );
    expect(p.themeMode, ThemeMode.system);
    expect(p.highContrast, isFalse);
    expect(p.textScale, 1.0);
    expect(p.announceChanges, isTrue);
    final big = await UiPrefs.load(InMemoryUiPrefsStore({'textScale': 9}));
    expect(big.textScale, 2.0);
  });

  test('a failing store never stops the app', () async {
    final p = await UiPrefs.load(_FailingStore());
    expect(p.textScale, 1.0);
    p.textScale = 1.2;
    await pumpEventQueue();
    expect(p.textScale, 1.2);
    expect(p.saveError, isA<StateError>());
  });

  test('saves run one at a time and the latest value wins', () async {
    // A store whose writes finish in reverse order would otherwise leave
    // an older text size saved after a slider drag.
    final writes = <Completer<void>>[];
    final saved = <double>[];
    var inFlight = 0;
    var maxInFlight = 0;
    final store = CallbackUiPrefsStore(
      onLoad: () async => null,
      onSave: (v) {
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        final c = Completer<void>();
        writes.add(c);
        return c.future.then((_) {
          inFlight--;
          saved.add(v['textScale']! as double);
        });
      },
    );
    final p = await UiPrefs.load(store);
    p.textScale = 1.1;
    p.textScale = 1.2;
    p.textScale = 1.3;
    await pumpEventQueue();
    expect(writes, hasLength(1), reason: 'one write in flight');
    writes.single.complete();
    await pumpEventQueue();
    expect(writes, hasLength(2), reason: 'then one write of the latest');
    writes.last.complete();
    await p.flush();
    expect(maxInFlight, 1);
    expect(saved.last, 1.3);
    expect(writes, hasLength(2));
  });

  test('a store that cannot be read is reported, not thrown', () async {
    final p = await UiPrefs.load(_FailingStore());
    expect(p.loadError, isA<StateError>());
    final ok = await UiPrefs.load(InMemoryUiPrefsStore());
    expect(ok.loadError, isNull);
  });

  test('the callback store passes values through', () async {
    Map<String, Object?>? saved;
    final store = CallbackUiPrefsStore(
      onLoad: () async => {'reduceMotion': true},
      onSave: (v) async => saved = v,
    );
    final p = await UiPrefs.load(store);
    expect(p.reduceMotion, isTrue);
    p.themeMode = ThemeMode.light;
    await pumpEventQueue();
    expect(saved?['themeMode'], 'light');
  });
}

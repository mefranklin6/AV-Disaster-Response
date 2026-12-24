// Adapted from AV-System-Metrics (MIT License, Copyright (c) 2026 mefranklin6).
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:adr_core/adr_core.dart';
import 'package:av_disaster_response/ui/theme/app_theme.dart';
import 'package:av_disaster_response/ui/theme/contrast.dart';
import 'package:av_disaster_response/ui/widgets/status_chip.dart';

void main() {
  test('contrastRatio matches WCAG reference values', () {
    expect(contrastRatio(Colors.black, Colors.white), closeTo(21, 0.01));
    expect(contrastRatio(Colors.white, Colors.white), closeTo(1, 0.001));
    expect(
      contrastRatio(const Color(0xFF767676), Colors.white),
      closeTo(4.54, 0.02),
    );
    expect(
      contrastRatio(const Color(0x80000000), Colors.white),
      closeTo(3.95, 0.1),
    );
  });

  test(
    'ensureContrast reaches the target without changing compliant colours',
    () {
      const yellow = Color(0xFFF0E442);
      final fixed = ensureContrast(yellow, Colors.white, 3);
      expect(contrastRatio(fixed, Colors.white), greaterThanOrEqualTo(3));
      expect(ensureContrast(Colors.black, Colors.white, 4.5), Colors.black);
      final onDark = ensureContrast(const Color(0xFF0072B2), Colors.black, 4.5);
      expect(contrastRatio(onDark, Colors.black), greaterThanOrEqualTo(4.5));
    },
  );

  for (final brightness in Brightness.values) {
    for (final highContrast in [false, true]) {
      final name = '${brightness.name}${highContrast ? ' high contrast' : ''}';
      group('$name theme', () {
        final cs = AppTheme.scheme(brightness, highContrast: highContrast);
        final text = highContrast ? 7.0 : 4.5;

        void pair(String label, Color fg, Color bg, double min) {
          final r = contrastRatio(fg, bg);
          expect(
            r,
            greaterThanOrEqualTo(min),
            reason: '$label: ${r.toStringAsFixed(2)} < $min',
          );
        }

        test(
          'body text pairs meet ${text == 7 ? 'AAA (7:1)' : 'AA (4.5:1)'}',
          () {
            for (final bg in {
              'surface': cs.surface,
              'surfaceContainerLowest': cs.surfaceContainerLowest,
              'surfaceContainerLow': cs.surfaceContainerLow,
              'surfaceContainer': cs.surfaceContainer,
              'surfaceContainerHigh': cs.surfaceContainerHigh,
              'surfaceContainerHighest': cs.surfaceContainerHighest,
            }.entries) {
              pair('onSurface on ${bg.key}', cs.onSurface, bg.value, text);
              pair(
                'onSurfaceVariant on ${bg.key}',
                cs.onSurfaceVariant,
                bg.value,
                4.5,
              );
              pair('primary text on ${bg.key}', cs.primary, bg.value, 4.5);
              pair('error text on ${bg.key}', cs.error, bg.value, 4.5);
            }
          },
        );

        test('container pairs meet AA', () {
          pair('onPrimary/primary', cs.onPrimary, cs.primary, 4.5);
          pair(
            'onPrimaryContainer/primaryContainer',
            cs.onPrimaryContainer,
            cs.primaryContainer,
            4.5,
          );
          pair(
            'onSecondaryContainer/secondaryContainer',
            cs.onSecondaryContainer,
            cs.secondaryContainer,
            4.5,
          );
          pair(
            'onTertiaryContainer/tertiaryContainer',
            cs.onTertiaryContainer,
            cs.tertiaryContainer,
            4.5,
          );
          pair(
            'onErrorContainer/errorContainer',
            cs.onErrorContainer,
            cs.errorContainer,
            4.5,
          );
          pair('onError/error', cs.onError, cs.error, 4.5);
          pair(
            'onInverseSurface/inverseSurface',
            cs.onInverseSurface,
            cs.inverseSurface,
            4.5,
          );
          pair(
            'inversePrimary/inverseSurface',
            cs.inversePrimary,
            cs.inverseSurface,
            4.5,
          );
          pair(
            'onSurface/secondaryContainer (selected nav)',
            cs.onSecondaryContainer,
            cs.secondaryContainer,
            4.5,
          );
        });

        test('UI components and focus indicators meet 3:1', () {
          final ring = AppTheme.focusRing(cs);
          for (final bg in [
            cs.surface,
            cs.surfaceContainerLow,
            cs.surfaceContainer,
            cs.surfaceContainerHigh,
          ]) {
            pair('outline (field and button borders)', cs.outline, bg, 3);
            pair('focus ring', ring, bg, 3);
            pair('primary (switches, sliders)', cs.primary, bg, 3);
          }
          pair('error border', cs.error, cs.surface, 3);
          pair('tertiary border on surface', cs.tertiary, cs.surface, 3);
        });

        test(
          'the two-tone focus ring reaches 3:1 against any adjacent colour',
          () {
            // For any colour X, max(contrast(X, ring), contrast(X, halo)) is at
            // least sqrt(contrast(ring, halo)), so 9:1 between the two tones
            // guarantees 3:1 against whatever is next to the ring.
            pair(
              'focus ring against its halo',
              AppTheme.focusRing(cs),
              AppTheme.focusHalo(cs),
              9,
            );
          },
        );

        test('status chip, legend and banner colours meet AA', () {
          for (final tone in Tone.values) {
            final (bg, fg) = toneColors(cs, tone);
            // Chip text and icon on the chip fill.
            pair('${tone.name} chip text', fg, bg, 4.5);
            // The chip border (the text colour) against the surfaces the
            // chip sits on (WCAG 1.4.11).
            for (final surface in {
              'surface': cs.surface,
              'surfaceContainerLow (cards)': cs.surfaceContainerLow,
              'surfaceContainer (status bar)': cs.surfaceContainer,
              'surfaceContainerHigh': cs.surfaceContainerHigh,
            }.entries) {
              pair(
                '${tone.name} chip border on ${surface.key}',
                toneBorder(cs, tone),
                surface.value,
                3,
              );
            }
          }
        });

        test('the focus ring shows on the incident banner and its button', () {
          for (final state in IncidentState.values) {
            final (bg, fg) = toneColors(cs, incidentStateSpec(state).tone);
            final ring = AppTheme.focusRing(cs);
            final halo = AppTheme.focusHalo(cs);
            double best(Color c) => [
              contrastRatio(ring, c),
              contrastRatio(halo, c),
            ].reduce((a, b) => a > b ? a : b);
            expect(
              best(bg),
              greaterThanOrEqualTo(3),
              reason: '${state.name} banner',
            );
            expect(
              best(fg),
              greaterThanOrEqualTo(3),
              reason: '${state.name} button',
            );
          }
        });

        test('the selected navigation indicator is outlined at 3:1', () {
          for (final bg in {
            'surfaceContainer (rail, bottom bar)': cs.surfaceContainer,
            'surfaceContainerLow (drawer)': cs.surfaceContainerLow,
          }.entries) {
            pair(
              'indicator outline on ${bg.key}',
              AppTheme.indicatorOutline(cs),
              bg.value,
              3,
            );
          }
          final theme = AppTheme.build(cs, highContrast: highContrast);
          for (final shape in [
            theme.navigationBarTheme.indicatorShape,
            theme.navigationRailTheme.indicatorShape,
            theme.navigationDrawerTheme.indicatorShape,
          ]) {
            expect(
              (shape! as OutlinedBorder).side.color,
              AppTheme.indicatorOutline(cs),
            );
          }
        });
      });
    }
  }
}

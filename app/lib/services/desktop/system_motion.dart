import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Reads whether the operating system asks for less motion, beyond what
/// Flutter reports in `AccessibilityFeatures.disableAnimations`.
typedef SystemMotionReader = bool Function();

/// `SPI_GETCLIENTAREAANIMATION`: whether Windows animates controls and
/// elements inside windows ("Animation effects" in Settings).
const int _spiGetClientAreaAnimation = 0x1042;

typedef _SystemParametersInfoC = Int32 Function(
  Uint32 action,
  Uint32 param,
  Pointer<Int32> out,
  Uint32 ini,
);
typedef _SystemParametersInfoDart = int Function(
  int action,
  int param,
  Pointer<Int32> out,
  int ini,
);

_SystemParametersInfoDart? _spi;

/// Whether the Windows "Animation effects" setting is off.
///
/// Flutter's Windows engine reports high contrast and text size but not
/// this setting, so the app reads it itself with `SystemParametersInfoW`.
/// Returns false on other platforms, or when the setting cannot be read.
bool windowsAnimationsOff() {
  if (!Platform.isWindows) return false;
  try {
    final spi = _spi ??= DynamicLibrary.open('user32.dll')
        .lookupFunction<_SystemParametersInfoC, _SystemParametersInfoDart>(
          'SystemParametersInfoW',
        );
    final value = calloc<Int32>();
    try {
      if (spi(_spiGetClientAreaAnimation, 0, value, 0) == 0) return false;
      return value.value == 0;
    } finally {
      calloc.free(value);
    }
  } on Object {
    return false;
  }
}

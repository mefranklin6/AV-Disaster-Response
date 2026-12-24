import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

typedef _GetSystemDirectoryC = Uint32 Function(
  Pointer<Utf16> buffer,
  Uint32 size,
);
typedef _GetSystemDirectoryDart = int Function(Pointer<Utf16> buffer, int size);

String? _cached;

/// The Windows system folder (usually `C:\Windows\System32`), read with
/// `GetSystemDirectoryW`, or `null` when it cannot be read or this is not
/// Windows.
///
/// System DLLs and programs are loaded from this folder by full path, never
/// by bare name. A bare name makes Windows search the application folder
/// and the current folder first, where a planted `iphlpapi.dll` or
/// `ping.exe` would run instead. `kernel32.dll` is a Known DLL, which
/// Windows always loads from the system folder, so loading it by name is
/// safe.
String? windowsSystemDirectory() {
  if (!Platform.isWindows) return null;
  if (_cached case final cached?) return cached;
  try {
    final getSystemDirectory = DynamicLibrary.open('kernel32.dll')
        .lookupFunction<_GetSystemDirectoryC, _GetSystemDirectoryDart>(
          'GetSystemDirectoryW',
        );
    const capacity = 520;
    final buffer = calloc<Uint16>(capacity);
    try {
      final length = getSystemDirectory(buffer.cast(), capacity);
      if (length == 0 || length >= capacity) return null;
      return _cached = buffer.cast<Utf16>().toDartString(length: length);
    } finally {
      calloc.free(buffer);
    }
  } on Object {
    return null;
  }
}

/// The full path of [fileName] in [windowsSystemDirectory], or `null`.
String? windowsSystemFile(String fileName) {
  final folder = windowsSystemDirectory();
  return folder == null ? null : '$folder\\$fileName';
}

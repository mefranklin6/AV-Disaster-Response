/// Hand-written FFI bindings for the parts of the Windows IP Helper API
/// (`iphlpapi.dll`) that scanning needs. package:win32 6.4 does not bind
/// them.
///
/// Every call here is synchronous and may block for up to its timeout, so
/// callers run them in a worker isolate (see `IsolatePool`), never on the
/// UI isolate.
///
/// IPv4 addresses cross the API as `IPAddr`: a 32-bit value in network byte
/// order. Windows runs little-endian on every supported CPU, so the value
/// for `a.b.c.d` is `a | b << 8 | c << 16 | d << 24`.
library;

import 'dart:ffi';

import 'package:ffi/ffi.dart';

import 'system_directory.dart';

/// `NO_ERROR`.
const int noError = 0;

/// `ERROR_INSUFFICIENT_BUFFER`.
const int errorInsufficientBuffer = 122;

/// `IP_SUCCESS`, the `Status` of a successful echo reply.
const int ipSuccess = 0;

const int _invalidHandle = -1;

// ICMP_ECHO_REPLY: Address (ULONG, 0), Status (ULONG, 4),
// RoundTripTime (ULONG, 8), then sizes and pointers whose offsets differ
// between 32- and 64-bit Windows. Only the first three fields are read.
const int _replyStatusOffset = 4;
const int _replyRttOffset = 8;

// Room for the reply structure (40 bytes on 64-bit), the echoed data and an
// ICMP error message, with plenty to spare.
const int _replyExtra = 128;

// MIB_IPADDRROW: dwAddr (0), dwIndex (4), dwMask (8), dwBCastAddr (12),
// dwReasmSize (16), unused1 (20, u16), wType (22, u16). 24 bytes.
const int _addrRowSize = 24;
const int _addrTypeDisconnected = 0x0008;
const int _addrTypeDeleted = 0x0040;

// MIB_IPFORWARDROW: 14 DWORDs. dwForwardDest (0), dwForwardMask (4),
// dwForwardNextHop (12), dwForwardMetric1 (36). 56 bytes.
const int _forwardRowSize = 56;

typedef _IcmpCreateFileC = IntPtr Function();
typedef _IcmpCreateFileDart = int Function();
typedef _IcmpCloseHandleC = Int32 Function(IntPtr handle);
typedef _IcmpCloseHandleDart = int Function(int handle);
typedef _IcmpSendEchoC = Uint32 Function(
  IntPtr handle,
  Uint32 destination,
  Pointer<Void> requestData,
  Uint16 requestSize,
  Pointer<Void> requestOptions,
  Pointer<Void> replyBuffer,
  Uint32 replySize,
  Uint32 timeoutMs,
);
typedef _IcmpSendEchoDart = int Function(
  int handle,
  int destination,
  Pointer<Void> requestData,
  int requestSize,
  Pointer<Void> requestOptions,
  Pointer<Void> replyBuffer,
  int replySize,
  int timeoutMs,
);
typedef _SendArpC = Uint32 Function(
  Uint32 destination,
  Uint32 source,
  Pointer<Uint32> macAddress,
  Pointer<Uint32> physicalAddressLength,
);
typedef _SendArpDart = int Function(
  int destination,
  int source,
  Pointer<Uint32> macAddress,
  Pointer<Uint32> physicalAddressLength,
);
typedef _GetTableC = Uint32 Function(
  Pointer<Uint8> table,
  Pointer<Uint32> size,
  Int32 order,
);
typedef _GetTableDart = int Function(
  Pointer<Uint8> table,
  Pointer<Uint32> size,
  int order,
);

/// The loaded `iphlpapi.dll` functions.
final class IpHelperApi {
  IpHelperApi._(DynamicLibrary library)
    : _icmpCreateFile = library
          .lookupFunction<_IcmpCreateFileC, _IcmpCreateFileDart>(
            'IcmpCreateFile',
          ),
      _icmpCloseHandle = library
          .lookupFunction<_IcmpCloseHandleC, _IcmpCloseHandleDart>(
            'IcmpCloseHandle',
          ),
      _icmpSendEcho = library.lookupFunction<_IcmpSendEchoC, _IcmpSendEchoDart>(
        'IcmpSendEcho',
      ),
      _sendArp = library.lookupFunction<_SendArpC, _SendArpDart>('SendARP'),
      _getIpAddrTable = library.lookupFunction<_GetTableC, _GetTableDart>(
        'GetIpAddrTable',
      ),
      _getIpForwardTable = library.lookupFunction<_GetTableC, _GetTableDart>(
        'GetIpForwardTable',
      );

  /// Loads `iphlpapi.dll` from the Windows system folder by full path (see
  /// [windowsSystemDirectory]); it is not a Known DLL, so loading it by
  /// bare name would search the application and current folders first.
  ///
  /// Throws [ArgumentError] when it cannot be loaded (not Windows) or a
  /// function is missing, and [UnsupportedError] when the system folder
  /// cannot be found.
  factory IpHelperApi.open() {
    final path = windowsSystemFile('iphlpapi.dll');
    if (path == null) {
      throw UnsupportedError('The Windows system folder was not found.');
    }
    return IpHelperApi._(DynamicLibrary.open(path));
  }

  final _IcmpCreateFileDart _icmpCreateFile;
  final _IcmpCloseHandleDart _icmpCloseHandle;
  final _IcmpSendEchoDart _icmpSendEcho;
  final _SendArpDart _sendArp;
  final _GetTableDart _getIpAddrTable;
  final _GetTableDart _getIpForwardTable;

  /// Opens an ICMP handle, or returns `null` on failure.
  int? icmpOpen() {
    final handle = _icmpCreateFile();
    return handle == _invalidHandle || handle == 0 ? null : handle;
  }

  /// Closes a handle from [icmpOpen].
  void icmpClose(int handle) => _icmpCloseHandle(handle);

  /// Sends one echo request to [destination] (an `IPAddr`, see the library
  /// doc) and waits up to [timeoutMs].
  ///
  /// Returns the reply's round-trip milliseconds, or `null` when no reply
  /// came back or the reply was an error (such as "destination host
  /// unreachable" from a router).
  int? icmpEcho(int handle, int destination, int timeoutMs) {
    const dataSize = 32;
    const replySize = _replyExtra + dataSize;
    final data = calloc<Uint8>(dataSize);
    final reply = calloc<Uint8>(replySize);
    try {
      for (var i = 0; i < dataSize; i++) {
        data[i] = 0x61 + i % 23; // 'abcdefghijklmnopqrstuvw', as ping.exe.
      }
      final replies = _icmpSendEcho(
        handle,
        destination,
        data.cast(),
        dataSize,
        nullptr,
        reply.cast(),
        replySize,
        timeoutMs,
      );
      if (replies == 0) return null;
      final status = _readUint32(reply, _replyStatusOffset);
      if (status != ipSuccess) return null;
      return _readUint32(reply, _replyRttOffset);
    } finally {
      calloc
        ..free(data)
        ..free(reply);
    }
  }

  /// Resolves the MAC address of [destination] (an `IPAddr`) with an ARP
  /// request, or returns `null`. Returns the six bytes as upper-case hex
  /// pairs joined by colons.
  String? sendArp(int destination) {
    final mac = calloc<Uint32>(2);
    final length = calloc<Uint32>();
    try {
      length.value = 6;
      final result = _sendArp(destination, 0, mac, length);
      if (result != noError || length.value != 6) return null;
      final bytes = mac.cast<Uint8>();
      return [
        for (var i = 0; i < 6; i++)
          bytes[i].toRadixString(16).padLeft(2, '0').toUpperCase(),
      ].join(':');
    } finally {
      calloc
        ..free(mac)
        ..free(length);
    }
  }

  /// The PC's connected IPv4 addresses with their masks, as
  /// `(address, mask)` pairs of dotted-quad text.
  List<(String, String)> addressTable() {
    final rows = _readTable(_getIpAddrTable, _addrRowSize);
    return [
      for (final row in rows)
        if (_readUint16(row, 22) & (_addrTypeDisconnected | _addrTypeDeleted) ==
            0)
          (_readAddress(row, 0), _readAddress(row, 8)),
    ];
  }

  /// The next hops of the PC's IPv4 default routes, lowest metric first.
  List<String> defaultGateways() {
    final rows = _readTable(_getIpForwardTable, _forwardRowSize);
    final routes = <(int, String)>[
      for (final row in rows)
        if (_readUint32List(row, 0) == 0 && _readUint32List(row, 4) == 0)
          (_readUint32List(row, 36), _readAddress(row, 12)),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [
      for (final (_, hop) in routes)
        if (hop != '0.0.0.0') hop,
    ];
  }

  /// Calls a `Get*Table` function that fills `DWORD count; ROW rows[]`, and
  /// returns a copy of each row's bytes.
  static List<List<int>> _readTable(_GetTableDart function, int rowSize) {
    final size = calloc<Uint32>();
    var buffer = calloc<Uint8>(4096);
    try {
      size.value = 4096;
      var result = function(buffer, size, 0);
      for (var tries = 0; result == errorInsufficientBuffer && tries < 3;) {
        calloc.free(buffer);
        buffer = calloc<Uint8>(size.value);
        result = function(buffer, size, 0);
        tries++;
      }
      if (result != noError) return const [];
      final count = _readUint32(buffer, 0);
      final available = (size.value - 4) ~/ rowSize;
      final rows = <List<int>>[];
      for (var i = 0; i < count && i < available; i++) {
        final start = 4 + i * rowSize;
        rows.add([for (var j = 0; j < rowSize; j++) buffer[start + j]]);
      }
      return rows;
    } finally {
      calloc
        ..free(size)
        ..free(buffer);
    }
  }

  static int _readUint32(Pointer<Uint8> base, int offset) =>
      base[offset] |
      base[offset + 1] << 8 |
      base[offset + 2] << 16 |
      base[offset + 3] << 24;

  static int _readUint32List(List<int> row, int offset) =>
      row[offset] |
      row[offset + 1] << 8 |
      row[offset + 2] << 16 |
      row[offset + 3] << 24;

  static int _readUint16(List<int> row, int offset) =>
      row[offset] | row[offset + 1] << 8;

  /// Reads an `IPAddr` (network byte order) as dotted-quad text.
  static String _readAddress(List<int> row, int offset) =>
      row.sublist(offset, offset + 4).join('.');
}

/// Converts dotted-quad text, already validated, to an `IPAddr`.
int toIpAddr(String ip) {
  final octets = ip.split('.').map(int.parse).toList();
  return octets[0] | octets[1] << 8 | octets[2] << 16 | octets[3] << 24;
}

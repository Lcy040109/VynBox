import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as win;

/// Owns a non-inheritable, unnamed Windows job for one cross-core session.
/// Attach only the Process.pid returned by a freshly launched backend.
final class WindowsGuard {
  static const minimumMb = 512;
  static const _killOnJobClose = 0x2000;
  win.HANDLE? _job;

  WindowsGuard() {
    if (availableMb() < minimumMb) {
      throw const FormatException('可用物理内存不足 512 MiB，请关闭其他程序后重试。');
    }
    final job = win.CreateJobObject(null, null).value;
    if (!job.isValid) throw const FormatException('无法创建 Windows 进程组。');
    _job = job;
    try {
      using((arena) {
        final limits = arena<_ExtendedLimits>();
        limits.ref.basic.flags = _killOnJobClose;
        final ok = win.SetInformationJobObject(
          job,
          win.JobObjectExtendedLimitInformation,
          limits,
          sizeOf<_ExtendedLimits>(),
        );
        if (!ok.value) throw const FormatException('无法启用后端退出保护。');
      });
    } catch (_) {
      close();
      rethrow;
    }
  }

  /// Available physical memory in MiB. Unknown capacity fails closed.
  static int availableMb() {
    if (!Platform.isWindows) throw const FormatException('仅支持 Windows。');
    return using((arena) {
      final memory = arena<win.MEMORYSTATUSEX>();
      memory.ref.dwLength = sizeOf<win.MEMORYSTATUSEX>();
      if (!win.GlobalMemoryStatusEx(memory).value) {
        throw const FormatException('无法读取系统可用内存。');
      }
      return memory.ref.ullAvailPhys ~/ (1024 * 1024);
    });
  }

  /// The caller must stop a backend if attachment fails.
  void attach(int processId) {
    final job = _job;
    if (job == null ||
        processId <= 0 ||
        processId > 0xffffffff ||
        processId == pid) {
      throw const FormatException('进程组已关闭或后端进程无效。');
    }
    final process = win.OpenProcess(
      win.PROCESS_SET_QUOTA |
          win.PROCESS_TERMINATE |
          win.PROCESS_QUERY_INFORMATION,
      false,
      processId,
    ).value;
    if (!process.isValid) throw const FormatException('无法访问后端进程。');
    try {
      using((arena) {
        final inside = arena<Int32>();
        if (!win.AssignProcessToJobObject(job, process).value ||
            !win.IsProcessInJob(process, job, inside).value ||
            inside.value == 0) {
          throw const FormatException('后端进程未能加入退出保护组。');
        }
      });
    } finally {
      process.close();
    }
  }

  /// Closing the last job handle also terminates remaining processes on a crash.
  void close() {
    final job = _job;
    if (job == null) return;
    if (!job.close().value) throw const FormatException('无法关闭后端进程组。');
    _job = null;
  }

  /// Check both Windows TCP listener tables. Fail on additional listeners
  /// belonging to this process, competing port owners or unavailable evidence.
  static bool ownsListener(int processId, int port) {
    if (!Platform.isWindows || processId <= 0 || port < 1 || port > 65535) {
      return false;
    }
    return using((arena) {
      final v4 = _listeners(arena, win.AF_INET);
      final v6 = _listeners(arena, win.AF_INET6);
      if (v4 == null || v6 == null) return false;
      return _check(v4, processId, port, ipv6: false) &&
          _check(v6, processId, port, ipv6: true);
    });
  }

  static const _ownerPidListener = 3;
  static final _getTable = _ipHelper()
      .lookupFunction<
        Uint32 Function(
          Pointer<Uint8>,
          Pointer<Uint32>,
          Int32,
          Uint32,
          Uint32,
          Uint32,
        ),
        int Function(Pointer<Uint8>, Pointer<Uint32>, int, int, int, int)
      >('GetExtendedTcpTable');

  static DynamicLibrary _ipHelper() => using((arena) {
    const capacity = 32768;
    final path = arena<Uint16>(capacity).cast<Utf16>();
    final length = win.GetSystemDirectory(win.PWSTR(path), capacity).value;
    if (length <= 0 || length >= capacity) {
      throw const FormatException('无法定位系统网络库。');
    }
    return DynamicLibrary.open(
      '${path.toDartString(length: length)}\\iphlpapi.dll',
    );
  });

  static ByteData? _listeners(Arena arena, int family) {
    final size = arena<Uint32>();
    size.value = 8192;
    for (var attempt = 0; attempt < 3; attempt++) {
      final bytes = size.value;
      if (bytes < 4 || bytes > 16 * 1024 * 1024) return null;
      final table = arena<Uint8>(bytes);
      final code = _getTable(table, size, 0, family, _ownerPidListener, 0);
      if (code == win.ERROR_INSUFFICIENT_BUFFER) continue;
      if (code != 0) return null;
      return ByteData.sublistView(table.asTypedList(bytes));
    }
    return null;
  }

  // MIB_TCPTABLE_OWNER_PID and MIB_TCP6TABLE_OWNER_PID start with a
  // DWORD count. Row address and port use network order; PID uses host order.
  static bool _check(
    ByteData data,
    int processId,
    int port, {
    required bool ipv6,
  }) {
    final stride = ipv6 ? 56 : 24;
    final count = data.getUint32(0, Endian.little);
    if (4 + count * stride > data.lengthInBytes) return false;
    var found = false;
    for (var i = 0; i < count; i++) {
      final row = 4 + i * stride;
      final owner = data.getUint32(row + stride - 4, Endian.little);
      final localPort = data.getUint16(row + (ipv6 ? 20 : 8));
      if (owner != processId && localPort != port) continue;
      if (ipv6 ||
          found ||
          owner != processId ||
          localPort != port ||
          data.getUint32(row + 4) != 0x7f000001) {
        return false;
      }
      found = true;
    }
    return ipv6 || found;
  }
}

// JOBOBJECT_EXTENDED_LIMIT_INFORMATION is missing in win32 6.4.
// Model the nested ABI explicitly to retain native padding on both word sizes.
final class _ExtendedLimits extends Struct {
  external _BasicLimits basic;
  @Array(6)
  external Array<Uint64> ioCounters;
  @Array(4)
  external Array<UintPtr> memory;
}

final class _BasicLimits extends Struct {
  @Array(2)
  external Array<Int64> userTime;
  @Uint32()
  external int flags;
  @Array(2)
  external Array<UintPtr> workingSet;
  @Uint32()
  external int activeProcesses;
  @UintPtr()
  external int affinity;
  @Uint32()
  external int priority;
  @Uint32()
  external int scheduling;
}

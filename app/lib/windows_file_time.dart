import 'dart:ffi';

import 'package:ffi/ffi.dart';

// On Windows FileStat.changed is creation time. A same-length rewrite can
// restore LastWriteTime, so use FILE_BASIC_INFO.ChangeTime for prehash reuse.
final _kernel = DynamicLibrary.open('kernel32.dll');
final _open = _kernel
    .lookupFunction<
      IntPtr Function(
        Pointer<Utf16>,
        Uint32,
        Uint32,
        Pointer<Void>,
        Uint32,
        Uint32,
        IntPtr,
      ),
      int Function(Pointer<Utf16>, int, int, Pointer<Void>, int, int, int)
    >('CreateFileW');
final _info = _kernel
    .lookupFunction<
      Int32 Function(IntPtr, Int32, Pointer<Int64>, Uint32),
      int Function(int, int, Pointer<Int64>, int)
    >('GetFileInformationByHandleEx');
final _close = _kernel
    .lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

/// A missing stamp disables reuse. The ordinary Send path reads the bytes.
int? windowsChangeTime(String path) => using((arena) {
  const readAttributes = 0x80, shareReadWriteDelete = 7, openExisting = 3;
  final handle = _open(
    path.toNativeUtf16(allocator: arena),
    readAttributes,
    shareReadWriteDelete,
    nullptr,
    openExisting,
    0,
    0,
  );
  if (handle == -1) return null;
  try {
    // FILE_BASIC_INFO has four 64-bit times then attributes and padding.
    final times = arena<Int64>(5);
    const fileBasicInfo = 0;
    if (_info(handle, fileBasicInfo, times, 5 * sizeOf<Int64>()) == 0) {
      return null;
    }
    return times[3] > 0 ? times[3] : null;
  } finally {
    _close(handle);
  }
});

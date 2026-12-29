import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'lan.dart' show PreparedHash, maxBatchFiles, validName;
import 'qr_image.dart' show maxImageBytes;

/// Only the Android picker creates temporary copies owned by this app.
class FileSelection {
  FileSelection(this.files, [this._folder, this.staged = const {}]);

  final List<File> files;
  // Only private Android copies have a digest from the native copy loop.
  final Map<File, PreparedHash> staged;
  final Directory? _folder;

  Future<void> release() async {
    final folder = _folder;
    if (folder != null) await _remove(folder);
  }
}

Future<void> _remove(Directory folder) async {
  try {
    await folder.delete(recursive: true);
  } on FileSystemException {
    // The OS may have evicted a cache entry. Retry leftovers on next startup.
    if (kDebugMode) debugPrint('UFT picker cleanup deferred');
  }
}

const _prefix = 'uft-pick-';
Future<Directory>? _cache;

Future<Directory> _selectionCache() async {
  final pending = _cache ??= _prepareCache();
  try {
    return await pending;
  } catch (_) {
    if (identical(pending, _cache)) _cache = null;
    rethrow;
  }
}

Future<Directory> _prepareCache() async {
  final cache = await getTemporaryDirectory();
  // A process death can interrupt disposal. Run once before the first pick.
  await for (final entity in cache.list(followLinks: false)) {
    if (entity is Directory && p.basename(entity.path).startsWith(_prefix)) {
      await _remove(entity);
    }
  }
  return cache;
}

typedef PickFiles = Future<FileSelection> Function({PickProgress? progress});
typedef PickedDocument = ({String name, int? size});

/// A local preview has no file handles and cannot be offered to a peer.
class PickProgress {
  PickProgress(this.selected, this.copied);
  final void Function(List<PickedDocument>) selected;
  final ValueChanged<int> copied;
  VoidCallback? _interrupt;
  bool _cancelled = false;

  void cancel() {
    _cancelled = true;
    _interrupt?.call();
  }
}

Future<FileSelection> pickTransferFiles({PickProgress? progress}) async {
  if (Platform.isAndroid) return pickAndroidFiles(progress: progress);
  return FileSelection([for (final x in await openFiles()) File(x.path)]);
}

/// Android's file_selector serializes every byte, even when only a path is
/// needed. The native bridge streams each URI to a distinct private file.
Future<FileSelection> pickAndroidFiles({
  bool qr = false,
  PickProgress? progress,
}) async {
  const channel = MethodChannel('com.jeerovan.uft/files');
  final folder = await (await _selectionCache()).createTemp(_prefix);
  final id = p.basename(folder.path);
  // Isolate late updates from a cancelled pick and from QR image imports.
  final updates = MethodChannel('${channel.name}/$id');
  try {
    if (!qr && progress != null) {
      if (progress._cancelled) {
        await _remove(folder);
        return FileSelection(const []);
      }
      progress._interrupt = () => unawaited(_interruptPick(channel, id));
      updates.setMethodCallHandler((call) async {
        if (progress._cancelled) return;
        if (call.method == 'selected' && call.arguments is List) {
          final entries = call.arguments as List;
          if (entries.length > maxBatchFiles) return;
          final files = <PickedDocument>[];
          for (final entry in entries) {
            if (entry case {'name': String name, 'size': int? size}
                when validName(name) && (size == null || size >= 0)) {
              files.add((name: name, size: size));
            } else {
              return;
            }
          }
          progress.selected(files);
        } else if (call.method == 'copied' && call.arguments is int) {
          progress.copied(call.arguments as int);
        }
      });
    }
    final paths = await channel.invokeListMethod<Object>('choose', {
      'folder': id,
      if (!qr && progress != null) 'progress': true,
      'maxFiles': qr ? 1 : maxBatchFiles,
      if (!qr) 'hash': true,
      if (qr) 'maxBytes': maxImageBytes,
    });
    if (paths == null || paths.isEmpty) {
      await _remove(folder);
      return FileSelection(const []);
    }
    final files = <File>[];
    final staged = <File, PreparedHash>{};
    for (final (index, entry) in paths.indexed) {
      if (entry is String) {
        // QR imports and older native pickers return only the path.
        files.add(File(entry));
      } else if (entry
          case {
            'path': String path,
            'size': int size,
            'modified': int modified,
            'sha256': String hash,
          }
          when !qr &&
              p.dirname(path) == p.join(folder.path, '$index') &&
              size >= 0 &&
              RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
        final file = File(path);
        files.add(file);
        staged[file] = (
          hash: hash,
          size: size,
          modified: modified,
          changed: null,
        );
      } else {
        throw const FormatException('Invalid document selection');
      }
    }
    return FileSelection(files, folder, staged);
  } catch (_) {
    await _remove(folder);
    rethrow;
  } finally {
    if (!qr && progress != null) {
      progress._interrupt = null;
      updates.setMethodCallHandler(null);
    }
  }
}

Future<void> _interruptPick(MethodChannel channel, String id) async {
  try {
    await channel.invokeMethod<void>('cancelPick', id);
  } on PlatformException {
    // A closing activity can no longer interrupt the worker. Discard its reply.
  } on MissingPluginException {
    // Older pickers only return the final selection.
  }
}

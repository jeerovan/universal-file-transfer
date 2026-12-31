import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'app_name.dart';
import 'lan.dart';

const _files = MethodChannel('com.jeerovan.uft/files');

String get defaultLocation => defaultTargetPlatform == TargetPlatform.iOS
    ? 'Files → $appName'
    : 'Downloads';

final _locations = Expando<String>();
String savedLocation(File file) => _locations[file] ?? defaultLocation;

const _pictures = {
  '.jpg',
  '.jpeg',
  '.png',
  '.gif',
  '.webp',
  '.heic',
  '.heif',
  '.bmp',
  '.avif',
  '.tiff',
  '.tif',
  '.dng',
};
const _movies = {
  '.mp4',
  '.mov',
  '.m4v',
  '.mkv',
  '.avi',
  '.webm',
  '.3gp',
  '.mpeg',
  '.mpg',
};

// Called only after length and SHA-256 verification. A gallery refusal is
// recoverable while the staged file is still available. A failed final save
// must propagate to the transport instead of producing a receipt.
Future<File> publishReceivedFile(
  File part,
  File destination,
  bool replace,
  bool Function() stopped,
) async {
  if (stopped()) throw Cancelled();
  final android = defaultTargetPlatform == TargetPlatform.android;
  final ios = defaultTargetPlatform == TargetPlatform.iOS;
  final name = p.basename(destination.path);
  final ext = p.extension(name).toLowerCase();
  final video = _movies.contains(ext);
  if (video || _pictures.contains(ext)) {
    if (ios) {
      final preview = await _savePhoto(part, name, video, stopped);
      if (preview != null) {
        _locations[preview] = 'Photos';
        return preview;
      }
    }
    if (android) {
      File? saved;
      try {
        final directory = await _files.invokeMethod<String>(
          'galleryDirectory',
          {'path': part.path, 'video': video},
        );
        if (directory != null && p.isAbsolute(directory)) {
          await Directory(directory).create(recursive: true);
          saved = await commitFile(
            part,
            File(p.join(directory, name)),
            replace,
            stopped,
          );
        }
      } on PlatformException {
        // Unsupported media or unavailable gallery. Keep the original bytes.
      } on FileSystemException {
        // The public media folder may be read-only.
      }
      if (saved != null) {
        _locations[saved] = 'Gallery';
        await _indexAndroid(saved);
        return saved;
      }
    }
  }
  final file = await commitFile(part, destination, replace, stopped);
  if (android) await _indexAndroid(file);
  return file;
}

Future<void> _indexAndroid(File file) async {
  try {
    await _files.invokeMethod<void>('scan', file.path);
  } on PlatformException {
    // The file itself is already committed in public storage.
  }
}

// Photos grants add-only access. Keep a temporary Quick Look preview for
// the receipt without requesting read access to the user's photo library.
Future<File?> _savePhoto(
  File part,
  String name,
  bool video,
  bool Function() stopped,
) async {
  Directory? folder;
  File? preview;
  var saved = false;
  try {
    final allowed = await _files.invokeMethod<bool>('requestPhotos');
    // Permission prompts can outlive a transfer. Do not submit a change
    // to Photos after the sender or receiver has cancelled.
    if (stopped()) throw Cancelled();
    if (allowed != true) return null;
    final cache = Directory(p.join(Directory.systemTemp.path, 'uft-previews'));
    await cache.create(recursive: true);
    folder = await cache.createTemp();
    preview = await part.rename(p.join(folder.path, name));
    if (stopped()) throw Cancelled();
    saved =
        await _files.invokeMethod<bool>('addPhoto', {
          'path': preview.path,
          'video': video,
        }) ==
        true;
    return saved ? preview : null;
  } on PlatformException {
    return null;
  } on FileSystemException {
    return null;
  } finally {
    if (!saved) {
      await preview?.rename(part.path);
      await folder?.delete();
    }
  }
}

// Adapted from LocalSend v1.19.1 directories.dart. Android's path_provider
// Downloads directory is app-specific, so ask Android for public Downloads.
Future<Directory> receiveDirectory() async {
  final Directory target;
  switch (defaultTargetPlatform) {
    case TargetPlatform.android:
      final path = await _files.invokeMethod<String>('downloads');
      if (path == null) throw const FileSystemException();
      target = Directory(path);
    case TargetPlatform.iOS:
      target = await getApplicationDocumentsDirectory();
    default:
      final downloads = await getDownloadsDirectory();
      final home =
          Platform.environment[Platform.isWindows ? 'USERPROFILE' : 'HOME'];
      if (downloads == null && home == null) throw const FileSystemException();
      target = downloads ?? Directory(p.join(home!, 'Downloads'));
  }
  if (!p.isAbsolute(target.path)) throw const FileSystemException();
  return target.create(recursive: true);
}

// Desktop "open" can execute a program or follow a shortcut. Only hand
// recognized documents and media to the desktop shell. Other files stay saved.
const _documents = {
  '.txt',
  '.log',
  '.md',
  '.csv',
  '.json',
  '.xml',
  '.yaml',
  '.yml',
  '.pdf',
  '.rtf',
  '.doc',
  '.docx',
  '.xls',
  '.xlsx',
  '.ppt',
  '.pptx',
  '.odt',
  '.ods',
  '.odp',
  '.epub',
  '.pages',
  '.numbers',
  '.key',
  '.bmp',
  '.gif',
  '.jpeg',
  '.jpg',
  '.png',
  '.tif',
  '.tiff',
  '.webp',
  '.avif',
  '.heic',
  '.heif',
  '.svg',
  '.ico',
  '.mp3',
  '.wav',
  '.flac',
  '.aac',
  '.m4a',
  '.ogg',
  '.opus',
  '.aiff',
  '.mp4',
  '.m4v',
  '.mov',
  '.avi',
  '.mkv',
  '.webm',
  '.mpeg',
  '.mpg',
  '.zip',
  '.7z',
  '.rar',
  '.tar',
  '.gz',
};

Future<void> showReceivedFolder(File file) async {
  final folder = file.absolute.parent.path;
  if (defaultTargetPlatform == TargetPlatform.macOS) {
    // Ask NSWorkspace directly. A detached open process can start without
    // ever bringing Finder forward from the sandbox.
    if (await _files.invokeMethod<bool>('open', folder) != true) {
      throw const FileSystemException('Could not open the saved folder.');
    }
    return;
  }
  await Process.start(Platform.isWindows ? 'explorer.exe' : 'xdg-open', [
    folder,
  ], mode: ProcessStartMode.detached);
}

/// Returns a user-facing explanation only if opening failed.
Future<String?> openReceivedFile(File file, bool Function() current) async {
  const failure =
      'Check that the file is still available and that you have an app that can open it.';
  try {
    final path = file.absolute.path;
    if ((Platform.isWindows || Platform.isMacOS || Platform.isLinux) &&
        !_documents.contains(p.extension(path).toLowerCase())) {
      return 'For safety, this file type can’t be opened here. You can find it in the saved folder.';
    }
    if (await FileSystemEntity.type(path, followLinks: false) !=
        FileSystemEntityType.file) {
      return 'This file is no longer available at its saved location.';
    }
    if (!current()) return null;
    if (await _files.invokeMethod<bool>('open', path) == true) return null;
  } on Exception {
    // Do not display native errors, which can include private paths.
  }
  return failure;
}

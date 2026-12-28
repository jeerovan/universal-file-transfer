import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

const _files = MethodChannel('com.jeerovan.uft/files');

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

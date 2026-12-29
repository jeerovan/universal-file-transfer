import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;

import 'app_name.dart';

// Public display aliases only. Never use a hostname, account or hardware ID.
class DeviceNames {
  DeviceNames(this._directory);
  final Future<Directory> Function() _directory;
  String value = _generate();

  static const maxLength = 24;
  static final _valid = RegExp(
    r"^[\p{L}\p{N}][\p{L}\p{M}\p{N} ._'-]*$",
    unicode: true,
  );

  static String? parse(Object? raw) {
    if (raw is! String || raw.length > maxLength * 2) return null;
    final name = raw.trim();
    if (name.runes.length > maxLength || !_valid.hasMatch(name)) return null;
    return name;
  }

  static String? fromHeader(String? header) {
    if (header == null || header.length > 128) return null;
    try {
      return parse(utf8.decode(base64Url.decode(header)));
    } on FormatException {
      return null;
    }
  }

  static String _generate() {
    final random = Random.secure();
    String pick(String words) {
      final choices = words.split(' ');
      return choices[random.nextInt(choices.length)];
    }

    final color = pick(
      'Amber Aqua Blue Bronze Coral Copper Jade Golden Green Indigo Ivory Lavender Lime Mint Olive Pearl Pink Red Ruby Sage Silver Sky Snow Violet',
    );
    final animal = pick(
      'Bear Bison Crane Deer Dolphin Dove Eagle Falcon Finch Fox Gecko Heron Koala Lion Lynx Otter Owl Panda Parrot Penguin Puma Raven Robin Seal Swan Tiger Turtle Whale Wolf Zebra',
    );
    return '$color $animal';
  }

  Future<File> _file() async {
    const name = 'device-name.txt';
    final folder = await _directory();
    final file = File(p.join(folder.path, name));
    // Windows path_provider derives this folder from the EXE's ProductName.
    // Keep existing installations on their original alias file across updates.
    if (Platform.isWindows &&
        p.basename(folder.path) == appName &&
        !await file.exists()) {
      final previous = File(
        p.join(folder.parent.path, 'universal_file_transfer', name),
      );
      if (await previous.exists()) return previous;
    }
    return file;
  }

  Future<void> load() async {
    try {
      final file = await _file();
      if (await file.exists()) {
        final saved = parse(await file.readAsString());
        if (saved != null) {
          value = saved;
          return;
        }
      }
      await save(value);
    } on Exception {
      // Keep the temporary alias if application storage is unavailable.
    }
  }

  Future<void> save(String input) async {
    final name = parse(input);
    if (name == null) throw const FormatException('Invalid device name');
    final file = await _file();
    await file.writeAsString(name, flush: true);
    value = name;
  }
}

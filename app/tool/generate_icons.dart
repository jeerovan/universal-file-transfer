// Run from app/ with dart tool/generate_icons.dart after updating ../logo.png.
import 'dart:convert';
import 'dart:io';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  final original = img.decodePng(File('../logo.png').readAsBytesSync())!;
  if (original.width != original.height || original.width < 1024) {
    throw FormatException('Expected a square logo at least 1024 pixels wide.');
  }
  final sizes = <int, img.Image>{};
  img.Image resize(int size) => sizes.putIfAbsent(
    size,
    () => img.copyResize(
      original,
      width: size,
      interpolation: img.Interpolation.average,
    ),
  );
  void png(String path, int size) {
    final file = File(path);
    file.parent.createSync(recursive: true);
    file.writeAsBytesSync(img.encodePng(resize(size)));
  }

  png('assets/logo.png', 256);
  const res = 'android/app/src/main/res';
  png('$res/drawable-nodpi/launcher_logo.png', 432);
  for (final (density, size) in const [
    ('mdpi', 48),
    ('hdpi', 72),
    ('xhdpi', 96),
    ('xxhdpi', 144),
    ('xxxhdpi', 192),
  ]) {
    png('$res/mipmap-$density/ic_launcher.png', size);
  }

  for (final platform in ['ios', 'macos']) {
    final folder = p.join(
      platform,
      'Runner',
      'Assets.xcassets',
      'AppIcon.appiconset',
    );
    final contents = File(p.join(folder, 'Contents.json')).readAsStringSync();
    final catalog = jsonDecode(contents) as Map<String, Object?>;
    for (final entry in catalog['images'] as List<Object?>) {
      final item = entry as Map<String, Object?>;
      final points = double.parse((item['size'] as String).split('x').first);
      final scale = int.parse((item['scale'] as String).split('x').first);
      png(p.join(folder, item['filename'] as String), (points * scale).round());
    }
  }
  final icons = [16, 20, 24, 32, 40, 48, 64, 128, 256].map(resize).toList();
  File('windows/runner/resources/app_icon.ico')
      .writeAsBytesSync(img.IcoEncoder().encodeImages(icons));
}

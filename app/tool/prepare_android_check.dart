import 'dart:io';

import 'package:path/path.dart' as p;

// The Flutter integration runner can use the Gradle namespace for cleanup on
// a cold build, even when applicationId differs. Isolate BOTH before building.
const _app = 'com.jeerovan.universal_file_transfer';
const _test = 'com.jeerovan.uft.locatecheck';

void main() {
  final output = prepareCheck(Directory.current);
  stdout.writeln('Prepared the isolated source at ${p.relative(output.path)}');
}

Directory prepareCheck(Directory app) {
  final build = Directory(p.join(app.path, 'build'))..createSync();
  final output = build.createTempSync('location-');
  void copy(File file) {
    if (p.basename(file.path) == 'GeneratedPluginRegistrant.java') return;
    final relative = p.relative(file.path, from: app.path);
    final target = File(p.join(output.path, relative));
    target.parent.createSync(recursive: true);
    if (relative.endsWith('.kt') || relative.endsWith('.gradle.kts')) {
      target.writeAsStringSync(file.readAsStringSync().replaceAll(_app, _test));
    } else if (relative.endsWith('AndroidManifest.xml')) {
      target.writeAsStringSync(
        file.readAsStringSync().replaceAll(
          'android:label="GlobalSend"',
          'android:label="UFT Location Check"',
        ),
      );
    } else {
      file.copySync(target.path);
    }
  }

  for (final path in [
    'lib',
    'assets',
    'licenses',
    'pubspec.yaml',
    'pubspec.lock',
    'THIRD_PARTY_NOTICES.md',
    '.metadata',
    'android/app/src/main',
    'android/app/src/debug',
    'android/gradle',
    'android/build.gradle.kts',
    'android/settings.gradle.kts',
    'android/gradle.properties',
    'android/gradlew',
    'android/gradlew.bat',
    'android/app/build.gradle.kts',
    'tool/android_receive_check.dart',
  ]) {
    final source = p.joinAll([app.path, ...p.posix.split(path)]);
    if (Directory(source).existsSync()) {
      Directory(source)
          .listSync(recursive: true, followLinks: false)
          .whereType<File>()
          .forEach(copy);
    } else {
      copy(File(source));
    }
  }
  final gradle = File(p.join(output.path, 'android', 'app', 'build.gradle.kts'))
      .readAsStringSync();
  if (!gradle.contains('namespace = "$_test"') ||
      !gradle.contains('applicationId = "$_test"') ||
      gradle.contains(_app)) {
    throw StateError('Test build identity is not isolated');
  }
  return output;
}

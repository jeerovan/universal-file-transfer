import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import '../integration_test/android_peer.dart';
import '../tool/prepare_android_check.dart';

void main() {
  test('the Android launcher and device tests use the GlobalSend package', () {
    const id = 'one.jeero.globalsend';
    expect(AndroidPeer.package, id);
    final app = Directory(p.join('android', 'app'));
    final gradle = File(p.join(app.path, 'build.gradle.kts'))
        .readAsStringSync();
    expect(gradle, contains('namespace = "$id"'));
    expect(gradle, contains('applicationId = "$id"'));
    final activity = File(
      p.joinAll([
        app.path,
        'src',
        'main',
        'kotlin',
        ...id.split('.'),
        'MainActivity.kt',
      ]),
    );
    expect(activity.readAsStringSync(), startsWith('package $id'));
  });

  test(
    'cold Android test build and installed APK use only the test identity',
    () {
      final output = prepareCheck(Directory.current);
      addTearDown(() => output.deleteSync(recursive: true));
      final app = Directory(p.join(output.path, 'android', 'app'));
      expect(
        File(p.join(output.path, 'assets', 'logo.png')).existsSync(),
        isTrue,
      );
      final gradle = File(p.join(app.path, 'build.gradle.kts'))
          .readAsStringSync();
      expect(gradle, contains('namespace = "com.jeerovan.uft.locatecheck"'));
      expect(
        gradle,
        contains('applicationId = "com.jeerovan.uft.locatecheck"'),
      );
      expect(gradle, isNot(contains('com.jeerovan.universal_file_transfer')));
      expect(gradle, isNot(contains(AndroidPeer.package)));
      final activity = app
          .listSync(recursive: true)
          .whereType<File>()
          .singleWhere((f) => p.basename(f.path) == 'MainActivity.kt');
      expect(
        activity.readAsStringSync(),
        startsWith('package com.jeerovan.uft.locatecheck'),
      );
      final manifest = File(
        p.join(app.path, 'src', 'main', 'AndroidManifest.xml'),
      ).readAsStringSync();
      expect(manifest, contains('android:label="UFT Location Check"'));
      expect(manifest, contains(r'${applicationId}.received'));
      expect(manifest, isNot(contains('com.jeerovan.universal_file_transfer')));
      expect(manifest, isNot(contains(AndroidPeer.package)));
    },
  );
}

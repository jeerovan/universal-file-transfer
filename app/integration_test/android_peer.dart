import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Use only with the explicitly selected, authorized Android test device.
/// Never retain screen contents, which can include a live pairing invitation.
class AndroidPeer {
  AndroidPeer(this.device, this.tester);
  final String device;
  final WidgetTester tester;
  static const package = 'com.jeerovan.universal_file_transfer';
  Future<String> shell(List<String> args) async {
    final result = await Process.run('adb', [
      '-s',
      device,
      'shell',
      '-tt',
      ...args,
    ]).timeout(const Duration(seconds: 8));
    if (result.exitCode != 0) throw StateError('Device UI unavailable');
    return result.stdout as String;
  }

  Future<String> screen() async {
    for (var attempt = 0; attempt < 3; attempt++) {
      final xml = await shell([
        'uiautomator',
        'dump',
        '--compressed',
        '/dev/tty',
      ]);
      if (xml.contains('package="$package"')) {
        expect(
          xml.contains('Session log') || xml.contains('Copy log'),
          isFalse,
          reason: 'Android session controls stay out of the UI',
        );
        return xml;
      }
      if (xml.contains('<node')) break;
      // A sleeping display can yield an empty tree during a long test.
      await shell(['input', 'keyevent', '224']);
      await tester.pump(const Duration(milliseconds: 500));
    }
    throw StateError('Test app must be visible on the phone');
  }

  Future<void> tap(String xml, String label, {bool fileRow = false}) async {
    final button = RegExp(r'<node [^>]+>')
        .allMatches(xml)
        .map((m) => m[0]!)
        .where(
          (node) =>
              node.contains('package="$package"') &&
              node.contains('clickable="true"') &&
              node.contains('enabled="true"') &&
              (node.contains('content-desc="$label"') ||
                  node.contains('text="$label"') ||
                  (fileRow && node.contains(label))),
        )
        .single;
    final match = RegExp(r'bounds="\[(\d+),(\d+)\]\[(\d+),(\d+)\]"')
        .firstMatch(button)!;
    int mid(int i) => (int.parse(match[i]!) + int.parse(match[i + 2]!)) ~/ 2;
    await shell(['input', 'tap', mid(1).toString(), mid(2).toString()]);
  }
}

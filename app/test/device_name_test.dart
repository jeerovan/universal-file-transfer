import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/device_name.dart';
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/invitation.dart';

void main() {
  test(
    'friendly names survive restarts and edits without using host names',
    () async {
      final dir = await Directory.systemTemp.createTemp('uft-alias-');
      addTearDown(() => dir.delete(recursive: true));
      DeviceNames install() => DeviceNames(() async => dir);
      final first = install();
      await first.load();
      expect(first.value, matches(RegExp(r'^[A-Z][a-z]+ [A-Z][a-z]+$')));
      final next = install();
      await next.load();
      expect(next.value, first.value);
      await next.save('  Debian Desk  ');
      final again = install();
      await again.load();
      expect(again.value, 'Debian Desk');
      await expectLater(again.save('bad\nname'), throwsFormatException);
      expect(again.value, 'Debian Desk');
    },
  );

  test(
    'Windows keeps the saved device name after the GlobalSend rename',
    () async {
      final root = await Directory.systemTemp.createTemp('uft-upgrade-');
      addTearDown(() => root.delete(recursive: true));
      final old = await Directory(p.join(root.path, 'universal_file_transfer'))
          .create();
      final current = await Directory(p.join(root.path, 'GlobalSend')).create();
      await DeviceNames(() async => old).save('Mint Falcon');

      DeviceNames launch() => DeviceNames(() async => current);
      final upgraded = launch();
      await upgraded.load();
      expect(upgraded.value, 'Mint Falcon');
      await upgraded.save('Blue Fox');
      final restarted = launch();
      await restarted.load();
      expect(restarted.value, 'Blue Fox');
    },
    skip: !Platform.isWindows,
  );

  test('QR invitations carry an optional public name', () {
    final now = DateTime.now();
    final invite = Invitation.issue(
      [('192.168.1.10', 5467)],
      List.filled(32, 5),
      now,
      session: true,
      deviceName: 'Blue Finch',
    );
    expect(Invitation.parse(invite.encode(), now).deviceName, 'Blue Finch');
  });

  test('Wi-Fi names are bounded and optional on old peers', () {
    final pin = token(32);
    const address = ('192.168.3.7', 12345);
    final link = WifiLink.parse('192.168.3.9/24')!;
    WifiPeer received(String? name) {
      final peer = WifiPeer(address, pin, 'linux', name: name);
      return WifiPeer.decode(peer.encode(), address.$1, link)!;
    }

    expect(received('Debian Desk').label, 'Debian Desk');
    expect(received('मेरा फोन').label, 'मेरा फोन');
    expect(received(null).label, startsWith('Linux'));
    for (final bad in ['', '   ', 'a' * 25, 'a\u202eb', 'A\nB', 'a\u0000b']) {
      expect(received(bad).name, isNull);
    }
  });
}

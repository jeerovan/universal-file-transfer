import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:universal_file_transfer/discovery.dart';
import 'package:universal_file_transfer/wifi.dart';

void main() {
  testWidgets('Wi-Fi and Ethernet coexist, unplug and rejoin independently', (
    tester,
  ) async {
    const channel = MethodChannel('com.jeerovan.uft/wifi');
    final messenger = tester.binding.defaultBinaryMessenger;
    final native = [
      '192.168.20.3/24',
      '10.4.1.8/24',
      'not a link',
      '127.0.0.1/8',
    ];
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'links');
      return native;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final discovery = platformDiscovery();
    var links = await discovery.readLinks();
    expect(links.length, 2);
    expect(WifiLink.forPeer(links, '192.168.20.4')?.address, '192.168.20.3');
    expect(WifiLink.forPeer(links, '10.4.1.9')?.address, '10.4.1.8');
    expect(WifiLink.forPeer(links, '10.4.1.255'), isNull);
    native.removeAt(1);
    links = await discovery.readLinks();
    expect(WifiLink.forPeer(links, '10.4.1.9'), isNull);
    expect(WifiLink.forPeer(links, '192.168.20.4'), isNotNull);
    native.addAll(['10.4.0.2/16', '10.4.1.10/24']);
    expect(
      WifiLink.forPeer(await discovery.readLinks(), '10.4.1.9')?.address,
      '10.4.1.10',
    );
  });
}

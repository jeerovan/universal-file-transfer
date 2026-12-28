import 'package:flutter_test/flutter_test.dart';
import 'package:uft_evaluation/rtc.dart';

void main() {
  test('only host candidates on the chosen LAN address survive', () {
    const good = 'a=candidate:1 1 udp 222 192.168.5.1 55555 typ host';
    const loop = 'a=candidate:2 1 udp 222 127.0.0.1 55555 typ host';
    const relay = 'a=candidate:3 1 udp 222 192.168.5.1 55555 typ relay';
    const other = 'a=candidate:4 1 udp 222 10.1.1.2 55555 typ host';
    expect(
      localSdp('v=0\r\n$loop\r\n$good\r\n$relay\r\n$other\r\n', '192.168.5.1'),
      'v=0\r\n$good\r\n',
    );
    expect(() => localSdp('$relay\r\n', '192.168.5.1'), throwsStateError);
    expect(() => localSdp('$loop\r\n', '127.0.0.1'), throwsStateError);
  });
}

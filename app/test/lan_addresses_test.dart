import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:universal_file_transfer/lan.dart';

class _Address extends Fake implements InterfaceAddress {
  _Address(this.address);
  @override
  final String address;
}

class _Adapter implements NetworkInterface {
  _Adapter(this.name, String host, {this.index = 1})
    : addresses = [_Address(host)];

  @override
  final String name;
  @override
  final int index;
  @override
  final List<InterfaceAddress> addresses;
}

void main() {
  final cellular = _Adapter('rmnet0', '10.2.3.4', index: 2);
  final tunnel = _Adapter('tun0', 'fd12::1', index: 3);
  final wifi = _Adapter('wlan0', '192.168.1.7');
  final hotspot = _Adapter('swlan0', '192.168.43.1');

  test(
    'residual cellular, VPN and empty interfaces never authorize a mobile QR',
    () {
      expect(
        selectLanAddresses([cellular, tunnel], platform: 'android'),
        isEmpty,
      );
      expect(selectLanAddresses([], platform: 'android'), isEmpty);
      expect(
        selectLanAddresses([
          _Adapter('pdp_ip0', '10.2.3.4'),
          _Adapter('utun5', 'fd12::1'),
        ], platform: 'ios'),
        isEmpty,
      );
    },
  );

  test('offline Wi-Fi excludes unrelated cellular and tunnel addresses', () {
    expect(selectLanAddresses([cellular, tunnel, wifi], platform: 'android'), [
      '192.168.1.7',
    ]);
  });

  test('a phone hosting a hotspot can pair without upstream internet', () {
    expect(selectLanAddresses([cellular, hotspot], platform: 'android'), [
      '192.168.43.1',
    ]);
    expect(
      selectLanAddresses([
        _Adapter('ap0', '192.168.10.1'),
      ], platform: 'android'),
      ['192.168.10.1'],
    );
    expect(
      selectLanAddresses([
        _Adapter('bridge100', '172.20.10.1'),
      ], platform: 'ios'),
      ['172.20.10.1'],
    );
  });

  test('Wi-Fi loss removes the endpoint even if the VPN has the same IP', () {
    final vpn = _Adapter('tun0', '192.168.1.7', index: 3);
    expect(selectLanAddresses([wifi, vpn], platform: 'android'), [
      '192.168.1.7',
    ]);
    expect(selectLanAddresses([vpn], platform: 'android'), isEmpty);
  });

  test('physical Ethernet is usable for LAN pairing even on mobile', () {
    expect(
      selectLanAddresses(
        [_Adapter('eth0', '192.168.2.5'), cellular, tunnel],
        platform: 'android',
        verifiedLan: {'192.168.2.5'},
      ),
      ['192.168.2.5'],
    );
    expect(
      selectLanAddresses(
        [_Adapter('en4', '192.168.2.6')],
        platform: 'ios',
        verifiedLan: {'192.168.2.6'},
      ),
      ['192.168.2.6'],
    );
    expect(
      selectLanAddresses([_Adapter('en4', '192.168.2.6')], platform: 'ios'),
      isEmpty,
    );
  });

  test('desktop Ethernet works without discovery or internet', () {
    for (final (system, name) in [
      ('linux', 'enp3s0'),
      ('macos', 'en1'),
      ('windows', 'Ethernet'),
    ]) {
      expect(
        selectLanAddresses([_Adapter(name, '192.168.2.4')], platform: system),
        ['192.168.2.4'],
      );
    }
  });

  test('desktop virtual adapters alone cannot keep a QR alive', () {
    for (final (system, name) in [
      ('linux', 'docker0'),
      ('macos', 'utun3'),
      ('windows', 'vEthernet (Default Switch)'),
    ]) {
      expect(
        selectLanAddresses([_Adapter(name, '172.17.0.1')], platform: system),
        isEmpty,
      );
    }
  });

  test('Windows uses link type even if the user renamed the adapter', () {
    final wired = _Adapter('Desk', '10.10.1.2', index: 7);
    final virtual = _Adapter('Ethernet 3', '10.10.1.3', index: 9);
    expect(
      selectLanAddresses(
        [wired, virtual],
        platform: 'windows',
        lanIndexes: {7},
      ),
      ['10.10.1.2'],
    );
    expect(
      selectLanAddresses([virtual], platform: 'windows', lanIndexes: {}),
      isEmpty,
    );
  });

  test('only LAN addresses on eligible interfaces can be advertised', () {
    expect(
      selectLanAddresses([
        _Adapter('wlan0', 'fd12::2'),
        _Adapter('wlan0', '127.0.0.1'),
        _Adapter('wlan0', '192.0.2.1'),
        _Adapter('wlan0', '169.254.2.2'),
        wifi,
        wifi,
      ], platform: 'android'),
      ['192.168.1.7', 'fd12::2'],
    );
  });
}

import 'dart:io';

import 'package:flutter/services.dart';

import 'discovery.dart';
import 'lan.dart';

const _channel = MethodChannel('com.jeerovan.uft/wifi');

// Windows adapter names are localized and user-editable. Ask the runner
// which Ethernet and Wi-Fi links are up, independently of Wi-Fi discovery.
Future<List<String>> pairingAddresses() async {
  if (!Platform.isWindows) return localAddresses();
  final indexes = await _channel.invokeListMethod<int>('lanInterfaces');
  return localAddresses(lanIndexes: indexes?.toSet() ?? {});
}

WifiDiscovery platformDiscovery() => WifiDiscovery(
  readLink: () async =>
      WifiLink.parse(await _channel.invokeMethod<String>('link')),
  setListening: Platform.isAndroid
      ? (enabled) async {
          try {
            await _channel.invokeMethod<void>('listen', enabled);
          } on PlatformException {
            if (enabled) rethrow;
          }
        }
      : null,
);

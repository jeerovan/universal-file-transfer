import 'dart:io';

import 'package:flutter/services.dart';

import 'discovery.dart';
import 'lan.dart';

const _channel = MethodChannel('com.jeerovan.uft/wifi');

Future<List<WifiLink>> _links() async {
  final raw = await _channel.invokeListMethod<String>('links') ?? const [];
  return raw.map(WifiLink.parse).nonNulls.toList();
}

// Windows adapter names are localized and user-editable. Mobile adapters
// may include wired accessories alongside the usual hotspot interfaces.
Future<List<String>> pairingAddresses() async {
  if (Platform.isAndroid || Platform.isIOS || Platform.isLinux) {
    final addresses = <String>{};
    try {
      addresses.addAll((await _links()).map((l) => l.address));
    } on PlatformException {
      // The existing offline hotspot/name checks still work.
    } on MissingPluginException {
      // A standalone test may have no native runner.
    }
    return localAddresses(verifiedLan: addresses);
  }
  if (!Platform.isWindows) return localAddresses();
  final indexes = await _channel.invokeListMethod<int>('lanInterfaces');
  return localAddresses(lanIndexes: indexes?.toSet() ?? {});
}

WifiDiscovery platformDiscovery() => WifiDiscovery(
  readLinks: _links,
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

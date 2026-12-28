import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'device_name.dart';
import 'invitation.dart';

/// A connected Wi-Fi adapter, identified by the OS rather than the default
/// internet route. A phone can have an active cellular route at the same time.
class WifiLink {
  WifiLink._(this.address, this.prefix, this._network, this._broadcast);

  final String address;
  final int prefix, _network, _broadcast;
  String get broadcast => [
    for (final shift in [24, 16, 8, 0]) (_broadcast >> shift) & 255,
  ].join('.');

  static int _number(String ip) =>
      InternetAddress(ip).rawAddress
          .fold(0, (value, byte) => (value << 8) | byte);

  static WifiLink? parse(String? value) {
    if (value == null) return null;
    final parts = value.split('/');
    if (parts.length != 2 || parts.first.contains(':') || !isLan(parts.first)) {
      return null;
    }
    final prefix = int.tryParse(parts.last);
    if (prefix == null || prefix < 8 || prefix > 30) return null;
    final mask = (1 << (32 - prefix)) - 1;
    final address = _number(parts.first);
    final link = WifiLink._(
      parts.first,
      prefix,
      address & ~mask,
      address | mask,
    );
    return link.contains(parts.first) ? link : null;
  }

  bool contains(String ip) {
    if (ip.contains(':') || !isLan(ip)) return false;
    final number = _number(ip);
    return number > _network && number < _broadcast;
  }
}

class WifiPeer {
  WifiPeer(this.endpoint, this.pin, this.platform, {this.name});
  final String? name;
  final Endpoint endpoint;
  final String pin, platform;
  static const platforms = {
    'android': 'Android',
    'ios': 'iOS',
    'windows': 'Windows',
    'macos': 'macOS',
    'linux': 'Linux',
  };
  String get label => name ?? '${platforms[platform]} · ${pin.substring(0, 5)}';

  // The pin is public and rotates with the invitation. No capability, file
  // metadata, system hostname, hardware identifier or supplied address.
  List<int> encode() => utf8.encode(
    jsonEncode({
      'v': 'uft-wifi/1',
      'os': platform,
      if (name != null) 'name': name,
      'pin': pin,
      'port': endpoint.$2,
    }),
  );

  static WifiPeer? decode(List<int> bytes, String source, WifiLink link) {
    if (bytes.length > 256 || !link.contains(source)) return null;
    try {
      final data = jsonDecode(utf8.decode(bytes));
      if (data
          case {
            'v': 'uft-wifi/1',
            'os': String os,
            'pin': String pin,
            'port': int port,
          }
          when platforms.containsKey(os) &&
              port >= 1024 &&
              port <= 65535 &&
              pin.length == 44) {
        final digest = base64Url.decode(pin);
        if (digest.length == 32 && base64UrlEncode(digest) == pin) {
          return WifiPeer(
            (source, port),
            pin,
            os,
            name: DeviceNames.parse(data['name']),
          );
        }
      }
    } on FormatException {
      // Unrelated traffic on the same port.
    }
    return null;
  }
}

enum DiscoveryState { checking, offline, listening, unavailable }

class WifiDiscovery {
  WifiDiscovery({required this.readLink, this.setListening});
  final Future<WifiLink?> Function() readLink;
  final Future<void> Function(bool enabled)? setListening;
  void Function()? onChanged;
  static const port = 48632;
  static final group = InternetAddress('239.255.77.86');
  static const _interval = Duration(seconds: 3);
  final _clock = Stopwatch()..start();
  final _seen = <String, (WifiPeer, Duration)>{};
  List<WifiPeer> get peers => [for (final item in _seen.values) item.$1];
  DiscoveryState state = DiscoveryState.checking;
  RawDatagramSocket? _listener, _out;
  WifiLink? _link;
  Timer? _timer;
  int _generation = 0;
  bool _multicast = false;

  Future<bool> allows(String local, String remote) async {
    final link = _link;
    if (state != DiscoveryState.listening ||
        link == null ||
        link.address != local ||
        !link.contains(remote)) {
      return false;
    }
    final current = await readLink();
    return _link == link &&
        current?.address == local &&
        current?.prefix == link.prefix;
  }

  Future<String?> check(WifiPeer peer) async {
    final local = _link?.address;
    if (local == null ||
        _seen[peer.pin]?.$1 != peer ||
        !await allows(local, peer.endpoint.$1)) {
      return null;
    }
    return local;
  }

  void start(Invitation invite) {
    stop();
    final generation = _generation;
    Future<void> poll() async {
      try {
        final link = await readLink();
        if (_generation != generation) return;
        final endpoint = invite.endpoints
            .where((e) => e.$1 == link?.address)
            .firstOrNull;
        if (link == null || endpoint == null) {
          _release();
          _state(
            link == null ? DiscoveryState.offline : DiscoveryState.unavailable,
          );
        } else {
          if (_link?.address != link.address || _link?.prefix != link.prefix) {
            _release();
            await _open(link, invite.pin, generation);
          }
          if (_generation != generation) return;
          final packet = WifiPeer(
            endpoint,
            invite.pin,
            Platform.operatingSystem,
            name: invite.deviceName,
          ).encode();
          _out!.send(packet, InternetAddress(link.broadcast), port);
          if (_multicast) _out!.send(packet, group, port);
          _state(DiscoveryState.listening);
          final before = _seen.length;
          _seen.removeWhere(
            (_, entry) => _clock.elapsed - entry.$2 >= _interval * 3,
          );
          if (_seen.length != before) onChanged?.call();
        }
      } catch (_) {
        if (_generation != generation) return;
        _release();
        _state(DiscoveryState.unavailable);
      }
      if (_generation == generation) _timer = Timer(_interval, poll);
    }

    unawaited(poll());
  }

  Future<void> _open(WifiLink link, String ownPin, int generation) async {
    final listener = await RawDatagramSocket.bind(
      InternetAddress.anyIPv4,
      port,
      reuseAddress: true,
      reusePort: !Platform.isWindows,
    );
    if (_generation != generation) {
      listener.close();
      return;
    }
    _listener = listener;
    final out = await RawDatagramSocket.bind(InternetAddress(link.address), 0);
    if (_generation != generation) {
      out.close();
      return;
    }
    _out = out;
    out.broadcastEnabled = true;
    _link = link;
    await setListening?.call(true);
    if (_generation != generation) return;
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    if (_generation != generation) return;
    final adapter = interfaces
        .where((i) => i.addresses.any((a) => a.address == link.address))
        .firstOrNull;
    if (adapter == null) throw const SocketException('Wi-Fi changed');
    try {
      listener.joinMulticast(group, adapter);
      out.setRawOption(
        RawSocketOption(
          RawSocketOption.levelIPv4,
          RawSocketOption.IPv4MulticastInterface,
          InternetAddress(link.address).rawAddress,
        ),
      );
      out.multicastHops = 1;
      _multicast = true;
    } catch (_) {
      // Directed broadcast still works on networks without multicast.
    }
    listener.listen(
      (event) {
        if (event != RawSocketEvent.read || listener != _listener) return;
        final packet = listener.receive();
        if (packet == null) return;
        final peer = WifiPeer.decode(packet.data, packet.address.address, link);
        if (peer == null || peer.pin == ownPin) return;
        final old = _seen[peer.pin]?.$1;
        if (old == null && _seen.length >= 64) return;
        if (old?.endpoint == peer.endpoint &&
            old?.platform == peer.platform &&
            old?.name == peer.name) {
          _seen[peer.pin] = (old!, _clock.elapsed);
        } else {
          _seen[peer.pin] = (peer, _clock.elapsed);
          onChanged?.call();
        }
      },
      onError: (Object _) {
        if (_listener != listener) return;
        _release();
        _state(DiscoveryState.unavailable);
      },
    );
  }

  void _state(DiscoveryState next) {
    if (state == next) return;
    state = next;
    onChanged?.call();
  }

  void _release() {
    if (_link != null) unawaited(setListening?.call(false));
    _listener?.close();
    _out?.close();
    _listener = _out = null;
    _multicast = false;
    _link = null;
    _seen.clear();
  }

  void stop() {
    _generation++;
    _timer?.cancel();
    _release();
    state = DiscoveryState.checking;
  }
}

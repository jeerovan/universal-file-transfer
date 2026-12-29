import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'device_name.dart';
import 'invitation.dart';

/// A connected Wi-Fi or Ethernet adapter, identified by the OS rather than the default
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

  // A second LAN may overlap a broader subnet already on this device.
  static WifiLink? forPeer(Iterable<WifiLink> links, String source) {
    WifiLink? best;
    for (final link in links) {
      if (link.contains(source) &&
          (best == null || link.prefix > best.prefix)) {
        best = link;
      }
    }
    return best;
  }
}

class WifiPeer {
  WifiPeer(this.endpoint, this.pin, this.platform, {this.name, this.codeTag});
  final String? name, codeTag;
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
      if (codeTag != null) 'tag': codeTag,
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
            codeTag: data['tag'] is String ? data['tag'] as String : null,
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
  WifiDiscovery({required this.readLinks, this.setListening});
  final Future<List<WifiLink>> Function() readLinks;
  final Future<void> Function(bool enabled)? setListening;
  void Function()? onChanged;
  static const port = 48632;
  static final group = InternetAddress('239.255.77.86');
  static const _interval = Duration(seconds: 3);
  final _clock = Stopwatch()..start();
  final _seen = <String, (WifiPeer, Duration)>{};
  List<WifiPeer> get peers => [for (final item in _seen.values) item.$1];
  DiscoveryState state = DiscoveryState.checking;
  String? codeTag;
  RawDatagramSocket? _listener;
  final _senders = <WifiLink, RawDatagramSocket>{};
  final _multicast = <WifiLink>{};
  Timer? _timer;
  int _generation = 0;

  Future<bool> allows(String local, String remote) async {
    final link = _senders.keys.where((l) => l.address == local).firstOrNull;
    if (state != DiscoveryState.listening ||
        link == null ||
        !link.contains(remote)) {
      return false;
    }
    final current = await readLinks();
    return _senders.containsKey(link) &&
        current.any((l) => l.address == local && l.prefix == link.prefix);
  }

  Future<String?> check(WifiPeer peer) async {
    final local = WifiLink.forPeer(_senders.keys, peer.endpoint.$1)?.address;
    if (local == null ||
        _seen[peer.pin]?.$1 != peer ||
        !await allows(local, peer.endpoint.$1) ||
        _seen[peer.pin]?.$1 != peer) {
      return null;
    }
    return local;
  }

  void start(Invitation invite) {
    stop();
    final generation = _generation;
    Future<void> poll() async {
      try {
        final links = await readLinks();
        if (_generation != generation) return;
        final ports = Map.fromEntries(
          invite.endpoints.map((e) => MapEntry(e.$1, e.$2)),
        );
        final usable = {
          for (final link in links)
            if (ports.containsKey(link.address)) link.address: link,
        };
        if (usable.isEmpty) {
          _release();
          _state(
            links.isEmpty ? DiscoveryState.offline : DiscoveryState.unavailable,
          );
        } else {
          if (_senders.keys.any(
            (link) => usable[link.address]?.prefix != link.prefix,
          )) {
            _release();
          }
          if (_senders.length != usable.length) {
            await _open(usable.values, invite.pin, generation);
          }
          if (_generation != generation) return;
          var announced = false;
          for (final MapEntry(key: link, value: out) in _senders.entries) {
            final packet = WifiPeer(
              (link.address, ports[link.address]!),
              invite.pin,
              Platform.operatingSystem,
              name: invite.deviceName,
              codeTag: codeTag,
            ).encode();
            try {
              out.send(packet, InternetAddress(link.broadcast), port);
              announced = true;
              if (_multicast.contains(link)) out.send(packet, group, port);
            } on SocketException {
              // Another local adapter may still be usable.
            }
          }
          if (!announced) throw const SocketException('Local network changed');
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

  Future<void> _open(
    Iterable<WifiLink> links,
    String ownPin,
    int generation,
  ) async {
    final existing = _listener;
    final listener =
        existing ??
        await RawDatagramSocket.bind(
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
    if (existing == null) await setListening?.call(true);
    if (_generation != generation) return;
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
    );
    if (_generation != generation || _listener != listener) return;
    for (final link in links) {
      if (_senders.keys.any((l) => l.address == link.address)) continue;
      final adapter = interfaces
          .where((i) => i.addresses.any((a) => a.address == link.address))
          .firstOrNull;
      if (adapter == null) continue;
      RawDatagramSocket? out;
      try {
        out = await RawDatagramSocket.bind(InternetAddress(link.address), 0);
        out.broadcastEnabled = true;
      } on SocketException {
        out?.close();
        if (_generation != generation || _listener != listener) return;
        // Retry this adapter on the next poll without losing the other LAN.
        continue;
      }
      if (_generation != generation || _listener != listener) {
        out.close();
        return;
      }
      _senders[link] = out;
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
        _multicast.add(link);
      } catch (_) {
        // Directed broadcast still works on networks without multicast.
      }
    }
    if (_senders.isEmpty) throw const SocketException('Local network changed');
    if (existing != null) return;
    listener.listen(
      (event) {
        if (event != RawSocketEvent.read || listener != _listener) return;
        final packet = listener.receive();
        if (packet == null) return;
        final link = WifiLink.forPeer(_senders.keys, packet.address.address);
        if (link == null) return;
        final peer = WifiPeer.decode(packet.data, packet.address.address, link);
        if (peer == null || peer.pin == ownPin) return;
        observe(peer, _clock.elapsed);
      },
      onError: (Object _) {
        if (_listener != listener) return;
        _release();
        _state(DiscoveryState.unavailable);
      },
    );
  }

  void observe(WifiPeer peer, Duration now) {
    final entry = _seen[peer.pin];
    // A dual-homed peer announces the same pin from both addresses. Keep
    // the route under the user's tap until it misses two announcements.
    if (entry != null &&
        entry.$1.endpoint != peer.endpoint &&
        now - entry.$2 < _interval * 2) {
      return;
    }
    final old = entry?.$1;
    if (old == null && _seen.length >= 64) return;
    if (old?.endpoint == peer.endpoint &&
        old?.platform == peer.platform &&
        old?.name == peer.name &&
        old?.codeTag == peer.codeTag) {
      _seen[peer.pin] = (old!, now);
    } else {
      _seen[peer.pin] = (peer, now);
      onChanged?.call();
    }
  }

  void _state(DiscoveryState next) {
    if (state == next) return;
    state = next;
    onChanged?.call();
  }

  void _release() {
    if (_listener != null) unawaited(setListening?.call(false));
    _listener?.close();
    for (final out in _senders.values) {
      out.close();
    }
    _senders.clear();
    _listener = null;
    _multicast.clear();
    _seen.clear();
  }

  void stop() {
    _generation++;
    _timer?.cancel();
    _release();
    state = DiscoveryState.checking;
  }
}

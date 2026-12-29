import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'device_name.dart';

typedef Endpoint = (String, int);

class Expired implements Exception {}

/// Opaque, one-use signaling credentials. The server address isn't QR input.
class RoomTicket {
  final String id, join;
  RoomTicket(this.id, this.join) {
    if (!RegExp(r'^[\w-]{22}$').hasMatch(id) ||
        !RegExp(r'^[\w-]{32}$').hasMatch(join)) {
      throw const FormatException('Invalid pairing room');
    }
  }
}

String token(int bytes) {
  final random = Random.secure();
  return base64UrlEncode(List.generate(bytes, (_) => random.nextInt(256)));
}

// Literal RFC 1918 or IPv6 unique-local addresses only. No DNS, zone IDs,
// link-local metadata endpoints, or IPv4-mapped IPv6 literals.
bool isLan(String host) {
  final ip = InternetAddress.tryParse(host);
  if (ip == null || host.contains('%')) return false;
  final b = ip.rawAddress;
  if (b.length == 16) return b[0] & 0xfe == 0xfc;
  return b.join('.') == host &&
      (b[0] == 10 ||
          (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
          (b[0] == 192 && b[1] == 168));
}

class Invitation {
  static const lifetime = Duration(minutes: 5);
  static const maxHosts = 4;
  final List<Endpoint> endpoints;
  final String id, secret, pin;
  final DateTime expires;
  final bool session;
  final String? deviceName;
  final RoomTicket? room;
  Invitation._(
    List<Endpoint> endpoints,
    this.id,
    this.secret,
    this.pin,
    this.expires,
    this.session,
    this.deviceName, [
    this.room,
  ]) : endpoints = List.unmodifiable(endpoints);

  Invitation withRoom(RoomTicket ticket) => Invitation._(
    endpoints,
    id,
    secret,
    pin,
    expires,
    true,
    deviceName,
    ticket,
  );

  factory Invitation.issue(
    List<Endpoint> hosts,
    List<int> digest,
    DateTime now, {
    bool session = false,
    String? deviceName,
  }) => Invitation._(
    hosts,
    token(16),
    token(32),
    base64UrlEncode(digest),
    now.add(lifetime),
    session,
    DeviceNames.parse(deviceName),
  );

  String encode() => jsonEncode({
    'v': 'uft/1',
    if (room case final ticket?) 'rtc': [ticket.id, ticket.join],
    if (session) 'session': 1,
    if (deviceName != null) 'name': deviceName,
    'id': id,
    'token': secret,
    'pin': pin,
    'exp': expires.millisecondsSinceEpoch,
    'hosts': [
      for (final (h, p) in endpoints) [h, p],
    ],
  });

  factory Invitation.parse(String text, DateTime now) {
    const invalid = FormatException('Invalid transfer code');
    if (text.length > 2048) throw invalid;
    Object? data;
    try {
      data = jsonDecode(text);
    } on FormatException {
      throw invalid;
    }
    if (data case {
      'v': 'uft/1',
      'id': String id,
      'token': String secret,
      'exp': int expiry,
      'pin': String pin,
      'hosts': List<dynamic> hosts,
    }) {
      bool valid(String value, int size) {
        if (!RegExp(r'^[a-zA-Z0-9_-]+={0,2}$').hasMatch(value)) return false;
        try {
          final decoded = base64Url.decode(value);
          return decoded.length == size && base64UrlEncode(decoded) == value;
        } on FormatException {
          return false;
        }
      }

      final session = (data as Map)['session'] == 1;
      final room = switch (data['rtc']) {
        [String room, String join] when session => RoomTicket(room, join),
        null when !data.containsKey('rtc') => null,
        _ => throw invalid,
      };
      if (!valid(id, 16) ||
          !valid(secret, 32) ||
          (hosts.isEmpty ? room == null || pin.isNotEmpty : !valid(pin, 32)) ||
          hosts.length > maxHosts) {
        throw invalid;
      }
      if (expiry <= now.millisecondsSinceEpoch) throw Expired();
      if (expiry >
          now
              .add(lifetime)
              .add(const Duration(seconds: 30))
              .millisecondsSinceEpoch) {
        throw invalid;
      }
      final endpoints = <Endpoint>[];
      for (final entry in hosts) {
        if (entry case [String host, int port]
            when isLan(host) && port >= 1024 && port <= 65535) {
          endpoints.add((host, port));
        } else {
          throw invalid;
        }
      }
      return Invitation._(
        endpoints,
        id,
        secret,
        pin,
        DateTime.fromMillisecondsSinceEpoch(expiry),
        session,
        DeviceNames.parse(data['name']),
        room,
      );
    }
    throw invalid;
  }
}

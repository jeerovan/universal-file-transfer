import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import 'device_name.dart';
import 'join_words.dart';

typedef Endpoint = (String, int);

class Expired implements Exception {}

/// Opaque, one-use signaling credentials. The server address isn't QR input.
class RoomTicket {
  final String id, join;
  final JoinCode? hostCode;
  RoomTicket(this.id, this.join, {this.hostCode}) {
    if (!RegExp(r'^[\w-]{22}$').hasMatch(id) ||
        !RegExp(r'^[\w-]{32}$').hasMatch(join)) {
      throw const FormatException('Invalid pairing room');
    }
  }
}

/// A single-use capability. Only its purpose-specific derivatives cross
/// the network. QR sessions keep their own independently generated secret.
class JoinCode {
  JoinCode._(this._value);
  final String _value;
  static final _words = joinVocabulary.trim().split(RegExp(r'\s+'));
  static final _lookup = {
    for (final word in _words) ...{
      word: word,
      if (word.length > 4) word.substring(0, 4): word,
    },
  };

  static JoinCode generate() {
    final random = Random.secure();
    return JoinCode._(
      List.generate(6, (_) => _words[random.nextInt(_words.length)]).join(' '),
    );
  }

  static JoinCode? parse(String text) {
    if (text.length > 100 || !RegExp(r'^[A-Za-z\s-]+$').hasMatch(text)) {
      return null;
    }
    final parts = text.trim().toLowerCase().split(RegExp(r'[\s-]+'));
    if (parts.length != 6) return null;
    final words = parts.map((s) => _lookup[s]);
    if (words.contains(null)) return null;
    return JoinCode._(words.join(' '));
  }

  String get display => _value;

  String _derive(String purpose, int bytes) {
    final key = Hmac(sha256, utf8.encode(_value));
    final digest = key.convert(utf8.encode('globalsend/join/1/$purpose'));
    return base64UrlEncode(digest.bytes.sublist(0, bytes));
  }

  RoomTicket get ticket => RoomTicket(
    _derive('room', 16).replaceAll('=', ''),
    _derive('admission', 24),
  );

  // Authenticate the advertised certificate without broadcasting the code.
  String tag(String pin) => _derive('wifi/$pin', 16);

  Invitation invitation(
    DateTime expires, {
    Endpoint? endpoint,
    String pin = '',
    String? name,
    bool internet = true,
  }) => Invitation._(
    [?endpoint],
    _derive('session', 16),
    _derive(endpoint == null ? 'signaling' : 'lan/$pin', 32),
    pin,
    expires,
    true,
    name,
    internet ? ticket : null,
  );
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

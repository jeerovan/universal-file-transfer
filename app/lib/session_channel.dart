import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'lan.dart';

/// The caller verifies the peer and opens an ordered, reliable channel first.
FileSession attachDataChannel(
  RTCDataChannel channel, {
  required bool initiator,
  String? peerName,
  Future<void> Function()? disposePeer,
}) {
  if (channel.state != RTCDataChannelState.RTCDataChannelOpen) throw Rejected();
  final packets = StreamController<Object>();
  final partial = BytesBuilder(copy: false);
  channel.onDataChannelState = (state) {
    if (state == RTCDataChannelState.RTCDataChannelClosed &&
        !packets.isClosed) {
      unawaited(packets.close());
    }
  };
  channel.onMessage = (message) {
    if (packets.isClosed) return;
    try {
      if (message.isBinary) {
        if (partial.length != 0) throw Rejected();
        packets.add(message.binary);
      } else {
        final text = message.text;
        if (text.length > 16385 ||
            (!text.startsWith('+') && !text.startsWith('.'))) {
          throw Rejected();
        }
        partial.add(base64Decode(text.substring(1)));
        if (partial.length > 1024 * 1024) throw Rejected();
        if (text.startsWith('.')) packets.add(utf8.decode(partial.takeBytes()));
      }
    } catch (e) {
      packets.addError(e);
    }
  };
  Future<void> write(Object packet) async {
    if (packet is Uint8List) {
      await channel.send(RTCDataChannelMessage.fromBinary(packet));
      return;
    }
    // Bound individual SCTP messages even for a large manifest.
    final bytes = utf8.encode(packet as String);
    for (var pos = 0; pos < bytes.length; pos += 12000) {
      final end = (pos + 12000).clamp(0, bytes.length);
      final prefix = end == bytes.length ? '.' : '+';
      await channel.send(
        RTCDataChannelMessage(prefix + base64Encode(bytes.sublist(pos, end))),
      );
    }
  }

  // The native channel orders frames. Keep all frames of a single packet
  // together when a withdrawal or heartbeat races a fragmented manifest.
  var pending = Future<void>.value();
  return FileSession.dataChannel(
    initiator: initiator,
    peerName: peerName,
    messages: packets.stream,
    send: (packet) => pending = pending.then((_) => write(packet)),
    disconnect: () async {
      try {
        await channel.close();
      } finally {
        if (!packets.isClosed) unawaited(packets.close());
        await disposePeer?.call();
      }
    },
  );
}

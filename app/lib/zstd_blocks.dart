import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:zstd_dart/zstd_dart.dart';

/// Optional file encoding. Every block is an independent Zstandard frame.
abstract final class ZstdBlocks {
  static const size = 256 * 1024;
  static const sample = 64 * 1024;

  static bool worthwhile(int original, int encoded) =>
      encoded > 0 && encoded * 10 < original * 9;

  static Future<bool> shouldTry(String path, int length) {
    // For a small file, evaluate the only block once as we send it. Three
    // overlapping probes would cost more than encoding the entire file.
    if (length <= 3 * sample) return Future.value(length > 16);
    return Isolate.run(() {
      final file = File(path).openSync();
      try {
        var packed = 0;
        for (final start in [0, (length - sample) ~/ 2, length - sample]) {
          file.setPositionSync(start);
          final bytes = file.readSync(sample);
          if (bytes.length != sample) return false;
          packed += ZstdCodec.compress(bytes, level: 1).length;
        }
        return worthwhile(3 * sample, packed);
      } finally {
        file.closeSync();
      }
    });
  }

  /// A null result keeps the original bytes, including on mixed-content files.
  static Future<Uint8List?> encode(Uint8List original) => Isolate.run(() {
    final encoded = ZstdCodec.compress(original, level: 1);
    return worthwhile(original.length, encoded.length) ? encoded : null;
  });

  static Future<Uint8List> decode(Uint8List encoded, int original) async {
    if (original <= 0 ||
        original > size ||
        !worthwhile(original, encoded.length) ||
        encoded.length < 6) {
      throw const FormatException('Invalid block lengths');
    }
    return Isolate.run(() => _decodeFrame(encoded, original));
  }

  static Uint8List _decodeFrame(Uint8List encoded, int original) {
    // Our one-shot encoder produces single-segment frames with a known
    // content size, no dictionary and no checksum. For this subset the
    // decoder window equals that size. Reject other headers before allocation.
    final header = ByteData.sublistView(encoded);
    final length = switch (encoded[4]) {
      0x20 => encoded[5],
      0x60 when encoded.length >= 7 => header.getUint16(5, Endian.little) + 256,
      0xa0 when encoded.length >= 9 => header.getUint32(5, Endian.little),
      _ => -1,
    };
    if (header.getUint32(0, Endian.little) != 0xfd2fb528 ||
        length != original) {
      throw const FormatException('Unexpected Zstandard frame');
    }
    // ZSTD_decompress also accepts concatenated and skippable frames. Walk
    // just the block headers (RFC 8878 §3.1.1.2) to enforce one exact frame.
    var offset = 5 + (1 << (encoded[4] >> 6));
    while (true) {
      if (offset + 3 > encoded.length) {
        throw const FormatException('Truncated Zstandard block');
      }
      final bits =
          header.getUint16(offset, Endian.little) | (encoded[offset + 2] << 16);
      final type = (bits >> 1) & 3;
      if (type == 3) throw const FormatException('Reserved block type');
      // Run-length blocks store a single repeated byte.
      offset += 3 + (type == 1 ? 1 : bits >> 3);
      if (bits.isOdd) break;
    }
    if (offset != encoded.length) {
      throw const FormatException('Unexpected Zstandard frame boundary');
    }
    final bytes = ZstdCodec.decompress(encoded, maxOutputBytes: original);
    if (bytes.length != original) {
      throw const FormatException('Invalid decoded length');
    }
    return bytes;
  }
}

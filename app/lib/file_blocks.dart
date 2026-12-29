import 'dart:typed_data';

import 'zstd_blocks.dart';

/// One file block. Only worthwhile Zstandard frames are shorter than original.
typedef FileBlock = ({Uint8List data, int original});

/// Groups adjacent bytes from one range. In the optional HTTPS framing each
/// block has a four-byte length. The approved range determines its output size.
class FileBlocks {
  FileBlocks(this._remaining, {this.framed = false, bool receiving = false})
    : _age = receiving && !framed ? (Stopwatch()..start()) : null;

  final bool framed;
  final Stopwatch? _age;
  int _remaining;
  int _untilBoundary = ZstdBlocks.size;
  int? _encodedLength;
  Uint8List? _buffer;
  int _used = 0;

  bool get complete => _remaining == 0;
  int get buffered => _used;

  Iterable<FileBlock> add(List<int> chunk) sync* {
    if (!framed && chunk.length > _remaining - _used) {
      throw const FormatException('Data exceeds file range');
    }
    final bytes = chunk is Uint8List ? chunk : Uint8List.fromList(chunk);
    var pos = 0;
    while (pos < bytes.length) {
      if (complete) throw const FormatException('Extra file data');
      final original = _remaining.clamp(1, _untilBoundary);
      final header = framed && _encodedLength == null;
      final needed = header ? 4 : _encodedLength ?? original;
      final end = (pos + needed - _used).clamp(pos, bytes.length);
      // Never retain the backing TLS buffers for a long series of tiny reads.
      final Uint8List data;
      if (_used == 0 && end - pos == needed) {
        data = Uint8List.sublistView(bytes, pos, end);
      } else {
        data = _buffer ??= Uint8List(needed);
        data.setRange(_used, _used + end - pos, bytes, pos);
      }
      _used += end - pos;
      pos = end;
      if (_used < needed) break;
      _buffer = null;
      _used = 0;
      if (header) {
        final length = ByteData.sublistView(data).getUint32(0);
        if (length != original &&
            (length < 6 || !ZstdBlocks.worthwhile(original, length))) {
          throw const FormatException('Invalid file block length');
        }
        _encodedLength = length;
      } else {
        _encodedLength = null;
        _remaining -= original;
        _untilBoundary = ZstdBlocks.size;
        _age?.reset();
        yield (data: data, original: original);
      }
    }
    // Show progress on slow links, keeping the next codec boundary intact.
    if (_used > 0 && _age != null && _age.elapsed.inSeconds >= 1) {
      final data = Uint8List.sublistView(_buffer!, 0, _used);
      _used = 0;
      _buffer = null;
      _age.reset();
      _remaining -= data.length;
      _untilBoundary -= data.length;
      yield (data: data, original: data.length);
    }
  }
}

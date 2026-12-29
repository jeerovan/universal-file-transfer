import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:universal_file_transfer/file_blocks.dart';
import 'package:universal_file_transfer/zstd_blocks.dart';

Uint8List length(int n) => (ByteData(4)..setUint32(0, n)).buffer.asUint8List();

void main() {
  const size = ZstdBlocks.size;

  test(
    'a slow raw stream can flush early without shifting the next block',
    () async {
      final range = FileBlocks(size + 2, receiving: true);
      expect(range.add([1]), isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 1050));
      expect(range.add([2]).single.data, [1, 2]);
      expect(range.add(Uint8List(size)).map((b) => b.original), [size - 2, 2]);
      expect(range.complete, isTrue);
    },
  );

  test(
    'a raw overrun cannot publish the final block or count it as progress',
    () {
      final range = FileBlocks(5);
      expect(range.add([1, 2]), isEmpty);
      final writes = <FileBlock>[];
      expect(
        () => writes.addAll(range.add([3, 4, 5, 6])),
        throwsFormatException,
      );
      expect(writes, isEmpty);
      expect(range.complete, isFalse);
    },
  );

  test('fragmented HTTPS lengths, a raw block and a packed tail stay in their range', () async {
    final raw = Uint8List(size)..[size - 1] = 7;
    final tail = Uint8List(3000)..[1] = 3;
    final packed = (await ZstdBlocks.encode(tail))!;
    final range = FileBlocks(raw.length + tail.length, framed: true);
    final first = length(raw.length);
    for (final byte in first) {
      expect(range.add([byte]), isEmpty);
    }
    expect(range.add(raw.sublist(0, size - 1)), isEmpty);
    final one = range.add([
      7,
      ...length(packed.length),
      ...packed.take(2),
    ]).single;
    expect(one.original, size);
    expect(one.data, orderedEquals(raw));
    expect(range.complete, isFalse);
    final two = range.add(packed.sublist(2)).single;
    expect(
      await ZstdBlocks.decode(two.data, two.original),
      orderedEquals(tail),
    );
    expect(range.complete, isTrue);
    expect(() => range.add([0]).toList(), throwsFormatException);
  });

  test(
    'invalid compressed sizes fail before the advertised body is buffered',
    () {
      for (final n in [0, 1, 5, 90, 101, 0xffffffff]) {
        final range = FileBlocks(100, framed: true);
        expect(() => range.add(length(n)).toList(), throwsFormatException);
        expect(range.complete, isFalse);
      }
    },
  );
}

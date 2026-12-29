import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/zstd_blocks.dart';
import 'package:zstd_dart/zstd_dart.dart';

const block = 256 * 1024;

// A file read can return fewer than the requested 64 KiB without reaching EOF.
class _ShortRead extends Fake implements File {
  _ShortRead(this.source);
  final File source;

  @override
  String get path => source.path;

  @override
  Future<int> length() => source.length();

  @override
  Stream<List<int>> openRead([int? start, int? end]) async* {
    if (start != 0) {
      yield* source.openRead(start, end);
      return;
    }
    yield* source.openRead(0, 8192);
    yield* source.openRead(8192, end);
  }
}

Uint8List noise(int size) {
  final rng = Random(28);
  return Uint8List.fromList(List.generate(size, (_) => rng.nextInt(256)));
}

Future<void> until(bool Function() ready) async {
  final limit = Stopwatch()..start();
  while (!ready() && limit.elapsed < const Duration(seconds: 5)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ready(), isTrue);
}

void main() {
  late Directory root, dest;
  late FileSession tx, rx;
  late List<Object> packets, credits;
  late List<int> sent, written;
  late List<int> acknowledged;
  late List<Outcome> results;
  late StreamController<Object> up, down;
  late List<File> saves;
  late bool hold;
  late int delivered;
  Object? Function(Object)? change;
  Object? failure;
  List<Uint8List> frames() => packets.whereType<Uint8List>().toList();
  int packed() => packets
      .whereType<String>()
      .where((s) => jsonDecode(s)['op'] == 'zstd')
      .length;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('uft-zstd-');
    dest = await root.createTemp('peer-');
    up = StreamController<Object>();
    down = StreamController<Object>();
    packets = [];
    credits = [];
    sent = [];
    acknowledged = [];
    written = [];
    results = [];
    saves = [];
    hold = false;
    delivered = 0;
    change = null;
    failure = null;
    tx = FileSession.dataChannel(
      initiator: true,
      messages: up.stream,
      send: (packet) async {
        packets.add(packet);
        final forwarded = change == null ? packet : change!(packet);
        if (forwarded != null) down.add(forwarded);
      },
      disconnect: () async {},
    );
    rx = FileSession.dataChannel(
      initiator: false,
      messages: down.stream.map((packet) {
        if (packet is Uint8List) delivered += packet.length;
        return packet;
      }),
      send: (packet) async {
        final credit = packet is String && jsonDecode(packet)['op'] == 'credit';
        if (credit) {
          acknowledged.add(jsonDecode(packet)['bytes'] as int);
        }
        if (hold && credit) {
          credits.add(packet);
        } else {
          up.add(packet);
        }
      },
      disconnect: () async {},
    );
    tx.onResult = rx.onResult = results.add;
    rx.onSaved = (_, file) {
      saves.add(file);
    };
    rx.onDisconnect = (e) {
      failure = e;
    };
    tx.report = (phase, n) {
      if (phase == Phase.transferring) sent.add(n);
    };
    rx.report = (phase, n) {
      if (phase == Phase.transferring) written.add(n);
    };
  });

  tearDown(() async {
    await Future.wait([tx.close(), rx.close()]);
    await Future.wait([up.close(), down.close()]);
    await root.delete(recursive: true);
  });

  Future<File> file(String name, List<int> bytes) =>
      File(p.join(root.path, name)).writeAsBytes(bytes);
  Future<void> offer(List<File> files) async {
    await tx.offer(files);
    await until(() => rx.incoming);
  }

  Future<void> approve() => rx.accept(dest, rx.files.map((f) => f.id).toSet());
  Future<void> done() async {
    await until(() => results.length == 2);
    expect(results, [Outcome.completed, Outcome.completed]);
  }

  test('accepted files use the original hash and a repeat downloads again at the same path', () async {
    final plain = Uint8List(3 * block + 4096);
    final a = await file('a.bin', plain);
    await offer([a, await file('omit', noise(1000))]);
    expect(frames(), isEmpty);
    expect(packed(), 0);
    final item = rx.files.first;
    expect(item.hash, sha256.convert(plain).toString());
    await rx.accept(dest, {item.id});
    await done();
    expect(frames().every((f) => f.length <= 16384), isTrue);
    expect(frames().fold<int>(0, (a, f) => a + f.length), lessThan(4096));
    expect(packed(), 4);
    expect(sent.last, plain.length);
    expect(written.last, plain.length);
    expect(rx.hasReceived(item.hash), isTrue);
    expect(await saves.single.readAsBytes(), orderedEquals(plain));
    final previous = saves.single.path;
    results.clear();
    await offer([a]);
    expect(rx.files.single.hash, item.hash);
    expect(rx.bytes, 0);
    final before = delivered;
    await approve();
    await done();
    expect(delivered, greaterThan(before));
    expect(saves, hasLength(2));
    expect(saves.last.path, previous);
    expect(saves.last.parent.path, dest.path);
    expect(await dest.list().length, 1);
    expect(await saves.last.readAsBytes(), orderedEquals(plain));
  });

  test(
    'random prefix and raw first block followed by compressed blocks and tail',
    () async {
      final bytes = Uint8List(3 * block + 9000)..setAll(0, noise(block));
      await offer([await file('mixed.mp4', bytes)]);
      await approve();
      await done();
      expect(packed(), 3);
      expect(frames().take(16).fold<int>(0, (n, f) => n + f.length), block);
      expect(await saves.single.readAsBytes(), orderedEquals(bytes));
    },
  );

  test(
    'expanded bytes stop at the 512 KiB window then continue on write credit',
    () async {
      hold = true;
      final input = Uint8List(5 * block);
      await offer([await file('file', input)]);
      await approve();
      await until(() => credits.length >= 2);
      expect(sent.last, 2 * block);
      expect(written.last, 2 * block);
      expect(tx.bytes, 2 * block);
      expect(frames().length, 2);
      hold = false;
      credits.forEach(up.add);
      await done();
      expect(written.last, input.length);
      expect(sent.last, input.length);
      expect(await saves.single.length(), input.length);
    },
  );

  test(
    'savings threshold is strict for probes and individual blocks',
    () async {
      expect(ZstdBlocks.worthwhile(100, 90), isFalse);
      expect(ZstdBlocks.worthwhile(100, 91), isFalse);
      expect(ZstdBlocks.worthwhile(100, 89), isTrue);
      final samples = noise(8 * block);
      final middle = (samples.length - ZstdBlocks.sample) ~/ 2;
      samples.fillRange(middle, middle + ZstdBlocks.sample, 0);
      final mixed = await file('center-only', samples);
      expect(await ZstdBlocks.shouldTry(mixed.path, samples.length), isTrue);
      for (final size in [255, 256, 65791, 65792, block]) {
        final plain = Uint8List(size);
        final encoded = (await ZstdBlocks.encode(plain))!;
        expect(
          ZstdCodec.decompress(encoded, maxOutputBytes: size),
          orderedEquals(plain),
        );
        expect(await ZstdBlocks.decode(encoded, size), orderedEquals(plain));
      }
    },
  );

  test('a block cannot hide a second frame with no output', () async {
    final data = (await ZstdBlocks.encode(Uint8List(block)))!;
    for (final suffix in [
      [0x50, 0x2a, 0x4d, 0x18, 0, 0, 0, 0],
      [0x28, 0xb5, 0x2f, 0xfd, 0x20, 0, 1, 0, 0],
    ]) {
      await expectLater(
        ZstdBlocks.decode(Uint8List.fromList([...data, ...suffix]), block),
        throwsFormatException,
      );
    }
  });

  test('unbounded, incorrect and unknown frame sizes are rejected', () async {
    final data = (await ZstdBlocks.encode(Uint8List(block)))!;
    for (final descriptor in [0, 0x80, 0xe0, 0xa1, 0xa4]) {
      final malformed = Uint8List.fromList(data)..[4] = descriptor;
      await expectLater(
        ZstdBlocks.decode(malformed, block),
        throwsFormatException,
      );
    }
    await expectLater(
      ZstdBlocks.decode(data, block - 1),
      throwsFormatException,
    );
    await expectLater(
      ZstdBlocks.decode(data, block + 1),
      throwsFormatException,
    );
    await expectLater(
      ZstdBlocks.decode(data.sublist(0, 5), block),
      throwsFormatException,
    );
  });

  for (final defect in [
    'oversize',
    'truncated',
    'corrupt',
    'wrong file',
    'changed source',
  ]) {
    test('reject $defect before saving or acknowledging a block', () async {
      final original = Uint8List(block);
      final input = await file('second', original);
      final prior = await file('prior', [1, 2, 3]);
      await offer([prior]);
      await approve();
      await done();
      results.clear();
      await offer([input]);
      final hash = tx.files.single.hash;
      if (defect == 'changed source') {
        await input.writeAsBytes(original..[0] = 5);
      }
      change = (packet) {
        if (packet is String) {
          final msg = jsonDecode(packet) as Map;
          if (msg['op'] == 'zstd') {
            if (defect == 'oversize') msg['length'] = 0x7fffffffffffffff;
            if (defect == 'wrong file') msg['file'] = 'wrong';
            return jsonEncode(msg);
          }
        } else if (packet is Uint8List) {
          if (defect == 'truncated') {
            return packet.sublist(0, packet.length - 1);
          }
          if (defect == 'corrupt') {
            return Uint8List.fromList(packet)..[0] ^= 0xff;
          }
        }
        return packet;
      };
      await approve();
      await rx.closed.timeout(const Duration(seconds: 5));
      expect(failure, isNotNull);
      expect(results, isEmpty);
      expect(rx.hasReceived(hash), isFalse);
      expect(await saves.single.readAsBytes(), [1, 2, 3]);
      expect(
        await dest.list(recursive: true).where((entry) => entry is File).length,
        1,
      );
    });
  }

  for (final role in ['receiver', 'both']) {
    test(
      '$role cancels compressed data at exhausted credit and retries',
      () async {
        hold = true;
        final input = Uint8List(4 * block);
        final first = await file('old', [3, 4, 5]);
        final second = await file('new', input);
        await offer([first, second]);
        await approve();
        // The three bytes of the prior file leave room for just one block.
        await until(() => credits.isNotEmpty && saves.isNotEmpty);
        expect(packed(), 1);
        expect(tx.bytes, block + 3);
        expect(rx.bytes, block + 3);
        hold = false;
        credits.forEach(up.add);
        await Future.wait([
          rx.cancelTransfer(),
          if (role == 'both') tx.cancelTransfer(),
        ]);
        await until(() => results.length == 2);
        expect(results.every((v) => v == Outcome.cancelled), isTrue);
        expect(await saves.single.readAsBytes(), [3, 4, 5]);
        expect(
          await dest.list(recursive: true).where((e) => e is File).length,
          1,
        );
        results.clear();
        await offer([second]);
        expect(tx.bytes + rx.bytes, 0);
        await approve();
        await done();
        expect(await saves.last.readAsBytes(), orderedEquals(input));
      },
    );
  }

  test(
    'cancel while assembling a multi-frame block drops the unfinished bytes',
    () async {
      final bytes = Uint8List(block)..setAll(0, noise(80000));
      final input = await file('partial', bytes);
      final resume = Completer<void>();
      final reached = Completer<void>();
      addTearDown(() {
        if (!resume.isCompleted) resume.complete();
      });
      var count = 0;
      final backlog = <Object>[];
      change = (packet) {
        if (packet is Uint8List && ++count > 1) {
          if (!reached.isCompleted) reached.complete();
        }
        if (reached.isCompleted && !resume.isCompleted) {
          backlog.add(packet);
          return null;
        }
        return packet;
      };
      await offer([input]);
      await approve();
      await reached.future.timeout(const Duration(seconds: 3));
      expect(packed(), 1);
      expect(rx.bytes, 0);
      await rx.cancelTransfer();
      resume.complete();
      backlog.forEach(down.add);
      await until(() => results.length == 2);
      expect(results.every((v) => v == Outcome.cancelled), isTrue);
      expect(await dest.list().isEmpty, isTrue);
      results.clear();
      await offer([input]);
      await approve();
      await done();
      expect(await saves.single.readAsBytes(), orderedEquals(bytes));
    },
  );

  test(
    'incompressible source stays raw and checks its original digest',
    () async {
      final input = noise(block + 3456);
      await offer([await file('random.txt', input)]);
      await approve();
      await done();
      expect(packed(), 0);
      expect(frames().expand((v) => v), orderedEquals(input));
      expect(written, [0, block, input.length]);
      expect(await saves.single.readAsBytes(), orderedEquals(input));
    },
  );

  test(
    'raw frames return credit only after grouped writes across files',
    () async {
      hold = true;
      final raw = noise(3 * block + 37);
      await offer([
        await file('raw', raw),
        await file('tail', [7, 8]),
      ]);
      await approve();
      await until(() => credits.length >= 2);
      expect(packed(), 0);
      expect(frames().map((f) => f.length), everyElement(16384));
      expect(frames(), hasLength(32));
      expect(written, [0, block, 2 * block]);
      expect(credits.map((c) => jsonDecode(c as String)['bytes']), [
        block,
        2 * block,
      ]);
      hold = false;
      credits.forEach(up.add);
      await done();
      expect(written, [
        0,
        block,
        2 * block,
        3 * block,
        raw.length,
        raw.length + 2,
      ]);
      expect(await saves.first.readAsBytes(), orderedEquals(raw));
      expect(await saves.last.readAsBytes(), [7, 8]);
    },
  );

  test(
    'small prefix and mixed raw and packed blocks keep original byte credit',
    () async {
      final mixed = Uint8List(3 * block + 33)..setAll(0, noise(block));
      await offer([
        await file('prefix', [1, 2, 3]),
        await file('mixed', mixed),
      ]);
      await approve();
      await done();
      expect(packed(), greaterThanOrEqualTo(2));
      expect(written, [
        0,
        3,
        block + 3,
        2 * block + 3,
        3 * block + 3,
        mixed.length + 3,
      ]);
      expect(sent.last, mixed.length + 3);
      expect(await saves.first.readAsBytes(), [1, 2, 3]);
      expect(await saves.last.readAsBytes(), orderedEquals(mixed));
    },
  );

  test('cancel with a partial raw group and reuse the pair', () async {
    final reached = Completer<void>();
    final backlog = <Object>[];
    change = (packet) {
      if (packet is Uint8List && frames().length == 2) reached.complete();
      if (!reached.isCompleted) return packet;
      backlog.add(packet);
      return null;
    };
    await offer([await file('unfinished', noise(3 * block))]);
    await approve();
    await reached.future.timeout(const Duration(seconds: 3));
    await until(() => delivered == 16384);
    expect(rx.bytes, 0);
    await rx.cancelTransfer();
    change = null;
    backlog.forEach(down.add);
    await until(() => results.length == 2);
    expect(results, [Outcome.cancelled, Outcome.cancelled]);
    expect(written, [0]);
    expect(await dest.list().isEmpty, isTrue);
    results.clear();
    await offer([
      await file('new', [7, 8, 9]),
    ]);
    await approve();
    await done();
    expect(await saves.single.readAsBytes(), [7, 8, 9]);
    expect(await dest.list(recursive: true).where((e) => e is File).length, 1);
  });

  test(
    'short read after a nearly full file tail cannot stall write credit',
    () async {
      final prefix = noise(block - 1);
      final remainder = noise(3 * block + 13);
      await offer([
        await file('prefix', prefix),
        _ShortRead(await file('short-read', remainder)),
      ]);
      await approve();
      await done();
      expect(packed(), 0);
      expect(frames()[16].length, 8192);
      expect(acknowledged.first, prefix.length);
      expect(acknowledged, everyElement(isIn(written)));
      expect(written.last, prefix.length + remainder.length);
      expect(sent.last, written.last);
      expect(await saves.first.readAsBytes(), orderedEquals(prefix));
      expect(await saves.last.readAsBytes(), orderedEquals(remainder));
    },
  );

  test('peer without codec support receives raw bytes', () async {
    change = (message) {
      if (message is String) {
        final m = jsonDecode(message) as Map;
        if (m['op'] == 'offer') return jsonEncode(m..remove('zstd'));
      }
      return message;
    };
    final input = Uint8List(block * 2);
    await offer([await file('old', input)]);
    await approve();
    await done();
    expect(packed(), 0);
    expect(frames().expand((v) => v), orderedEquals(input));
  });

  test('raw data resumes at the right offset after an encoded block', () async {
    final input = Uint8List(3 * block + 91)
      ..setAll(0, noise(block))
      ..setAll(3 * block, noise(91));
    await offer([await file('alternating', input)]);
    await approve();
    await done();
    expect(packed(), 2);
    expect(frames().last.length, 91);
    expect(written.last, input.length);
    expect(await saves.single.readAsBytes(), orderedEquals(input));
  });
}

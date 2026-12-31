import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/transfer_model.dart';

Future<void> until(bool Function() check) async {
  final limit = DateTime.now().add(const Duration(seconds: 12));
  while (!check() && DateTime.now().isBefore(limit)) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(check(), isTrue);
}

void main() {
  late Directory root, dest;
  late File first, second;
  late LanSender host;
  late FileSession display, scanner;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('uft-session-');
    dest = await Directory(p.join(root.path, 'saved')).create();
    first = await File(p.join(root.path, 'one.txt')).writeAsString('First');
    second = await File(p.join(root.path, 'two.txt')).writeAsString('Second');
    final arrived = Completer<FileSession>();
    host = await LanSender.listen(
      addresses: () async => ['127.0.0.1'],
      onSession: arrived.complete,
    );
    scanner = await LanReceiver().pair(host.invite);
    display = await arrived.future.timeout(const Duration(seconds: 5));
  });
  tearDown(() async {
    await scanner.close();
    await host.cancel();
    await root.delete(recursive: true);
  });

  if (const bool.fromEnvironment('UFT_REAL_TIMEOUT')) {
    test('LAN heartbeat keeps the pair past a real approval timeout', () async {
      final displayed = Completer<Outcome>();
      final scanned = Completer<Outcome>();
      display.onResult = displayed.complete;
      scanner.onResult = scanned.complete;
      final elapsed = Stopwatch()..start();
      await scanner.offer([first]);
      await until(() => display.incoming);
      final results = await Future.wait([displayed.future, scanned.future])
          .timeout(const Duration(seconds: 75));
      expect(elapsed.elapsed, greaterThanOrEqualTo(const Duration(minutes: 1)));
      expect(results, [Outcome.expired, Outcome.expired]);
      expect(await dest.list().isEmpty, isTrue);
      display.onResult = null;
      scanner.onResult = null;
      await display.offer([second]);
      await until(() => scanner.incoming);
      await scanner.accept(dest, {scanner.files.single.id});
      await until(() => display.files.isEmpty && scanner.files.isEmpty);
      final saved = await dest
          .list(recursive: true)
          .where((f) => f is File)
          .single;
      expect(await (saved as File).readAsString(), 'Second');
    }, timeout: const Timeout(Duration(minutes: 2)));
  }

  test('a single QR supports sending either way, selection before bytes, decline and reuse', () async {
    expect(host.claimed, isTrue);
    await expectLater(
      LanReceiver().pair(host.invite),
      throwsA(isA<Rejected>()),
    );
    for (final (attempt, sender) in [scanner, display, scanner].indexed) {
      final receiver = identical(sender, scanner) ? display : scanner;
      final done = Completer<Outcome>();
      receiver.onResult = null;
      sender.onResult = done.complete;
      final count = await dest.list().length;
      await sender.offer([first, second]);
      await until(() => receiver.incoming);
      expect(receiver.files.map((o) => o.name), ['one.txt', 'two.txt']);
      expect(await dest.list().length, count);
      expect(sender.bytes, 0);
      await expectLater(receiver.accept(dest, {}), throwsA(isA<Rejected>()));
      await expectLater(
        receiver.accept(dest, {'unknown'}),
        throwsA(isA<Rejected>()),
      );
      if (attempt == 2) {
        await receiver.decline();
        expect(await done.future, Outcome.declined);
        expect(await dest.list().length, count);
        continue;
      }
      final saved = <File>[];
      receiver.onSaved = (_, file) => saved.add(file);
      await receiver.accept(dest, {receiver.files.last.id});
      expect(
        await done.future.timeout(const Duration(seconds: 5)),
        Outcome.completed,
      );
      await until(() => receiver.files.isEmpty);
      expect(await saved.single.readAsString(), 'Second');
      expect(saved.single.parent.path, dest.path);
      expect(await saved.single.parent.list().length, 1);
      expect(p.basename(saved.single.path), 'two.txt');
    }
  });
  for (final fromScanner in [true, false]) {
    final direction = fromScanner ? 'scanner sends' : 'display sends';
    test(
      '$direction groups raw HTTPS fragments and writes the exact tail',
      () async {
        const block = 256 * 1024;
        final random = Random(42);
        final bytes = Uint8List.fromList(
          List.generate(2 * block + 37, (_) => random.nextInt(256)),
        );
        final input = await File(p.join(root.path, 'noise'))
            .writeAsBytes(bytes);
        final sender = fromScanner ? scanner : display;
        final receiver = fromScanner ? display : scanner;
        final writes = <int>[];
        final saved = <File>[];
        final results = <Outcome>[];
        sender.onResult = receiver.onResult = results.add;
        receiver.onFileProgress = (_, n) => writes.add(n);
        receiver.onSaved = (_, file) => saved.add(file);
        await sender.offer([input]);
        await until(() => receiver.incoming);
        await receiver.accept(dest, {receiver.files.single.id});
        await until(() => results.length == 2);
        expect(results, [Outcome.completed, Outcome.completed]);
        expect(writes.take(4), [block, 2 * block, bytes.length]);
        expect(await saved.single.readAsBytes(), orderedEquals(bytes));
      },
    );
    test(
      '$direction a split file, whole files and empty files together',
      () async {
        final sender = fromScanner ? scanner : display;
        final receiver = fromScanner ? display : scanner;
        final bulk = File(p.join(root.path, 'large.bin'));
        final handle = await bulk.open(mode: FileMode.writeOnly);
        try {
          final block = Uint8List.fromList(
            List.generate(100000, (i) => i % 251),
          );
          for (var i = 0; i < 500; i++) {
            block[0] = i % 256;
            await handle.writeFrom(block);
          }
          await handle.writeFrom([41, 42]);
        } finally {
          await handle.close();
        }
        final empty = await File(p.join(root.path, 'empty.txt')).create();
        final complete = Completer<Outcome>();
        sender.onResult = complete.complete;
        final saved = <File>[];
        receiver.onSaved = (_, file) => saved.add(file);
        var progress = 0;
        final counts = <String, int>{};
        var verified = false;
        receiver.onFileProgress = (id, n) {
          final delta = n - (counts[id] ?? 0);
          expect(delta, inInclusiveRange(1, 256 * 1024));
          counts[id] = n;
        };
        receiver.report = (phase, n) {
          if (phase == Phase.transferring) {
            expect(n, greaterThanOrEqualTo(progress));
            progress = n;
          } else if (phase == Phase.verifying) {
            expect(progress, 50000013);
            expect(counts.values, unorderedEquals([50000002, 5, 6]));
            verified = true;
          }
        };
        await sender.offer([bulk, first, second, empty]);
        await until(() => receiver.incoming);
        expect(await dest.list().isEmpty, isTrue);
        await receiver.accept(dest, receiver.files.map((o) => o.id).toSet());
        expect(
          await complete.future.timeout(const Duration(seconds: 60)),
          Outcome.completed,
        );
        await until(() => receiver.files.isEmpty);
        expect(display.peakDownloads, 3);
        expect(progress, 50000013);
        expect(verified, isTrue);
        expect(saved, hasLength(4));
        final large = saved.firstWhere(
          (f) => p.basename(f.path) == 'large.bin',
        );
        expect(await large.length(), 50000002);
        expect(
          await sha256.bind(large.openRead()).first,
          await sha256.bind(bulk.openRead()).first,
        );
        expect(await large.openRead(50000000).expand((b) => b).toList(), [
          41,
          42,
        ]);
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );

    test(
      '$direction disconnect stops inflight bytes and cleans staging',
      () async {
        final sender = fromScanner ? scanner : display;
        final receiver = fromScanner ? display : scanner;
        final file = await File(p.join(root.path, 'cancel.bin'))
            .writeAsBytes(Uint8List(4000000));
        await sender.offer([file]);
        await until(() => receiver.incoming);
        var stopped = false;
        receiver.onFileProgress = (_, n) {
          if (n > 100000 && !stopped) {
            stopped = true;
            unawaited(receiver.close());
          }
        };
        await receiver.accept(dest, {receiver.files.single.id});
        await Future.wait([scanner.closed, display.closed])
            .timeout(const Duration(seconds: 15));
        expect(stopped, isTrue);
        expect(await dest.list().isEmpty, isTrue);
      },
    );
    test(
      '$direction scanner cancels three HTTPS requests and sends again',
      () async {
        final sender = fromScanner ? scanner : display;
        final receiver = fromScanner ? display : scanner;
        final file = await File(p.join(root.path, 'parallel.bin'))
            .writeAsBytes(Uint8List(2 * 1024 * 1024));
        final failures = <Object>[];
        final results = <Outcome>[];
        for (final peer in [display, scanner]) {
          peer.onDisconnect = failures.add;
          peer.onResult = results.add;
        }
        scanner.report = (phase, count) {
          if (phase == Phase.transferring &&
              count > 65536 &&
              !scanner.cancelling) {
            unawaited(scanner.cancelTransfer());
          }
        };
        await sender.offer([file, file, file]);
        await until(() => receiver.incoming);
        await receiver.accept(dest, receiver.files.map((f) => f.id).toSet());
        await until(() => failures.isNotEmpty || results.length == 2);
        expect(failures, isEmpty);
        expect(results, [Outcome.cancelled, Outcome.cancelled]);
        expect(scanner.peakDownloads, 3);
        expect(await dest.list().isEmpty, isTrue);
        scanner.report = null;
        await scanner.offer([first]);
        await until(() => display.incoming);
        expect(display.bytes, 0);
        await display.accept(dest, {display.files.single.id});
        await until(() => results.length == 4);
        expect(results.skip(2), [Outcome.completed, Outcome.completed]);
        expect(failures, isEmpty);
      },
    );
  }

  test('changed scanner source cannot produce a success receipt', () async {
    await scanner.offer([first]);
    await until(() => display.incoming);
    await first.writeAsString('Wrong');
    final offerHash = display.files.single.hash;
    Object? failure;
    display.onDisconnect = (e) => failure = e;
    await display.accept(dest, {display.files.single.id});
    await display.closed.timeout(const Duration(seconds: 10));
    expect(failure, isA<Damaged>());
    expect(display.hasReceived(offerHash), isFalse);
    expect(await dest.list().isEmpty, isTrue);
  });
  test(
    'crossed offers leave exactly one batch for explicit approval',
    () async {
      await Future.wait([
        scanner.offer([second]),
        display.offer([first]),
      ]);
      await until(() => scanner.incoming != display.incoming);
      final receiver = scanner.incoming ? scanner : display;
      expect(await dest.list().isEmpty, isTrue);
      await receiver.decline();
      await until(() => scanner.files.isEmpty && display.files.isEmpty);
      expect(await dest.list().isEmpty, isTrue);
    },
  );

  test(
    'mistaken endpoint cannot claim a session or receive the invitation',
    () async {
      final other = await LanSender.listen(
        addresses: () async => ['127.0.0.1'],
        onSession: (_) => fail('wrong peer paired'),
      );
      addTearDown(other.cancel);
      final wrong = LanReceiver(candidates: (_) => other.invite.endpoints);
      await expectLater(
        wrong.pair(host.invite),
        throwsA(isA<IdentityMismatch>()),
      );
      expect(other.claimed, isFalse);
    },
  );

  test(
    'a batch preserves both Unicode spellings and occupied suffixes',
    () async {
      const composed = 'caf\u00e9';
      const decomposed = 'cafe\u0301';
      final other = await root.createTemp('other-');
      final sources = [
        await first.copy(p.join(root.path, '$composed.txt')),
        await second.copy(p.join(other.path, '$decomposed.txt')),
        await File(p.join(root.path, '$composed (3).txt')).writeAsString('3'),
      ];
      final previous = await File(p.join(dest.path, '$composed.txt'))
          .writeAsString('previous');
      final sibling = await File(p.join(dest.path, '$composed (2).txt'))
          .writeAsString('unrelated');
      final saved = <String, File>{};
      scanner.onSaved = (id, file) => saved[id] = file;
      await display.offer(sources);
      await until(() => scanner.incoming);
      final offers = scanner.files;
      await scanner.accept(dest, {for (final offer in offers) offer.id});
      await until(() => scanner.files.isEmpty && display.files.isEmpty);

      expect(saved, hasLength(3));
      for (final offer in offers) {
        final bytes = await saved[offer.id]!.readAsBytes();
        expect(sha256.convert(bytes).toString(), offer.hash);
      }
      expect(await previous.readAsString(), 'First');
      expect(await sibling.readAsString(), 'unrelated');
      expect(await dest.list().length, 4);
    },
  );

  test(
    'SHA-256 identifies content while every copy needs its own approval',
    () async {
      final changed = await Directory(p.join(root.path, 'different')).create();
      final other = await File(p.join(changed.path, 'one.txt'))
          .writeAsString('Other');
      final renamed = await first.copy(p.join(root.path, 'alias.txt'));
      final saved = <String, File>{};
      scanner.onSaved = (id, file) => saved[id] = file;
      await display.offer([first, first, other, renamed]);
      await until(() => scanner.incoming);
      final offers = scanner.files;
      expect(offers.map((o) => o.id).toSet(), hasLength(4));
      expect(offers[0].hash == offers[1].hash, isTrue);
      expect(offers[0].hash == offers[3].hash, isTrue);
      expect(offers[0].hash == offers[2].hash, isFalse);
      expect(scanner.hasReceived(offers[0].hash), isFalse);
      await scanner.accept(dest, {offers[0].id, offers[1].id});
      await until(() => scanner.files.isEmpty && display.files.isEmpty);
      expect(saved.length, 2);
      expect(
        saved.containsKey(offers[0].id) && saved.containsKey(offers[1].id),
        isTrue,
      );
      expect(saved.values.map((file) => file.path).toSet(), hasLength(2));
      expect(scanner.hasReceived(offers[3].hash), isTrue);
      expect(scanner.hasReceived(offers[2].hash), isFalse);
      expect(display.hasReceived(offers[0].hash), isFalse);

      await display.offer([first, other]);
      await until(() => scanner.incoming);
      final repeat = scanner.files.first;
      final different = scanner.files.last;
      expect(repeat.hash == offers.first.hash, isTrue);
      expect(repeat.id == offers.first.id, isFalse);
      await expectLater(
        scanner.accept(dest, {offers.first.id}),
        throwsA(isA<Rejected>()),
      );
      expect(scanner.bytes, 0);
      await scanner.accept(dest, {for (final file in scanner.files) file.id});
      await until(() => scanner.files.isEmpty && display.files.isEmpty);
      expect(saved, hasLength(4));
      expect(saved[repeat.id]!.path, saved[offers.first.id]!.path);
      expect(saved.values.map((file) => file.path).toSet(), hasLength(3));
      expect(await dest.list().length, 3);
      for (final entry in saved.entries) {
        expect(
          await entry.value.readAsString(),
          entry.key == different.id ? 'Other' : 'First',
        );
      }
      await scanner.close();
      expect(scanner.hasReceived(repeat.hash), isFalse);
    },
  );

  test('many whole files share three requests in either direction', () async {
    final files = <File>[];
    for (var i = 0; i < 7; i++) {
      files.add(
        await File(p.join(root.path, 'piece-$i'))
            .writeAsBytes(Uint8List(262144)..[100] = i),
      );
    }
    for (final sender in [display, scanner]) {
      final receiver = sender == scanner ? display : scanner;
      final saved = <File>[];
      receiver.onSaved = (_, file) => saved.add(file);
      await sender.offer(files);
      await until(() => receiver.incoming);
      await receiver.accept(dest, receiver.files.map((o) => o.id).toSet());
      await until(() => sender.files.isEmpty && receiver.files.isEmpty);
      expect(display.peakDownloads, 3);
      expect(saved.length, files.length);
      for (final file in saved) {
        expect(
          (await file.readAsBytes())[100],
          int.parse(p.basename(file.path).split('-').last),
        );
      }
    }
  });
  test('the model rejects file selection before pairing', () async {
    final model = TransferModel();
    addTearDown(model.dispose);
    await model.selectFiles([first]);
    expect(model.stage, Stage.home);
    expect(model.sources, isEmpty);
  });
}

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/qr_image.dart';
import 'package:universal_file_transfer/transfer_model.dart';

Future<void> until(bool Function() ready) async {
  final limit = DateTime.now().add(const Duration(seconds: 12));
  while (!ready() && DateTime.now().isBefore(limit)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ready(), isTrue);
}

// Model notifications are throttled. Observe the byte counter on the first
// completed disk write so even a fast loopback transfer can be interrupted.
class _Display extends TransferModel {
  _Display() : super(addresses: () async => ['127.0.0.1']);
  void Function(int)? onWrite;
  @override
  set bytes(int value) {
    super.bytes = value;
    if (value > 0 && !sending && stage == Stage.transferring) {
      onWrite?.call(value);
    }
  }
}

void main() {
  late Directory root, dest;
  late File small, large;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('uft-cancel-');
    dest = await Directory(p.join(root.path, 'saved')).create();
    small = await File(p.join(root.path, 'one.txt')).writeAsString('first');
    // Exercise cancellation with a full window of raw network frames.
    final random = Random(5);
    final data = Uint8List(2 * 1024 * 1024);
    for (var i = 0; i < data.length; i++) {
      data[i] = random.nextInt(256);
    }
    large = await File(p.join(root.path, 'two.bin')).writeAsBytes(data);
  });
  tearDown(() => root.delete(recursive: true));
  Future<List<File>> files() =>
      dest.list(recursive: true).where((f) => f is File).cast<File>().toList();

  for (final role in [
    'sender',
    'receiver',
    'both',
    'verifying',
    'slow verification',
  ]) {
    test('RTC $role cancels an active batch then reuses the pair', () async {
      final sender = TransferModel(addresses: () async => []);
      final receiver = TransferModel(addresses: () async => []);
      final up = StreamController<Object>(), down = StreamController<Object>();
      final queue = <Object>[];
      var hold = false, queuedBytes = 0, disconnects = 0;
      final a = FileSession.dataChannel(
        initiator: true,
        messages: up.stream,
        send: (frame) async {
          if (hold) {
            queue.add(frame);
            if (frame is Uint8List) queuedBytes += frame.length;
          } else {
            down.add(frame);
          }
        },
        disconnect: () async {
          disconnects++;
        },
      );
      final blocked = Completer<void>();
      final resume = Completer<void>();
      var delivered = 0;
      final parent = Zone.current;
      final b = IOOverrides.runZoned(
        () => FileSession.dataChannel(
          initiator: false,
          messages: down.stream.map((packet) {
            if (packet is Uint8List) delivered += packet.length;
            return packet;
          }),
          send: (frame) async => up.add(frame),
          disconnect: () async {
            disconnects++;
          },
        ),
        fseGetType: (path, follow) async {
          // Hold the real verification immediately before the first rename.
          if (role == 'slow verification' &&
              p.isWithin(dest.path, path) &&
              p.basename(path) == 'one.txt' &&
              !blocked.isCompleted) {
            blocked.complete();
            await resume.future;
          }
          return parent.run(
            () => FileSystemEntity.type(path, followLinks: follow),
          );
        },
      );
      addTearDown(() async {
        if (!resume.isCompleted) resume.complete();
        sender.dispose();
        receiver.dispose();
        await Future.wait([a.close(), b.close()]);
        await Future.wait([up.close(), down.close()]);
      });
      await sender.attachChannel(a, 'pair');
      await receiver.attachChannel(b, 'pair');
      final receiveReport = b.report!;
      final sendReport = a.report!;
      var triggered = false;
      final stops = <Future<void>>[];
      a.report = (phase, bytes) {
        sendReport(phase, bytes);
        if (triggered || phase != Phase.transferring || bytes <= 5) return;
        if (role == 'sender') {
          triggered = true;
          stops.add(sender.stop());
        } else if (role == 'receiver' || role == 'both') {
          // Deliver one frame of file two, then hold subsequent frames on
          // the wire until the sender has exhausted its write credit.
          if (bytes > 5 + 16384) hold = true;
        }
      };
      b.report = (phase, bytes) {
        receiveReport(phase, bytes);
        if (!triggered && role == 'verifying' && phase == Phase.verifying) {
          triggered = true;
          stops.add(receiver.stop());
        }
      };
      await sender.selectFiles([small, large]);
      await sender.send();
      await until(() => receiver.stage == Stage.review);
      await receiver.accept(dest);
      if (role == 'slow verification') {
        await blocked.future.timeout(const Duration(seconds: 3));
        await until(() => sender.bytes > 5 && sender.bytes < sender.size);
        triggered = true;
        final noticed = Completer<void>();
        receiver.addListener(() {
          if (receiver.cancelling && !noticed.isCompleted) noticed.complete();
        });
        await sender.stop();
        await noticed.future.timeout(const Duration(seconds: 2));
        expect(receiver.savedFiles, isEmpty);
        resume.complete();
      }
      if (role == 'receiver' || role == 'both') {
        await until(
          () =>
              receiver.savedFiles.isNotEmpty &&
              delivered == 5 + 16384 &&
              queuedBytes >= 480 * 1024,
        );
        // The first raw frame of file two is buffered but has no write credit.
        expect(receiver.bytes, 5);
        expect(receiver.bytes, lessThan(receiver.size));
        expect(receiver.savedFiles, hasLength(1));
        triggered = true;
        stops.add(receiver.stop());
        stops.add(receiver.stop());
        if (role == 'both') stops.add(sender.stop());
        hold = false;
        queue.forEach(down.add);
      }
      await until(() => triggered);
      await Future.wait(stops).timeout(const Duration(seconds: 14));
      await until(
        () =>
            !sender.paired ||
            !receiver.paired ||
            (sender.stage == Stage.stopped && receiver.stage == Stage.stopped),
      );
      expect(sender.paired && receiver.paired, isTrue);
      expect(disconnects, 0);
      expect(sender.canRetry, isTrue);
      expect(receiver.canRetry, isFalse);
      expect(receiver.note, contains('cancelled'));
      expect(sender.pair, 'pair');
      expect(receiver.pair, 'pair');
      final saved = await files();
      if (role == 'slow verification') {
        expect(saved, isEmpty);
      } else if (role != 'sender') {
        expect(saved.single.path, receiver.savedFiles.single.path);
        expect(await saved.single.readAsString(), 'first');
        expect(b.hasReceived(receiver.items.first.contentHash!), isTrue);
      } else {
        expect(saved.where((f) => p.basename(f.path) != 'one.txt'), isEmpty);
      }
      if (role == 'sender') {
        await sender.send();
      } else {
        sender.reset();
        receiver.reset();
        await large.writeAsString('fresh contents');
        await sender.selectFiles([large]);
        await sender.send();
      }
      await until(() => receiver.stage == Stage.review);
      expect(receiver.bytes, 0);
      expect(sender.bytes, 0);
      expect(await files(), hasLength(saved.length));
      var senderConfirming = false, receiverConfirming = false;
      sender.addListener(() => senderConfirming |= sender.confirming);
      receiver.addListener(() => receiverConfirming |= receiver.confirming);
      await receiver.accept(dest);
      await until(
        () =>
            sender.stage == Stage.complete && receiver.stage == Stage.complete,
      );
      expect(
        await receiver.savedFiles.last.readAsBytes(),
        orderedEquals(await large.readAsBytes()),
      );
      expect(senderConfirming && receiverConfirming, isTrue);
      expect(disconnects, 0);
    });
  }

  for (final upload in [true, false]) {
    test(
      'LAN cancels an active ${upload ? 'upload' : 'download'} and reuses HTTPS',
      () async {
        // Keep invitation validation intact and dial only the loopback listener.
        final display = _Display();
        addTearDown(display.dispose);
        unawaited(display.refresh());
        await until(() => display.qr != null);
        final invite = Invitation.parse(
          readCode(display.qr!).replaceAll('127.0.0.1', '192.168.1.33'),
          DateTime.now(),
        );
        final scanner = await LanReceiver(
          candidates: (hosts) => [('127.0.0.1', hosts.single.$2)],
        ).pair(invite);
        addTearDown(scanner.close);
        await until(() => display.paired);
        final results = <Outcome>[];
        final disconnects = <Object>[];
        scanner.onResult = results.add;
        scanner.onDisconnect = disconnects.add;
        Future<void>? stop;
        var written = 0;
        void cancel(int count) {
          if (stop != null || count == 0) return;
          written = count;
          stop = display.stop();
        }

        if (upload) {
          display.onWrite = cancel;
          await scanner.offer([large]);
          await until(() => display.stage == Stage.review);
          await display.accept(dest);
        } else {
          scanner.onFileProgress = (_, bytes) => cancel(bytes);
          await display.selectFiles([large]);
          await display.send();
          await until(() => scanner.incoming);
          await scanner.accept(dest, {scanner.files.single.id});
        }
        await until(() => stop != null);
        expect(written, inExclusiveRange(0, 2 * 1024 * 1024));
        await stop!.timeout(const Duration(seconds: 14));
        await until(
          () =>
              !display.paired ||
              disconnects.isNotEmpty ||
              (display.stage == Stage.stopped && results.isNotEmpty),
        );
        expect(display.paired, isTrue);
        expect(results, [Outcome.cancelled]);
        expect(disconnects, isEmpty);
        expect(await files(), isEmpty);
        display.onWrite = null;
        scanner.onFileProgress = null;
        await scanner.offer([small]);
        await until(() => display.stage == Stage.review);
        expect(display.bytes, 0);
        expect(scanner.bytes, 0);
        await display.accept(dest);
        await until(
          () => display.stage == Stage.complete && results.length == 2,
        );
        expect(results.last, Outcome.completed);
        expect(await (await files()).single.readAsString(), 'first');
        expect(disconnects, isEmpty);
      },
    );
  }
}

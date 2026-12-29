import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/file_selection.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/transfer_model.dart';

Future<void> until(bool Function() ready) async {
  for (var i = 0; i < 500 && !ready(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(ready(), isTrue);
}

class _ReadCounter implements File {
  _ReadCounter(this.file);
  final File file;
  int reads = 0;
  final prepared = Completer<void>();
  @override
  String get path => file.path;
  @override
  Future<int> length() => file.length();
  @override
  Future<FileStat> stat() async {
    final value = await file.stat();
    if (reads > 0 && !prepared.isCompleted) prepared.complete();
    return value;
  }

  @override
  Future<DateTime> lastModified() => file.lastModified();
  @override
  Stream<List<int>> openRead([int? start, int? end]) {
    reads++;
    return file.openRead(start, end);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

// A receiver may create private staging here, but must never enumerate the
// destination, even if a matching file or an unreadable subtree is present.
class _NoListing implements Directory {
  _NoListing(this.folder);
  final Directory folder;
  int listings = 0;
  @override
  String get path => folder.path;
  @override
  Future<Directory> createTemp([String? prefix]) => folder.createTemp(prefix);
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) {
    listings++;
    return const Stream.empty();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PendingStatFile extends _ReadCounter {
  _PendingStatFile(super.file);
  final requested = Completer<void>();
  final resume = Completer<void>();

  @override
  Future<FileStat> stat() async {
    if (!requested.isCompleted) {
      requested.complete();
      await resume.future;
    }
    return super.stat();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root, dest;
  late File a, b;
  late TransferModel sender, receiver;
  late FileSession outgoing, incoming;
  Future<void> pair() async {
    final up = StreamController<Object>(), down = StreamController<Object>();
    final first = sender = TransferModel(addresses: () async => []);
    final second = receiver = TransferModel(addresses: () async => []);
    final tx = outgoing = FileSession.dataChannel(
      initiator: true,
      messages: up.stream,
      send: (packet) async => down.add(packet),
      disconnect: () async {},
    );
    final rx = incoming = FileSession.dataChannel(
      initiator: false,
      messages: down.stream,
      send: (packet) async => up.add(packet),
      disconnect: () async {},
    );
    addTearDown(() async {
      first.dispose();
      second.dispose();
      await Future.wait([tx.close(), rx.close()]);
      await Future.wait([up.close(), down.close()]);
    });
    await first.attachChannel(tx, 'pair');
    await second.attachChannel(rx, 'pair');
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('uft-matching-');
    addTearDown(() => root.delete(recursive: true));
    dest = await Directory(p.join(root.path, 'dest')).create();
    a = await File(p.join(root.path, 'a.bin')).writeAsString('AAAA');
    b = await File(p.join(root.path, 'b.bin')).writeAsString('BBBB');
    await pair();
  });
  Future<void> offer(List<File> files) async {
    await sender.selectFiles(files);
    await sender.send();
    await until(() => receiver.stage == Stage.review);
  }

  Future<void> done() => until(
    () => sender.stage == Stage.complete && receiver.stage == Stage.complete,
  );
  test(
    'approval does not enumerate a destination with thousands of files',
    () async {
      // Equal size and content would have triggered the old scan.
      final watched = _NoListing(dest);
      final prior = await a.copy(p.join(dest.path, 'renamed.bin'));
      for (var i = 0; i < 2000; i++) {
        File(p.join(dest.path, 'existing-$i')).createSync();
      }
      await offer([a, b]);
      expect(receiver.selected, hasLength(2));
      expect(sender.bytes, 0);
      await receiver.accept(watched);
      await done();
      expect(watched.listings, 0);
      expect(receiver.savedFiles.map((f) => f.path), [
        p.join(dest.path, 'a.bin'),
        p.join(dest.path, 'b.bin'),
      ]);
      expect(sender.bytes, 8);
      expect(await prior.readAsString(), 'AAAA');
      expect(await dest.list().length, 2003);
    },
  );

  test('only the checked names can be replaced after approval', () async {
    final old = await File(p.join(dest.path, 'a.bin')).writeAsString('old');
    final untouched = await File(p.join(dest.path, 'b.bin'))
        .writeAsString('keep');
    await offer([a, b]);
    final second = receiver.items.last;
    receiver.choose(second, false);
    final accepting = receiver.accept(dest);
    receiver.choose(second, true);
    await receiver.accept(dest);
    await accepting;
    await done();
    expect(sender.selected.single.name, 'a.bin');
    expect(receiver.savedFiles.single.path, old.path);
    expect(await old.readAsString(), 'AAAA');
    expect(await untouched.readAsString(), 'keep');
    expect(second.selected, isFalse);
    expect(await dest.list().length, 2);
  });

  test(
    'a normal file with a staging-shaped name keeps its exact name',
    () async {
      final input = await a.copy(p.join(root.path, '.abcdefghijklmnop.part'));
      await offer([input]);
      await receiver.accept(dest);
      await done();
      expect(
        receiver.savedFiles.single.path,
        p.join(dest.path, p.basename(input.path)),
      );
      expect(await receiver.savedFiles.single.readAsString(), 'AAAA');
    },
  );

  test(
    'cancel while checking a staged source cannot restore preparing',
    () async {
      final file = _PendingStatFile(a);
      final hash = sha256.convert(await a.readAsBytes()).toString();
      final stamp = (await a.lastModified()).millisecondsSinceEpoch;
      await sender.chooseFiles(
        ({progress}) async => FileSelection(
          [file],
          null,
          {file: (hash: hash, size: 4, modified: stamp, changed: null)},
        ),
      );
      final first = sender.send();
      await file.requested.future.timeout(const Duration(seconds: 3));
      expect(sender.stage, isNot(Stage.preparing));
      await sender.send();
      expect(receiver.stage, Stage.paired);
      await sender.stop();
      file.resume.complete();
      await first;
      expect(sender.stage, Stage.stopped);
      expect(sender.canRetry, isTrue);
      expect(receiver.stage, Stage.paired);
      expect(outgoing.files, isEmpty);
      await sender.send();
      await until(() => receiver.stage == Stage.review);
      expect(receiver.bytes + sender.bytes, 0);
      await receiver.accept(dest);
      await done();
      expect(await receiver.savedFiles.single.readAsString(), 'AAAA');
    },
  );

  test('identical downloads need fresh consent and replace the same path after re-pairing', () async {
    final target = File(p.join(dest.path, 'a.bin'));
    await offer([a]);
    await receiver.accept(dest);
    await done();
    expect(receiver.savedFiles.single.path, target.path);
    await Future.wait([outgoing.close(), incoming.close()]);
    await pair();
    await offer([a]);
    expect(receiver.selected.single.name, 'a.bin');
    expect(sender.bytes, 0);
    expect(receiver.savedFiles, isEmpty);
    await receiver.accept(dest);
    await done();
    expect(sender.bytes, 4);
    expect(receiver.bytes, 4);
    expect(receiver.savedFiles.single.path, target.path);
    expect(await target.readAsString(), 'AAAA');
    expect(await dest.list().length, 1);
  });

  test('no history lookup, append or rewrite when previous folders contain the same bytes', () async {
    final prior = await dest.createTemp('Transfer-');
    final copy = await a.copy(p.join(prior.path, 'another.bin'));
    final index = await File(p.join(root.path, 'received-folders.jsonl'))
        .writeAsString('${jsonEncode(prior.path)}\n');
    final history = await index.readAsString();
    await Future.wait([outgoing.close(), incoming.close()]);
    await pair();
    await offer([a]);
    expect(receiver.selected, hasLength(1));
    await receiver.accept(dest);
    await done();
    expect(await index.readAsString(), history);
    expect(await copy.readAsString(), 'AAAA');
    expect(await File(p.join(dest.path, 'a.bin')).readAsString(), 'AAAA');
  });

  test(
    'generated names protect unrelated files and reserve literal batch names',
    () async {
      final other = await root.createTemp('other-');
      final next = await b.copy(p.join(other.path, 'a.bin'));
      final named = await File(p.join(other.path, 'a (3).bin'))
          .writeAsString('literal');
      final keep = await File(p.join(dest.path, 'a (2).bin'))
          .writeAsString('do not replace');
      await offer([a, next, named]);
      await receiver.accept(dest);
      await done();
      final files = receiver.savedFiles;
      expect(files.map((f) => f.path).toSet(), hasLength(3));
      expect(files.every((f) => f.parent.path == dest.path), isTrue);
      expect(p.basename(files.first.path), 'a.bin');
      expect(p.basename(files.last.path), 'a (3).bin');
      expect(await Future.wait(files.map((f) => f.readAsString())), [
        'AAAA',
        'BBBB',
        'literal',
      ]);
      expect(await keep.readAsString(), 'do not replace');
      expect(await dest.list().length, 4);
    },
  );

  test('decline and withdrawal keep the existing file untouched and allow a later replacement', () async {
    final old = await File(p.join(dest.path, 'a.bin')).writeAsString('orig');
    await offer([a]);
    await sender.stop();
    await until(() => receiver.stage == Stage.stopped);
    expect(await old.readAsString(), 'orig');
    sender.reset();
    receiver.reset();
    await offer([a]);
    await receiver.stop(decline: true);
    await until(() => sender.stage == Stage.stopped);
    expect(await old.readAsString(), 'orig');
    sender.reset();
    receiver.reset();
    await offer([a]);
    await receiver.accept(dest);
    await done();
    expect(await old.readAsString(), 'AAAA');
  });

  test(
    'deleted and changed copies are saved to their original names on retry',
    () async {
      await offer([a, b]);
      await receiver.accept(dest);
      await done();
      final paths = receiver.savedFiles;
      await paths.first.delete();
      await paths.last.writeAsString('CCCC');
      sender.reset();
      receiver.reset();
      await offer([a, b]);
      expect(receiver.selected, hasLength(2));
      await receiver.accept(dest);
      await done();
      expect(await paths.first.readAsString(), 'AAAA');
      expect(await paths.last.readAsString(), 'BBBB');
      expect(await dest.list().length, 2);
    },
  );

  test('ordinary picker starts hashing during local review without an offer or a second pass', () async {
    final counted = _ReadCounter(a);
    await sender.chooseFiles(({progress}) async => FileSelection([counted]));
    await until(() => counted.reads == 1);
    expect(sender.stage, Stage.ready);
    expect(receiver.stage, Stage.paired);
    expect(outgoing.files, isEmpty);
    await sender.send();
    await until(() => receiver.stage == Stage.review);
    expect(counted.reads, 1);
    expect(
      receiver.items.single.contentHash,
      sha256.convert(await a.readAsBytes()).toString(),
    );
    expect(sender.bytes, 0);
  });

  test(
    'same-length edit with restored timestamp invalidates a prepared hash',
    () async {
      final original = DateTime.utc(2024, 4, 1);
      await a.setLastModified(original);
      await a.copy(p.join(dest.path, 'old.bin'));
      final source = _ReadCounter(a);
      await sender.chooseFiles(({progress}) async => FileSelection([source]));
      await source.prepared.future.timeout(const Duration(seconds: 3));
      await a.writeAsString('CCCC');
      await a.setLastModified(original);
      await sender.send();
      await until(() => receiver.stage == Stage.review);
      expect(
        receiver.items.single.contentHash,
        sha256.convert(await a.readAsBytes()).toString(),
      );
      await receiver.accept(dest);
      await done();
      expect(await receiver.savedFiles.single.readAsString(), 'CCCC');
    },
  );

  test('modified private copy falls back to the current bytes', () async {
    final dir = await root.createTemp('uft-pick-');
    final staged = await a.copy(p.join(dir.path, 'item'));
    final oldTime = await staged.lastModified();
    final prepared = (
      hash: sha256.convert(await staged.readAsBytes()).toString(),
      size: 4,
      modified: oldTime.millisecondsSinceEpoch,
      changed: null,
    );
    await sender.chooseFiles(
      ({progress}) async => FileSelection([staged], dir, {staged: prepared}),
    );
    await staged.writeAsString('CCCC');
    await staged.setLastModified(oldTime.subtract(const Duration(seconds: 3)));
    await sender.send();
    await until(() => receiver.stage == Stage.review);
    expect(
      receiver.items.single.contentHash,
      sha256.convert(await staged.readAsBytes()).toString(),
    );
    expect(receiver.bytes, 0);
    await receiver.accept(dest);
    await done();
    expect(await receiver.savedFiles.single.readAsString(), 'CCCC');
  });

  test(
    'Android prepared copies avoid a second hash pass before consent',
    () async {
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      const picker = MethodChannel('com.jeerovan.uft/files');
      messenger.setMockMethodCallHandler(paths, (call) async => root.path);
      final digests = <String>[];
      messenger.setMockMethodCallHandler(picker, (call) async {
        final args = call.arguments as Map;
        final results = <Object>[];
        for (final (i, source) in [a, b].indexed) {
          final folder = await Directory(
            p.join(root.path, args['folder'] as String, '$i'),
          ).create();
          final file = await source.copy(p.join(folder.path, 'same.bin'));
          final hash = sha256.convert(await source.readAsBytes()).toString();
          digests.add(hash);
          results.add(
            args['hash'] == true
                ? {
                    'path': file.path,
                    'size': 4,
                    'sha256': hash,
                    'modified':
                        (await file.lastModified()).millisecondsSinceEpoch,
                  }
                : file.path,
          );
        }
        return results;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(paths, null);
        messenger.setMockMethodCallHandler(picker, null);
      });
      final parent = Zone.current;
      await IOOverrides.runZoned(
        () => sender.chooseFiles(pickAndroidFiles),
        createFile: (path) => _ReadCounter(parent.run(() => File(path))),
      );
      final stages = <Stage>[];
      sender.addListener(() => stages.add(sender.stage));
      await sender.send();
      await until(() => receiver.stage == Stage.review);
      expect(stages, isNot(contains(Stage.preparing)));
      expect(sender.stage, Stage.review);
      expect(receiver.items.map((i) => i.contentHash), digests);
      expect(receiver.items.map((i) => i.size), [4, 4]);
      expect(receiver.bytes, 0);
      expect(sender.sources.cast<_ReadCounter>().map((f) => f.reads), [0, 0]);
      await receiver.accept(dest);
      await done();
      expect(sender.sources.cast<_ReadCounter>().map((f) => f.reads), [1, 1]);
      expect(
        await Future.wait(receiver.savedFiles.map((f) => f.readAsString())),
        ['AAAA', 'BBBB'],
      );
    },
  );
}

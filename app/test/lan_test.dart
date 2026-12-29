import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/invitation.dart';

Future<List<String>> loopback() async => ['127.0.0.1'];

void main() {
  late Directory root;
  late File source;
  late LanSender host;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('uft_test');
    source = await File(p.join(root.path, 'notes.txt')).writeAsString('abc');
    host = await LanSender.start(source, addresses: loopback);
  });
  tearDown(() async {
    await host.cancel();
    await root.delete(recursive: true);
  });
  test('real TLS reveals the offer to one peer, decline saves nothing and closes the port', () async {
    final peer = LanReceiver();
    final file = await peer.connect(host.invite);
    expect(file.name, 'notes.txt');
    expect(file.size, 3);
    expect(
      file.hash,
      'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
    );
    await expectLater(
      LanReceiver().connect(host.invite),
      throwsA(isA<Rejected>()),
    );
    await peer.decline();
    expect(await host.done, Outcome.declined);
    expect(await root.list().length, 1);
    await expectLater(
      Socket.connect('127.0.0.1', host.invite.endpoints.single.$2),
      throwsA(isA<SocketException>()),
    );
  });
  test(
    'only an accepted, saved, digest-verified file produces a success receipt',
    () async {
      final peer = LanReceiver();
      await peer.connect(host.invite);
      final progress = <int>[];
      final folder = await root.createTemp('downloads-');
      final previous = await File(p.join(folder.path, 'notes.txt'))
          .writeAsString('prior');
      final saved = await peer.accept(
        folder,
        onProgress: (bytes) => progress.add(bytes),
      );
      expect(await host.done, Outcome.completed);
      expect(progress.last, 3);
      expect(await saved.readAsBytes(), [97, 98, 99]);
      expect(saved.path, isNot(source.path));
      expect(saved.path, previous.path);
      expect(await previous.readAsString(), 'abc');
      expect(await folder.list().length, 1);
      expect(p.basename(saved.path), 'notes.txt');
      expect(await source.readAsString(), 'abc');
    },
  );
  test('a protected download keeps its bytes and the verified copy gets a free number', () async {
    final folder = await root.createTemp('protected-');
    final previous = await File(p.join(folder.path, 'notes.txt'))
        .writeAsString('keep');
    final suffix = await File(p.join(folder.path, 'notes (2).txt'))
        .writeAsString('other');
    final peer = LanReceiver();
    await peer.connect(host.invite);
    final saved = await peer.acceptFiles(
      folder,
      publish: (part, dest, replace, stopped) {
        if (dest.path == previous.path) {
          throw PathAccessException(
            dest.path,
            const OSError('Access denied', 13),
          );
        }
        return commitFile(part, dest, replace, stopped);
      },
    );
    expect(saved.single.path, p.join(folder.path, 'notes (3).txt'));
    expect(await saved.single.readAsString(), 'abc');
    expect(await previous.readAsString(), 'keep');
    expect(await suffix.readAsString(), 'other');
    expect(await host.done, Outcome.completed);
  });
  test(
    'a directory target survives a refused overwrite without a success receipt',
    () async {
      final folder = await root.createTemp('downloads-');
      final existing = await Directory(p.join(folder.path, 'notes.txt'))
          .create();
      final child = await File(p.join(existing.path, 'keep'))
          .writeAsString('old');
      final peer = LanReceiver();
      await peer.connect(host.invite);
      await expectLater(
        peer.accept(folder),
        throwsA(isA<FileSystemException>()),
      );
      expect(await host.done, Outcome.failed);
      expect(await child.readAsString(), 'old');
      expect(await folder.list().length, 1);
    },
  );

  test(
    'receiver cancellation after first bytes cleans up and stops the sender',
    () async {
      await host.cancel();
      await source.writeAsBytes(List.filled(2 * 1024 * 1024, 73));
      host = await LanSender.start(source, addresses: loopback);
      final peer = LanReceiver();
      await peer.connect(host.invite);
      final downloads = await root.createTemp('downloads-');
      final old = await File(p.join(downloads.path, 'notes.txt'))
          .writeAsString('keep');
      Future<void>? request;
      await expectLater(
        peer.accept(
          downloads,
          onProgress: (_) {
            request ??= peer.cancel();
          },
        ),
        throwsA(isA<Cancelled>()),
      );
      await request;
      expect(await host.done, Outcome.cancelled);
      expect(await old.readAsString(), 'keep');
      expect(await downloads.list().length, 1);
    },
  );
  test('overlapping LAN: wrong TLS peer learns no capability, reachable peer pairs', () async {
    final other = await LanSender.start(source, addresses: loopback);
    addTearDown(other.cancel);
    final bad = LanReceiver(candidates: (_) => other.invite.endpoints);
    await expectLater(
      bad.connect(host.invite),
      throwsA(isA<IdentityMismatch>()),
    );
    final peer = LanReceiver(
      candidates: (hosts) => [...other.invite.endpoints, ...hosts],
    );
    expect((await peer.connect(host.invite)).name, 'notes.txt');
    await peer.decline();
    final second = LanReceiver();
    await second.connect(other.invite);
    await second.decline();
  });
  test(
    'changed bytes with the original length fail SHA-256 and remove staging',
    () async {
      final peer = LanReceiver();
      await peer.connect(host.invite);
      final downloads = await root.createTemp('downloads-');
      final old = await File(p.join(downloads.path, 'notes.txt'))
          .writeAsString('keep');
      await source.writeAsString('abd');
      await expectLater(peer.accept(downloads), throwsA(isA<Damaged>()));
      expect(await host.done, Outcome.failed);
      expect(await old.readAsString(), 'keep');
      expect(await downloads.list().length, 1);
    },
  );
  test('sender cancellation during streaming never confirms success', () async {
    await host.cancel();
    await source.writeAsBytes(List.filled(4 * 1024 * 1024, 77));
    host = await LanSender.start(source, addresses: loopback);
    final peer = LanReceiver();
    await peer.connect(host.invite);
    await expectLater(
      peer.accept(
        root,
        onProgress: (_) {
          host.cancel();
        },
      ),
      throwsA(isA<Exception>()),
    );
    expect(await host.done, Outcome.cancelled);
    expect(await root.list().length, 1);
  });
  test(
    'reject changed or expired invitations even before the periodic check',
    () async {
      for (final change in [true, false]) {
        await host.cancel();
        var now = DateTime.utc(2026);
        var hosts = ['127.0.0.1'];
        host = await LanSender.start(
          source,
          addresses: () async => hosts,
          clock: () => now,
        );
        if (change) {
          hosts = [];
        } else {
          now = now.add(const Duration(minutes: 5));
        }
        await expectLater(
          LanReceiver().connect(host.invite),
          throwsA(isA<Exception>()),
        );
        expect(
          await host.done,
          change ? Outcome.networkChanged : Outcome.expired,
        );
      }
    },
  );
  test(
    'zero-byte Unicode file completes after invite lifetime once claimed',
    () async {
      await host.cancel();
      var now = DateTime.utc(2026);
      final empty = await File(p.join(root.path, 'नमस्ते.txt')).create();
      host = await LanSender.start(
        empty,
        addresses: loopback,
        clock: () => now,
      );
      final peer = LanReceiver();
      await peer.connect(host.invite);
      now = now.add(const Duration(hours: 1));
      final saved = await peer.accept(root);
      expect(await saved.length(), 0);
      expect(p.basename(saved.path), 'नमस्ते.txt');
      expect(await host.done, Outcome.completed);
    },
  );
  test('unsafe file names cannot cross the destination boundary', () {
    for (final name in [
      '..',
      '../../x',
      'C:evil',
      r'..\file',
      'NUL.txt',
      'file.',
      '\x00',
      'a/b',
      'a\u202Etxt',
    ]) {
      expect(validName(name), isFalse);
    }
  });
  test(
    'a wrong capability cannot read metadata or consume the invitation',
    () async {
      final payload = jsonDecode(host.invite.encode()) as Map<String, dynamic>;
      payload['token'] = token(32);
      payload['hosts'] = [
        ['192.168.1.10', 50123],
      ];
      final wrong = Invitation.parse(jsonEncode(payload), DateTime.now());
      final outsider = LanReceiver(candidates: (_) => host.invite.endpoints);
      await expectLater(outsider.connect(wrong), throwsA(isA<Rejected>()));
      final peer = LanReceiver();
      await peer.connect(host.invite);
      await peer.decline();
      expect(await host.done, Outcome.declined);
    },
  );
  test('concurrent scanners cannot both claim a session', () async {
    Future<LanReceiver?> claim() async {
      final client = LanReceiver();
      try {
        await client.connect(host.invite);
        return client;
      } on Rejected {
        return null;
      }
    }

    final results = await Future.wait([claim(), claim()]);
    final winner = results.nonNulls.single;
    await winner.cancel();
    expect(await host.done, Outcome.cancelled);
  });
  test(
    'destination unavailable leaves the original intact and no receipt',
    () async {
      final peer = LanReceiver();
      await peer.connect(host.invite);
      await expectLater(
        peer.accept(Directory(source.path)),
        throwsA(isA<FileSystemException>()),
      );
      expect(await host.done, Outcome.failed);
      expect(await source.readAsString(), 'abc');
      expect(await root.list().length, 1);
    },
  );
  test(
    'a fresh invitation closes the cancelled listener and uses new secrets',
    () async {
      final old = host.invite;
      await host.cancel();
      host = await LanSender.start(source, addresses: loopback);
      expect(host.invite.secret == old.secret, isFalse);
      expect(host.invite.pin == old.pin, isFalse);
      await expectLater(
        LanReceiver().connect(old),
        throwsA(anyOf(isA<IdentityMismatch>(), isA<Unreachable>())),
      );
      final peer = LanReceiver();
      await peer.connect(host.invite);
      await peer.decline();
    },
  );
  test(
    'no LAN interface gives the offline recovery path before inviting',
    () async {
      await expectLater(
        LanSender.start(source, addresses: () async => []),
        throwsA(isA<Unreachable>()),
      );
    },
  );
  test('pairing before a file is chosen waits for an explicit offer', () async {
    await host.cancel();
    final paired = Completer<void>();
    host = await LanSender.listen(addresses: loopback);
    final peer = LanReceiver();
    final pending = peer.connect(host.invite, onWaiting: paired.complete);
    await paired.future.timeout(const Duration(seconds: 5));
    expect(host.claimed, isTrue);
    await expectLater(
      LanReceiver().connect(host.invite),
      throwsA(isA<Rejected>()),
    );
    expect(await root.list().length, 1);
    await host.share(source);
    expect((await pending).name, 'notes.txt');
    expect(await root.list().length, 1);
    final result = await peer.accept(root);
    expect(await result.readAsString(), 'abc');
    expect(await host.done, Outcome.completed);
  });
}

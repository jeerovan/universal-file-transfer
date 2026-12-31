import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/identity.dart';
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';

void main() {
  late Directory root, dest;
  late LanSender host;
  late LanReceiver peer;
  Future<File> make(String name, List<int> data) async {
    final file = File(p.join(root.path, name));
    await file.parent.create(recursive: true);
    return file.writeAsBytes(data);
  }

  setUp(() async {
    root = await Directory.systemTemp.createTemp('uft-batch-');
    dest = await Directory(p.join(root.path, 'saved')).create();
    host = await LanSender.listen(addresses: () async => ['127.0.0.1']);
    peer = LanReceiver();
  });
  tearDown(() async {
    await host.cancel();
    await root.delete(recursive: true);
  });

  test(
    '50 MB stays whole and one extra byte produces three adjacent ranges',
    () {
      expect(downloadRanges(50000000), [(0, 50000000)]);
      expect(downloadRanges(50000001), [
        (0, 16666667),
        (16666667, 33333334),
        (33333334, 50000001),
      ]);
      expect(downloadRanges(50000002), [
        (0, 16666667),
        (16666667, 33333334),
        (33333334, 50000002),
      ]);
      expect(downloadRanges(50000002, parallel: false), [(0, 50000002)]);
      expect(downloadRanges(0), [(0, 0)]);
    },
  );

  test(
    'a paired receiver reviews the batch and saves only the checked files',
    () async {
      final ready = Completer<void>();
      final pending = peer.connectFiles(host.invite, onWaiting: ready.complete);
      await ready.future.timeout(const Duration(seconds: 5));
      final files = [
        for (var i = 0; i < 7; i++)
          await make('item-$i.txt', List.filled(128 * 1024, i)),
        await make('empty.txt', []),
        await make('other/item-0.txt', [91]),
      ];
      await host.shareFiles(files);
      final offers = await pending;
      expect(offers, hasLength(files.length));
      expect(await dest.list().length, 0);
      final selected = offers
          .where((o) => o.name != 'item-1.txt')
          .map((o) => o.id)
          .toSet();
      final progress = <int>[];
      final saved = await peer.acceptFiles(
        dest,
        selected: selected,
        onProgress: progress.add,
      );
      expect(await host.done, Outcome.completed);
      expect(saved.length, 8);
      expect(saved.map((f) => f.path).toSet().length, 8);
      expect(saved.any((f) => p.basename(f.path) == 'item-1.txt'), isFalse);
      for (var i = 0; i < saved.length; i++) {
        expect(
          await saved[i].readAsBytes(),
          await files[i == 0 ? 0 : i + 1].readAsBytes(),
        );
      }
      expect(progress, orderedEquals([...progress]..sort()));
      expect(progress.last, 6 * 128 * 1024 + 1);
      expect(host.peakDownloads, 3);
    },
  );

  for (final extra in [0, 2]) {
    test(
      'real TLS uses ${extra == 0 ? 1 : 3} simultaneous responses for 50 MB + $extra',
      () async {
        final file = File(p.join(root.path, 'threshold.bin'));
        final writer = await file.open(mode: FileMode.writeOnly);
        try {
          final block = List<int>.generate(100000, (i) => i % 251);
          for (var i = 0; i < 500; i++) {
            block[0] = i % 256;
            await writer.writeFrom(block);
          }
          if (extra > 0) await writer.writeFrom([91, 92]);
        } finally {
          await writer.close();
        }
        await host.share(file);
        await peer.connect(host.invite);
        final saved = await peer.accept(dest);
        expect(await saved.length(), 50000000 + extra);
        expect(await host.done, Outcome.completed);
        expect(host.peakDownloads, extra == 0 ? 1 : 3);
        if (extra != 0) {
          expect(await saved.openRead(50000000).expand((b) => b).toList(), [
            91,
            92,
          ]);
        }
      },
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  test(
    'a legacy peer cannot claim a batch but can receive a single file',
    () async {
      final a = await make('a', [1]);
      await host.shareFiles([
        a,
        await make('b', [2]),
      ]);
      await expectLater(
        LanReceiver(allowParallel: false).connect(host.invite),
        throwsA(isA<BatchUnsupported>()),
      );
      expect(host.claimed, isFalse);
      await host.cancel();
      host = await LanSender.start(a, addresses: () async => ['127.0.0.1']);
      final legacy = LanReceiver(allowParallel: false);
      await legacy.connect(host.invite);
      expect(await (await legacy.accept(dest)).readAsBytes(), [1]);
      expect(await host.done, Outcome.completed);
      expect(host.peakDownloads, 1);
    },
  );

  test(
    'the sender authorizes each approved file once and rejects early receipts',
    () async {
      await host.shareFiles([
        await make('a', [1]),
        await make('b', [2]),
      ]);
      final invite = host.invite;
      final (addr, port) = invite.endpoints.single;
      final client =
          HttpClient(context: SecurityContext(withTrustedRoots: false))
            ..findProxy = ((_) => 'DIRECT')
            ..badCertificateCallback = (cert, h, p) =>
                h == addr &&
                p == port &&
                base64UrlEncode(sha256.convert(cert.der).bytes) == invite.pin;
      addTearDown(() => client.close(force: true));
      var access = invite.secret;
      Future<List<int>> post(
        String path,
        int expected, {
        List<String>? ids,
        String? hash,
      }) async {
        final url = Uri(
          scheme: 'https',
          host: addr,
          port: port,
          path: '/uft/1/$path',
        );
        final request = await client.postUrl(url);
        request.followRedirects = false;
        request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $access');
        if (path == 'prepare-download') {
          request.headers.set('X-Session', invite.id);
          request.headers.set('X-UFT-Transfer', 'batch-ranges-v1');
        }
        if (hash != null) request.headers.set('X-SHA256', hash);
        final body = ids == null ? <int>[] : utf8.encode(jsonEncode(ids));
        request.contentLength = body.length;
        if (body.isNotEmpty) request.add(body);
        final res = await request.close();
        expect(res.statusCode, expected);
        return res.expand((chunk) => chunk).toList();
      }

      final response = await post('prepare-download', 200);
      access = jsonDecode(utf8.decode(response))['access'] as String;
      final first = host.offers.first, last = host.offers.last;
      final route = 'download/${first.id}';
      await post(route, 403);
      await post('accept', 403, ids: [first.id, first.id]);
      await post('accept', 403, ids: ['unknown']);
      await post('accept', 204, ids: [first.id]);
      await post('accept', 403, ids: [last.id]);
      await post('download/${last.id}', 403);
      await post('$route/part/0', 403);
      await post('saved', 403, hash: first.hash);
      expect(await post(route, 200), [1]);
      await post(route, 403);
      await post('saved', 403, hash: last.hash);
      await post('saved', 204, hash: first.hash);
      expect(await host.done, Outcome.completed);
    },
  );

  test(
    'a dropped offer poll reconnects once without replaying the QR claim',
    () async {
      final (context, pin) = await newIdentity();
      final server = await HttpServer.bindSecure(
        InternetAddress.loopbackIPv4,
        0,
        context,
      );
      addTearDown(() => server.close(force: true));
      final invite = Invitation.issue(
        [('127.0.0.1', server.port)],
        pin,
        DateTime.now(),
      );
      final access = token(32);
      final paths = <String>[];
      final ports = <int>[];
      server.listen((request) async {
        final path = request.uri.pathSegments.last;
        paths.add(path);
        ports.add(request.connectionInfo!.remotePort);
        final res = request.response;
        if (path == 'decline') {
          res.statusCode = 204;
        } else if (path == 'offer' && paths.length == 2) {
          (await res.detachSocket(writeHeaders: false)).destroy();
          return;
        } else {
          final ready = path == 'offer';
          res.statusCode = ready ? 200 : 202;
          res.write(
            jsonEncode({
              'sessionId': invite.id,
              'access': access,
              'transfer': 'batch-ranges-v1',
              if (ready)
                'files': {
                  token(16): {
                    'fileName': 'ready.txt',
                    'size': 0,
                    'hash': sha256.convert([]).toString(),
                  },
                },
            }),
          );
        }
        await res.close();
      });
      expect((await peer.connect(invite)).name, 'ready.txt');
      await peer.decline();
      expect(paths, ['prepare-download', 'offer', 'offer', 'decline']);
      expect(ports[1], ports[0]);
      expect(ports[2], isNot(ports[1]));
    },
  );

  test(
    'a verified batch retains every payload across filesystem aliases',
    () async {
      const names = ['\u0130', 'I\u0307', 'σ', 'ς', 'ß', 'ss', 'µ', 'μ'];
      final files = [
        for (final (index, name) in names.indexed)
          await make('$index/$name.txt', [index]),
      ];
      await host.shareFiles(files);
      await peer.connectFiles(host.invite);
      final saved = await peer.acceptFiles(dest);
      expect(await host.done, Outcome.completed);
      expect(await dest.list().length, files.length);
      for (final (index, file) in saved.indexed) {
        expect(await file.readAsBytes(), [index]);
      }
    },
  );

  test('declining a batch leaves the receiver empty', () async {
    await host.shareFiles([
      await make('a', [1]),
      await make('b', [2]),
    ]);
    await peer.connectFiles(host.invite);
    await expectLater(
      peer.acceptFiles(dest, selected: {}),
      throwsA(isA<Rejected>()),
    );
    await expectLater(
      peer.acceptFiles(dest, selected: {'unknown'}),
      throwsA(isA<Rejected>()),
    );
    await peer.decline();
    expect(await host.done, Outcome.declined);
    expect(await dest.list().isEmpty, isTrue);
  });

  test('cancelling concurrent files clears every partial', () async {
    final data = List.filled(2000000, 42);
    await host.shareFiles([
      for (var i = 0; i < 5; i++) await make('café-$i', data),
    ]);
    await peer.connectFiles(host.invite);
    Future<void>? stop;
    await expectLater(
      peer.acceptFiles(
        dest,
        onProgress: (n) {
          if (n >= 512000) stop ??= peer.cancel();
        },
      ),
      throwsA(isA<Cancelled>()),
    );
    await stop;
    expect(await host.done, Outcome.cancelled);
    expect(await dest.list().isEmpty, isTrue);
  });

  test('a later verification failure preserves files already saved', () async {
    final lateFile = await make('later.txt', [4]);
    await host.shareFiles([
      for (var i = 0; i < 3; i++) await make('file-$i.txt', [i]),
      lateFile,
    ]);
    await peer.connectFiles(host.invite);
    final saved = <File>[];
    await expectLater(
      peer.acceptFiles(
        dest,
        onSaved: (_, file) {
          // The fourth job cannot start until one of the three workers is free.
          if (saved.isEmpty) lateFile.writeAsBytesSync([5]);
          saved.add(file);
        },
      ),
      throwsA(isA<Damaged>()),
    );
    expect(await host.done, Outcome.failed);
    expect(saved, isNotEmpty);
    final files = await dest
        .list(recursive: true)
        .where((f) => f is File)
        .toList();
    expect(files.map((f) => f.path), unorderedEquals(saved.map((f) => f.path)));
    for (final file in saved) {
      expect(p.basename(file.path), isNot('later.txt'));
      expect(
        await file.readAsBytes(),
        await File(p.join(root.path, p.basename(file.path))).readAsBytes(),
      );
    }
  });

  test(
    'a changed batch item cannot leave a partial or a success receipt',
    () async {
      final bad = await make('changed', [11, 12, 13]);
      await host.shareFiles([
        await make('ok', [1, 2]),
        bad,
      ]);
      await peer.connectFiles(host.invite);
      await bad.writeAsBytes([11, 12, 99]);
      await expectLater(peer.acceptFiles(dest), throwsA(isA<Damaged>()));
      expect(await host.done, Outcome.failed);
      await for (final entry in dest.list(recursive: true)) {
        if (entry is File) {
          expect(p.basename(entry.path), 'ok');
          expect(await entry.readAsBytes(), [1, 2]);
        }
      }
    },
  );
}

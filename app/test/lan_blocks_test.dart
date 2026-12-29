import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/identity.dart';
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';

void main() {
  late Directory root;
  final loopback = InternetAddress.loopbackIPv4;
  setUp(() async {
    root = await Directory.systemTemp.createTemp('uft-blocks-');
  });
  tearDown(() => root.delete(recursive: true));

  test(
    'both paired LAN directions compress three uneven ranges on the wire',
    () async {
      final paired = Completer<FileSession>();
      final host = await LanSender.listen(
        addresses: () async => [loopback.address],
        onSession: paired.complete,
      );
      addTearDown(host.cancel);
      // Count ciphertext on loopback. TLS still terminates at the pinned peers.
      final meter = await ServerSocket.bind(loopback, 0);
      final sockets = <Socket>[];
      var wire = 0;
      addTearDown(() async {
        await meter.close();
        for (final socket in sockets) {
          socket.destroy();
        }
      });
      meter.listen((client) async {
        final server = await Socket.connect(
          loopback,
          host.invite.endpoints.single.$2,
        );
        sockets.addAll([client, server]);
        void forward(Socket a, Socket b) {
          a.listen(
            (data) {
              wire += data.length;
              b.add(data);
            },
            onDone: b.close,
            onError: (Object e) => b.destroy(),
          );
          b.done.catchError((Object e) => b);
        }

        forward(client, server);
        forward(server, client);
      });
      final scanner = await LanReceiver(
        candidates: (_) => [(loopback.address, meter.port)],
      ).pair(host.invite);
      addTearDown(scanner.close);
      final display = await paired.future.timeout(const Duration(seconds: 5));
      const size = 50000002;
      final plain = Uint8List(size);
      for (final (start, end) in downloadRanges(size)) {
        plain[start] = start % 251;
        plain[end - 1] = end % 239;
      }
      final input = await File(p.join(root.path, 'split.bin'))
          .writeAsBytes(plain);
      final digest = sha256.convert(plain);
      for (final sender in [scanner, display]) {
        final receiver = identical(sender, scanner) ? display : scanner;
        final results = [Completer<Outcome>(), Completer<Outcome>()];
        sender.onFileProgress = null;
        sender.report = null;
        sender.onResult = results.first.complete;
        receiver.onResult = results.last.complete;
        for (final peer in [sender, receiver]) {
          peer.onDisconnect = (error) {
            final result = peer == sender ? results.first : results.last;
            if (!result.isCompleted) result.completeError(error);
          };
        }
        final offer = Completer<List<Offer>>();
        receiver.onOffer = offer.complete;
        final files = <File>[];
        receiver.onSaved = (_, f) => files.add(f);
        var fileBytes = 0, total = 0;
        receiver.onFileProgress = (_, n) {
          expect(n - fileBytes, inInclusiveRange(1, 256 * 1024));
          fileBytes = n;
        };
        receiver.report = (phase, n) {
          if (phase == Phase.transferring) {
            expect(n, greaterThanOrEqualTo(total));
            total = n;
          } else if (phase == Phase.verifying) {
            expect([fileBytes, total], [size, size]);
          }
        };
        await sender.offer([input]);
        final item = (await offer.future.timeout(const Duration(seconds: 5)))
            .single;
        wire = 0;
        await receiver.accept(root, {item.id});
        expect(
          await Future.wait(
            results.map((r) => r.future),
            eagerError: true,
          ).timeout(const Duration(seconds: 60)),
          [Outcome.completed, Outcome.completed],
        );
        expect(scanner.peakDownloads, 3);
        expect([fileBytes, total], [size, size]);
        expect(await sha256.bind(files.single.openRead()).first, digest);
        expect(wire, inExclusiveRange(0, size ~/ 10));
      }
    },
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'a LAN peer omitting compression gets a fixed-length raw upload',
    () async {
      final (context, pin) = await newIdentity();
      final server = await HttpServer.bindSecure(loopback, 0, context);
      addTearDown(() => server.close(force: true));
      final invitation = Invitation.issue(
        [(loopback.address, server.port)],
        pin,
        DateTime.now(),
        session: true,
      );
      final bytes = Uint8List(300001);
      final digest = sha256.convert(bytes).toString();
      final received = Completer<void>();
      server.listen((request) async {
        if (WebSocketTransformer.isUpgradeRequest(request)) {
          final ws = await WebSocketTransformer.upgrade(request);
          await for (final text in ws) {
            final message = jsonDecode(text as String);
            if (message['op'] == 'offer') {
              ws.add(
                jsonEncode({
                  'op': 'accept',
                  'id': message['id'],
                  'files': (message['files'] as Map).keys.toList(),
                }),
              );
            } else if (message['op'] == 'sent') {
              await received.future;
              ws.add(
                jsonEncode({
                  'op': 'saved',
                  'id': message['id'],
                  'hash': digest,
                }),
              );
            }
          }
        } else {
          expect(request.headers.value('X-UFT-Blocks'), isNull);
          expect(request.contentLength, bytes.length);
          expect((await sha256.bind(request).first).toString(), digest);
          request.response.statusCode = 204;
          await request.response.close();
          received.complete();
        }
      });
      final session = await LanReceiver().pair(invitation);
      addTearDown(session.close);
      final done = Completer<Outcome>();
      session.onResult = done.complete;
      await session.offer([
        await File(p.join(root.path, 'raw.bin')).writeAsBytes(bytes),
      ]);
      expect(
        await done.future.timeout(const Duration(seconds: 10)),
        Outcome.completed,
      );
      expect(received.isCompleted, isTrue);
    },
  );
}

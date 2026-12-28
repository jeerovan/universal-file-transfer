// Run with dart test/local_peers.dart [--lan]. No production test switches.
// The QR PNG travels through an anonymous pipe instead of a camera.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/qr_image.dart';

const length = 8388608;

Future<void> receive(bool lan) async {
  final input = BytesBuilder();
  await for (final chunk in stdin.timeout(const Duration(seconds: 30))) {
    input.add(chunk);
  }
  final scan = Invitation.parse(readCode(input.takeBytes()), DateTime.now());
  final peer = LanReceiver(
    candidates: lan ? null : (entries) => [('127.0.0.1', entries.single.$2)],
  );
  final offer = await peer.connect(scan);
  if (offer.size != length || offer.name != 'fixture.bin') {
    throw StateError('Wrong offer');
  }
  final file = await peer.accept(Directory.current);
  var index = 0;
  await for (final chunk in file.openRead()) {
    for (final byte in chunk) {
      if (byte != index++ % 251) throw StateError('Wrong byte');
    }
  }
  if (index != length) throw StateError('Truncation');
  stdout.writeln('Recipient checked all $index bytes');
}

Future<void> main(List<String> args) async {
  final lan = args.contains('--lan');
  if (args.contains('--child')) {
    await receive(lan);
    return;
  }
  final dir = await Directory.systemTemp.createTemp('uft-pair-');
  LanSender? sender;
  Process? child;
  try {
    final file = File(p.join(dir.path, 'fixture.bin'));
    final output = file.openWrite();
    for (var i = 0; i < length; i += 65536) {
      output.add(
        Uint8List.fromList(List.generate(65536, (n) => (n + i) % 251)),
      );
      await output.flush();
    }
    await output.close();
    sender = await LanSender.start(
      file,
      addresses: lan ? localAddresses : () async => ['127.0.0.1'],
    );
    var code = sender.invite.encode();
    if (!lan) {
      // Loopback is deliberately invalid in production QR scans. Model one
      // private address in the image and map it to the local test listener.
      final payload = jsonDecode(code) as Map<String, dynamic>;
      payload['hosts'] = [
        ['10.1.2.3', sender.invite.endpoints.single.$2],
      ];
      code = jsonEncode(payload);
    }
    final png = renderCode(code);
    child = await Process.start(Platform.resolvedExecutable, [
      '--packages=${p.absolute('.dart_tool', 'package_config.json')}',
      Platform.script.toFilePath(),
      '--child',
      if (lan) '--lan',
    ], workingDirectory: dir.path);
    final result = child.stdout.transform(utf8.decoder).join();
    final errors = child.stderr.transform(utf8.decoder).join();
    child.stdin.add(png);
    await child.stdin.close();
    final rc = await child.exitCode.timeout(const Duration(seconds: 60));
    if (rc != 0) {
      final error = (await errors).split('\n').skip(1).firstOrNull;
      throw StateError('Receiver failed ($rc) ${error?.split(':').first}');
    }
    final outcome = await sender.done.timeout(const Duration(seconds: 5));
    if (outcome != Outcome.completed) throw StateError('Missing receipt');
    stdout.write(await result);
    stdout.writeln(
      'Sender received verified save receipt via ${lan ? 'LAN interface' : 'loopback'} HTTPS',
    );
  } finally {
    child?.kill();
    await sender?.cancel();
    await dir.delete(recursive: true);
  }
}

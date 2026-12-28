import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/invitation.dart';

import 'metrics.dart';
import 'rtc.dart';

Future<String> httpsSend(File file, String host, Metrics m, bool cancel) async {
  m.mark('arm');
  final sender = await LanSender.listen(
    addresses: () async => [host],
    report: (phase, count) {
      if (phase == Phase.transferring) {
        if (count == 0) m.mark('start');
        m.progress(count);
      } else if (phase == Phase.verifying) {
        m.mark('verify');
      }
    },
  );
  try {
    m.mark('hash');
    await sender.share(file);
    m.data['digest'] = sender.offer.hash;
    m.mark('ready');
    emit('invite', sender.invite.encode());
    final outcome = await sender.done;
    m.data['peakDownloads'] = sender.peakDownloads;
    if (outcome != (cancel ? Outcome.cancelled : Outcome.completed)) {
      throw StateError('Unexpected receipt');
    }
    return outcome.name;
  } finally {
    await sender.cancel();
  }
}

Future<String> httpsReceive(
  Directory dir,
  Invitation invite,
  int size,
  Metrics m,
  bool cancel,
  bool adaptive,
) async {
  final client = LanReceiver(allowParallel: adaptive);
  m.mark('connect');
  final offer = await client.connect(invite);
  if (offer.size != size || offer.name != 'fixture.bin') {
    throw StateError('Offer mismatch');
  }
  m.data['digest'] = offer.hash;
  m.mark('start');
  Future<void>? stopping;
  try {
    final result = await client.accept(
      dir,
      onProgress: (count) {
        m.progress(count);
        if (cancel && count >= 8000000 && stopping == null) {
          m.mark('cancel');
          stopping = client.cancel();
        }
      },
      onVerifying: () => m.mark('verify'),
    );
    m.mark('saved');
    if (cancel || await result.length() != size) {
      throw StateError('Unexpected save');
    }
    return 'completed';
  } on Cancelled {
    await stopping;
    if (!cancel || !await dir.list().isEmpty) rethrow;
    return 'cancelled';
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final m = Metrics();
  try {
    final lines = StreamIterator(
      stdin.transform(utf8.decoder).transform(const LineSplitter()),
    );
    Future<String> next() async {
      if (!await lines.moveNext()) throw StateError('Missing input');
      return lines.current;
    }

    final config = jsonDecode(await next()) as Map<String, dynamic>;
    final local = config['local'] as String;
    final peer = config['peer'] as String;
    if (!isLan(local) ||
        !isLan(peer) ||
        !(await localAddresses()).contains(local)) {
      throw StateError('No local interface');
    }
    final size = config['size'] as int;
    final rtc = config['protocol'] == 'rtc';
    final cancel = config['cancel'] == true;
    final dir = Directory(config['folder'] as String);
    String outcome;
    if (config['role'] == 'send') {
      final source = File(p.join(dir.path, 'fixture.bin'));
      if (await source.length() != size) throw StateError('Wrong fixture');
      outcome = rtc
          ? await rtcSend(source, local, peer, m, cancel)
          : await httpsSend(source, local, m, cancel);
    } else {
      await dir.create(recursive: true);
      if (!await dir.list().isEmpty) throw StateError('Stale output folder');
      m.mark('waiting');
      final invite = Invitation.parse(await next(), DateTime.now());
      if (invite.endpoints.single.$1 != peer) throw Rejected();
      outcome = rtc
          ? await rtcReceive(dir, invite, local, size, m, cancel)
          : await httpsReceive(
              dir,
              invite,
              size,
              m,
              cancel,
              config['protocol'] == 'https-auto',
            );
    }
    m.finish(outcome);
    await stdout.flush();
    // A real app stays open after returning to its result screen. Keep the
    // native event loop alive outside the timed sample for pending I/O.
    if (Platform.environment['UFT_IMMEDIATE_EXIT'] != '1') {
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    exit(0);
  } catch (error, stack) {
    final at = stack
        .toString()
        .split('\n')
        .where((s) => s.contains('package:uft_evaluation/'))
        .take(3)
        .map((s) => s.split('package:uft_evaluation/').last)
        .join(' ');
    emit('error', [m.phase, error.runtimeType.toString(), at, m.bytes]);
    await stdout.flush();
    exit(1);
  }
}

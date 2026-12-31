// Requires a usable LAN address. The HTTPS listener and client are real.
// Only the join boundary is stubbed, to make a forbidden fallback observable.
import 'dart:async';
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:universal_file_transfer/internet.dart';
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/transfer_model.dart';
import 'package:universal_file_transfer/wifi.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Renewed LAN listeners present a fresh pinned certificate', (
    tester,
  ) async {
    const limit = Duration(seconds: 15);
    Invitation? previous;
    for (var i = 0; i < 2; i++) {
      final accepted = Completer<FileSession>();
      final host = await LanSender.listen(
        addresses: () async => ['127.0.0.1'],
        onSession: accepted.complete,
      );
      try {
        final invite = host.invite;
        if (previous != null) {
          expect(invite.pin == previous.pin, isFalse);
          final stale = LanReceiver(candidates: (_) => invite.endpoints);
          await expectLater(
            stale.pair(previous).timeout(limit),
            throwsA(isA<IdentityMismatch>()),
          );
          expect(host.claimed, isFalse);
        }
        // Binding succeeds on iOS even if the listener has no leaf to present.
        final peer = await LanReceiver().pair(invite).timeout(limit);
        await accepted.future.timeout(limit);
        await peer.close();
        previous = invite;
      } finally {
        await host.cancel();
      }
    }
  });

  for (final route in ['reachable', 'wrong pin', 'rejected', 'unreachable']) {
    testWidgets('Dual QR, LAN $route', (tester) async {
      await tester.pumpWidget(const SizedBox());
      FileSession? accepted;
      final listener = await LanSender.listen(
        addresses: pairingAddresses,
        onSession: (s) => accepted = s,
      );
      final invite = listener.invite.withRoom(RoomTicket('r' * 22, 'k' * 32));
      final data = jsonDecode(invite.encode()) as Map<String, dynamic>;
      var joins = 0;
      final client = TransferModel(
        addresses: pairingAddresses,
        openRoom: (ticket) async {
          if (ticket != null) joins++;
          throw SignalingUnavailable();
        },
      );
      addTearDown(() async {
        client.dispose();
        await accepted?.close();
        await listener.cancel();
      });
      if (route == 'wrong pin') data['pin'] = token(32);
      if (route == 'rejected') data['token'] = token(32);
      if (route == 'unreachable') await listener.cancel();
      await client.receive(jsonEncode(data));
      expect(joins, route == 'unreachable' ? 1 : 0);
      expect(client.webRtc, isFalse);
      expect(client.paired, route == 'reachable');
      expect(accepted != null, route == 'reachable');
      expect(client.lastStop?.message, switch (route) {
        'wrong pin' => describe(IdentityMismatch()),
        'rejected' => describe(Rejected()),
        'unreachable' => describe(SignalingUnavailable()),
        _ => null,
      });
      debugPrint('RTC dual QR checked LAN $route and $joins internet joins');
    });
  }
}

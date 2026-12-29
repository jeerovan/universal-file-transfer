// Requires a usable LAN address. The HTTPS listener and client are real.
// Only the join boundary is stubbed, to make a forbidden fallback observable.
import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:universal_file_transfer/internet.dart';
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/lan.dart';
import 'package:universal_file_transfer/transfer_model.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  for (final route in ['reachable', 'wrong pin', 'rejected', 'unreachable']) {
    testWidgets('Dual QR, LAN $route', (tester) async {
      await tester.pumpWidget(const SizedBox());
      FileSession? accepted;
      final listener = await LanSender.listen(onSession: (s) => accepted = s);
      final invite = listener.invite.withRoom(RoomTicket('r' * 22, 'k' * 32));
      final data = jsonDecode(invite.encode()) as Map<String, dynamic>;
      var joins = 0;
      final client = TransferModel(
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

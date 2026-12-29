import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

/// Keep only the two candidate types. ICE stats also contain private addresses.
Future<void> checkDirectPair(RTCPeerConnection pc) async {
  final reports = await pc.getStats().timeout(const Duration(seconds: 5));
  final byId = {for (final report in reports) report.id: report};
  final selected = reports
      .where((r) => r.type == 'transport')
      .map((r) => r.values['selectedCandidatePairId'])
      .nonNulls
      .firstOrNull;
  final pair =
      byId[selected] ??
      reports
          .where(
            (r) =>
                r.type == 'candidate-pair' &&
                r.values['state'] == 'succeeded' &&
                r.values['nominated'].toString() == 'true',
          )
          .firstOrNull;
  final local = byId[pair?.values['localCandidateId']];
  final remote = byId[pair?.values['remoteCandidateId']];
  final types = [
    local?.values['candidateType'],
    remote?.values['candidateType'],
  ];

  expect(
    types.every(const {'host', 'srflx', 'prflx'}.contains),
    isTrue,
    reason: 'Expected a selected pair of direct ICE candidates',
  );
  debugPrint('RTC selected ICE types ${types.join(" / ")}');
}

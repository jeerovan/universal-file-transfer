import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:universal_file_transfer/invitation.dart';
import 'package:universal_file_transfer/qr_image.dart';

void main() {
  test('PNG image import round-trips the exact QR invitation', () {
    final now = DateTime.utc(2026);
    final code = Invitation.issue(
      [('10.1.2.3', 54733), ('192.168.1.123', 65001), ('fd22::123', 32123)],
      List.filled(32, 42),
      now,
    ).encode();
    final png = renderCode(code);
    expect(png.take(4), [137, 80, 78, 71]);
    final decoded = readCode(png);
    expect(Invitation.parse(decoded, now).encode() == code, isTrue);
    expect(() => readCode(Uint8List(42)), throwsFormatException);
  });
  test(
    'import reads an exported QR when the camera detector misses its grid',
    () {
      final random = Random(70);
      String field(int n) =>
          base64UrlEncode(List.generate(n, (_) => random.nextInt(256)));
      final sample = jsonEncode({
        'v': 'uft/1',
        'id': field(16),
        'token': field(32),
        'pin': field(32),
        'exp': 1234567890123,
        'hosts': [
          ['192.168.1.12', 52345],
        ],
      });
      expect(readCode(renderCode(sample)) == sample, isTrue);
    },
  );
  test('internet QR imports after a degenerate detector transform', () {
    for (final seed in [79, 83, 103]) {
      final r = Random(seed);
      String field(int n) =>
          base64UrlEncode(List.generate(n, (_) => r.nextInt(256)));
      final sample = jsonEncode({
        'v': 'uft/1',
        'rtc': ['r' * 22, 't' * 32],
        'session': 1,
        'id': field(16),
        'token': field(32),
        'pin': '',
        'exp': 1798438495123,
        'hosts': <Object>[],
      });
      expect(
        readCode(renderCode(sample)) == sample,
        isTrue,
        reason: 'seed $seed',
      );
    }
  });
  test('desktop display QR decodes after conversion to a phone image', () {
    const sample = 'Local transfer test fixture';
    final frame = img.decodePng(renderCode(sample))!;
    expect(readCode(img.encodeJpg(frame, quality: 80)), sample);
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:universal_file_transfer/invitation.dart';

void main() {
  final now = DateTime.utc(2026, 12, 25);
  test('scan only accepts a current, bounded LAN invitation', () {
    final original = Invitation.issue(
      [('192.168.1.12', 54321), ('fd01::7', 4567)],
      List.filled(32, 123),
      now,
    );
    final scan = Invitation.parse(original.encode(), now);
    expect(scan.endpoints, original.endpoints);
    expect(scan.pin, original.pin);
    expect(scan.secret, original.secret);
    expect(scan.id, original.id);
    expect(
      () => Invitation.parse(
        original.encode(),
        now.add(const Duration(minutes: 5)),
      ),
      throwsA(isA<Expired>()),
    );
    for (final bad in ['https://example.org', '{}', '[]', 'x' * 2049]) {
      expect(() => Invitation.parse(bad, now), throwsFormatException);
    }
    for (final changes in <Map<String, Object>>[
      {'v': 'something-else'},
      {'token': 'short'},
      {'pin': true},
      {'id': '?'},
      {'hosts': []},
      {
        'hosts': List.filled(5, ['10.0.0.1', 5000]),
      },
      for (final host in [
        'example.org',
        '10.0.0.1/',
        '10.01.0.1',
        '127.0.0.1',
        '::1',
        '169.254.169.254',
        '8.8.8.8',
        '224.0.0.1',
        '::ffff:127.0.0.1',
      ])
        {
          'hosts': [
            [host, 5000],
          ],
        },
      for (final port in [0, 80, 65536, '5000'])
        {
          'hosts': [
            ['10.1.2.3', port],
          ],
        },
    ]) {
      final json = jsonDecode(original.encode()) as Map<String, dynamic>;
      expect(
        () => Invitation.parse(jsonEncode({...json, ...changes}), now),
        throwsFormatException,
      );
    }
  });
}

import 'dart:math';

import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/services/recovery_code.dart';
import 'package:hanna_installment/utils/password_hasher.dart';

void main() {
  test('code: 4-4-4, sirf saaf harf (0/O/1/I/L nahi)', () {
    final r = Random(7);
    for (var i = 0; i < 200; i++) {
      final c = RecoveryCode.generate(r);
      expect(c, matches(RegExp(r'^[A-Z0-9]{4}-[A-Z0-9]{4}-[A-Z0-9]{4}$')));
      expect(c.contains(RegExp('[01OIL]')), isFalse);
    }
  });

  test('normalize: chhote harf / space / dash sab chalein', () {
    expect(RecoveryCode.normalize('abcd efgh-jkmn'), 'ABCDEFGHJKMN');
    expect(RecoveryCode.normalize(' AB-CD '), 'ABCD');
  });

  test('hash + verify (jo app_settings mein rakha jata hai)', () async {
    const code = 'ABCD-EFGH-JKMN';
    final h = await PasswordHasher.hash(RecoveryCode.normalize(code));
    expect(await PasswordHasher.verify(RecoveryCode.normalize('abcd efgh jkmn'), h), isTrue);
    expect(await PasswordHasher.verify(RecoveryCode.normalize('ABCD-EFGH-JKMP'), h), isFalse);
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/installment/inst_period_lock.dart';

void main() {
  test('mahina band: us mahine tak sab band, agla din khula', () {
    final until = instLockEndOfMonth(DateTime(2026, 11, 15)); // 1 Dec 00:00
    expect(until, DateTime(2026, 12, 1).millisecondsSinceEpoch);
    expect(instIsLocked(DateTime(2026, 11, 30, 23, 59).millisecondsSinceEpoch, until), isTrue);
    expect(instIsLocked(DateTime(2026, 12, 1).millisecondsSinceEpoch, until), isFalse);
    expect(instIsLocked(DateTime(2020, 1, 1).millisecondsSinceEpoch, 0), isFalse); // lock nahi
  });

  test('December ka lock: saal badalta hai', () {
    expect(instLockEndOfMonth(DateTime(2026, 12, 3)), DateTime(2027, 1, 1).millisecondsSinceEpoch);
  });
}

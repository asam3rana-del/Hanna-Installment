import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/installment/inst_old_data_fix.dart';

void main() {
  test('purani sale ki tareekh: pehli qist se ek mahina pehle', () {
    expect(instGuessSaleDate(DateTime(2026, 3, 15).millisecondsSinceEpoch), DateTime(2026, 2, 15).millisecondsSinceEpoch);
    expect(instGuessSaleDate(DateTime(2026, 1, 10).millisecondsSinceEpoch), DateTime(2025, 12, 10).millisecondsSinceEpoch);
    expect(instGuessSaleDate(DateTime(2026, 3, 31).millisecondsSinceEpoch), DateTime(2026, 2, 28).millisecondsSinceEpoch);
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/installment/inst_monthly_closing.dart';

void main() {
  test('munafa ka farq: upar / neeche, faisad', () {
    expect(instChangeText(110000, 100000), contains('↑ 10%'));
    expect(instChangeText(90000, 100000), contains('↓ 10%'));
    expect(instChangeText(5000, 0), isNot(contains('%')));
  });
}

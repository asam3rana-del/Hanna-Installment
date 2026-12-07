import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/installment/inst_position.dart';

void main() {
  test('dukaan ki qeemat = maal + lena + cash + bank − dena', () {
    const b = BusinessPosition(stock: 500000, receivable: 300000, cash: 20000, bank: 80000, payable: 150000);
    expect(b.worth, 750000);
  });
}

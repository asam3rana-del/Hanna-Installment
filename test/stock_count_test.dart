import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/installment/inst_models.dart';
import 'package:hanna_installment/installment/inst_stock_count.dart';

/// Stock ki physical ginti: kitne mile, kaun se gum, gum ki maaliyat.
void main() {
  InstItem it(int id, String model, double cost, String imei) =>
      InstItem(id: id, categoryId: 1, brand: 'Samsung', model: model, costPrice: cost, idValues: {'IMEI 1': imei});

  final stock = [it(1, 'A15', 30000, '111111111111111'), it(2, 'A25', 40000, '222222222222222'), it(3, 'A35', 50000, '333333333333333')];

  test('sab mile => poori', () {
    final s = stockCountSummary(stock, {1, 2, 3});
    expect(s.found, 3);
    expect(s.complete, isTrue);
    expect(s.missingCost, 0);
    expect(s.totalCost, 120000);
  });

  test('ek gum => list aur maaliyat', () {
    final s = stockCountSummary(stock, {1, 3});
    expect(s.found, 2);
    expect(s.missing.single.model, 'A25');
    expect(s.missingCost, 40000);
  });

  test('purani ginti ka koi id ab stock mein nahi => ginti mein nahi', () {
    final s = stockCountSummary(stock, {1, 2, 3, 99});
    expect(s.found, 3);
    expect(s.total, 3);
  });

  test('report mein gum + system se bahar wale', () {
    final s = stockCountSummary(stock, {1});
    final r = stockCountReport(s, extras: const ['999999999999999'], shop: 'Test', at: DateTime(2026, 11, 29, 9, 5));
    expect(r, contains('1 / 3'));
    expect(r, contains('A25'));
    expect(r, contains('A35'));
    expect(r, contains('999999999999999'));
  });
}

import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/installment/inst_plan_math.dart';
import 'package:hanna_installment/installment/inst_summary.dart';

/// Rozana / mahana khulasa: sale, aamad (naqd / bank), chhoot, kharche, din war.
void main() {
  final d1 = DateTime(2026, 11, 1).millisecondsSinceEpoch;
  final d2 = DateTime(2026, 11, 2).millisecondsSinceEpoch;
  final d3 = DateTime(2026, 11, 3).millisecondsSinceEpoch;
  const h = 3600 * 1000;

  final plans = <SumPlan>[
    (at: d1 + h, total: 50000, status: planActive),
    (at: d1 + 2 * h, total: 30000, status: planCancelled),
    (at: d2 + h, total: 20000, status: planCompleted),
  ];
  final pays = <SumPay>[
    (at: d1 + h, kind: payAdvance, method: 'cash', amount: 10000, fine: 0),
    (at: d1 + 3 * h, kind: payInstallment, method: 'bank', amount: 4000, fine: 200),
    (at: d1 + 4 * h, kind: payDiscount, method: 'cash', amount: 500, fine: 0),
    (at: d2 + h, kind: payInstallment, method: 'cash', amount: 3000, fine: 0),
  ];
  final receipts = <SumReceipt>[(at: d1 + 5 * h, method: 'cash', amount: 1500)];
  final sales = <SumSale>[
    (at: d1 + 6 * h, price: 8000, returnedAt: 0, refund: 0),
    (at: d1 + 7 * h, price: 9000, returnedAt: d2 + 2 * h, refund: 8500), // aaj bechi, kal wapas
  ];
  final expenses = <SumExpense>[(at: d1 + 8 * h, amount: 700), (at: d2 + 8 * h, amount: 300)];

  test('ek din: cancelled plan bahar, baad mein wapas hui sale apne din par rehti (din nahi badalta), chhoot aamad mein nahi', () {
    final s = computeSummary(
        from: d1, to: d2, plans: plans, pays: pays, receipts: receipts, sales: sales, expenses: expenses, grossProfit: 900, netProfit: 200);
    expect(s.newPlans, 1);
    expect(s.newPlansValue, 50000);
    expect(s.cashSalesCount, 2);
    expect(s.totalSale, 67000);
    expect(s.refunds, 0, reason: 'wapsi agle din hui');
    expect(s.advance, 10000);
    expect(s.installments, 4000);
    expect(s.fines, 200);
    expect(s.discounts, 500);
    expect(s.oldBalance, 1500);
    expect(s.moneyIn, 10000 + 4000 + 200 + 1500 + 17000);
    expect(s.inCash, 10000 + 1500);
    expect(s.inBank, 4200);
    expect(s.expenses, 700);
    expect(s.netProfit, 200);
  });

  test('mahina: din war sirf kaam wale din, jor barabar', () {
    final days = dayBreakdown(from: d1, to: d3 + 24 * h, plans: plans, pays: pays, receipts: receipts, sales: sales, expenses: expenses);
    expect(days.length, 2);
    expect(days.first.day, d1);
    expect(days.first.moneyIn, 32700);
    expect(days.last.moneyIn, 3000);
    expect(days.last.sale, 20000);
    expect(days.last.expenses, 300 + 8500, reason: 'kharch + wapsi ki raqam');
    final month = computeSummary(from: d1, to: d3 + 24 * h, plans: plans, pays: pays, receipts: receipts, sales: sales, expenses: expenses);
    expect(days.fold<double>(0, (a, d) => a + d.moneyIn), month.moneyIn);
  });

  test('text mein sab ankde, profit sirf jab dikhana ho', () {
    final s = computeSummary(from: d1, to: d2, plans: plans, pays: pays, receipts: receipts, sales: sales, expenses: expenses, netProfit: 123);
    final t = summaryText(s, title: 'Daily', shop: 'Test Shop');
    expect(t, contains('Test Shop'));
    expect(t, contains('123'));
    final hidden = summaryText(s, title: 'Daily', shop: 'Test Shop', showProfit: false);
    expect(hidden.contains('123'), isFalse);
  });
}

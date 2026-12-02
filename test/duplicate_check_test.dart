import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/installment/inst_duplicate_check.dart';

DupPay pay(int id, {int plan = 1, double amount = 5000, int atMin = 0, String by = '', String sid = ''}) =>
    (id: id, planId: plan, amount: amount, paidAt: 1700000000000 + atMin * 60000, receivedBy: by, serverId: sid);

void main() {
  test('origin: serverId se device tag', () {
    expect(paymentOrigin('inst_payment:AB12-45'), 'AB12');
    expect(paymentOrigin('inst_payment:PC-X-7'), 'PC-X');
    expect(paymentOrigin(''), '');
    expect(paymentOrigin('inst_payment:7'), '');
  });

  test('do device, ek plan, ek raqam, 12 ghante ke andar → shak', () {
    final r = findSuspectDuplicates([
      pay(1, atMin: 0, sid: 'inst_payment:MOB1-1'),
      pay(2, atMin: 90, sid: 'inst_payment:PC1-1'),
    ]);
    expect(r, hasLength(1));
    expect(r.first.otherDevice, isTrue);
  });

  test('do staff (ek hi device) → shak; ek hi device + ek hi staff → nahi', () {
    expect(findSuspectDuplicates([pay(1, by: 'Ali', sid: 'inst_payment:M-1'), pay(2, atMin: 30, by: 'Bilal', sid: 'inst_payment:M-2')]), hasLength(1));
    expect(findSuspectDuplicates([pay(1, by: 'Ali', sid: 'inst_payment:M-1'), pay(2, atMin: 30, by: 'ali', sid: 'inst_payment:M-2')]), isEmpty);
  });

  test('mukhtalif raqam, mukhtalif plan, ya 12 ghante se zyada → nahi', () {
    expect(findSuspectDuplicates([pay(1, sid: 'inst_payment:A-1'), pay(2, amount: 4000, sid: 'inst_payment:B-1')]), isEmpty);
    expect(findSuspectDuplicates([pay(1, sid: 'inst_payment:A-1'), pay(2, plan: 2, sid: 'inst_payment:B-1')]), isEmpty);
    expect(findSuspectDuplicates([pay(1, sid: 'inst_payment:A-1'), pay(2, atMin: 13 * 60, sid: 'inst_payment:B-1')]), isEmpty);
  });

  test('"Dono sahi" wala jora dobara nahi aata (chaabi tarteeb se be-niyaz)', () {
    final a = pay(1, sid: 'inst_payment:A-1'), b = pay(2, atMin: 5, sid: 'inst_payment:B-1');
    final key = findSuspectDuplicates([a, b]).single.key;
    expect(DupPair(b, a, otherDevice: true, otherStaff: false).key, key);
    expect(findSuspectDuplicates([a, b], dismissed: {key}), isEmpty);
  });
}

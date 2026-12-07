import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/services/support_report.dart';

void main() {
  test('support message: version, branch, sync; lambi crash kati hui', () {
    final t = SupportReport.compose(
      app: 'Hanna Installment',
      build: '88',
      platform: 'Android',
      branch: 'bhikhi-shop',
      user: 'asam',
      lastSyncMs: 0,
      pending: 3,
      crash: 'x' * 1000,
    );
    expect(t, contains('Build: 88 · Android'));
    expect(t, contains('Branch: bhikhi-shop'));
    expect(t, contains('Cloud par jana baqi: 3'));
    expect(t, contains('kabhi nahi'));
    expect(t.length, lessThan(900));
  });
}

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_ledger_reports.dart';
import 'inst_pdf.dart';
import 'inst_plan_math.dart';
import 'inst_plan_repository.dart';
import 'inst_purchase_repository.dart';
import 'inst_repository.dart';
import 'inst_reports.dart' show monthRange;
import 'inst_summary.dart';
import 'inst_ui.dart';

// Mahana Closing: maalik ke liye ek page — mahine ki sale, wasooli, kharcha, munafa (pichhle mahine se farq) aur
// aaj ki dukaan ki halat (lena, stock, cash, dena). PDF / Excel (CSV) dono, din-ba-din jadwal ke saath.

/// Pure: munafa ka farq, "+12,000 (↑ 8%)" jaisa.
String instChangeText(double now, double before) {
  final d = now - before;
  final sign = d >= 0 ? '+' : '−';
  final pct = before.abs() < 1 ? '' : ' (${d >= 0 ? '↑' : '↓'} ${(d.abs() / before.abs() * 100).toStringAsFixed(0)}%)';
  return '$sign${instRs(d.abs())}$pct';
}

Future<void> shareMonthlyClosing(BuildContext context, DateTime month) async {
  final (from, to) = monthRange(month);
  final (pf, pt) = monthRange(DateTime(month.year, month.month - 1, 1));
  final repo = InstSummaryRepository.instance;
  final (s, days) = await repo.load(from: from, to: to, withDays: true);
  final (prev, _) = await repo.load(from: pf, to: pt);
  final today = dayStart(DateTime.now());
  final views = await InstPlanRepository.instance.list(today: today);
  final rec = receivables(views);
  final sv = await InstRepository.instance.stockValue();
  final buy = await InstPurchaseRepository.instance.summary(from: today, to: today);
  final money = await InstRepository.instance.cashBalances();
  final pos = BusinessPosition(
    receivable: rec.fold<double>(0, (a, r) => a + r.remaining),
    overdue: rec.fold<double>(0, (a, r) => a + r.overdue),
    stockCost: sv.cost,
    stockCash: sv.cash,
    payable: buy.payable,
    cash: money.$1,
    bank: money.$2,
  );
  if (!context.mounted) return;
  final title = '${Loc.t('Monthly Closing', 'ماہانہ کلوزنگ')} — ${DateFormat('MMMM yyyy').format(month)}';
  final f = DateFormat('dd MMM');
  await InstPdf.shareTable(
    context,
    base: 'closing_${DateFormat('yyyy_MM').format(month)}',
    title: title,
    sub: Loc.t('Sale, collection, expense, profit + shop position today', 'سیل، وصولی، خرچ، منافع + آج دکان کی حالت'),
    summary: [
      (Loc.t('Total sale', 'کل سیل'), instRs(s.totalSale)),
      (Loc.t('New qist plans', 'نئے قسط پلان'), '${s.newPlans} · ${instRs(s.newPlansValue)}'),
      (Loc.t('Money in', 'کل آمد'), instRs(s.moneyIn)),
      (Loc.t('Expenses', 'خرچ'), instRs(s.expenses)),
      (Loc.t('Paid to suppliers', 'سپلائر کو ادا'), instRs(s.supplierPaid)),
      (Loc.t('Gross profit', 'کل منافع'), instRs(s.grossProfit)),
      (Loc.t('Net profit', 'خالص منافع'), instRs(s.netProfit)),
      (Loc.t('vs last month', 'پچھلے مہینے سے'), instChangeText(s.netProfit, prev.netProfit)),
      (Loc.t('To receive (late)', 'لینا (لیٹ)'), '${instRs(pos.receivable)} (${instRs(pos.overdue)})'),
      (Loc.t('Stock at cost', 'اسٹاک خرید پر'), instRs(pos.stockCost)),
      (Loc.t('Cash / Bank', 'کیش / بینک'), '${instRs(pos.cash)} / ${instRs(pos.bank)}'),
      (Loc.t('To pay suppliers', 'سپلائرز کو دینا'), instRs(pos.payable)),
      (Loc.t('Shop value today', 'آج دکان کی قیمت'), instRs(pos.net)),
    ],
    headers: [Loc.t('Day', 'دن'), Loc.t('Sale', 'سیل'), Loc.t('Money in', 'آمد'), Loc.t('Expense', 'خرچ')],
    rows: [for (final d in days) [f.format(DateTime.fromMillisecondsSinceEpoch(d.day)), instRs(d.sale), instRs(d.moneyIn), instRs(d.expenses)]],
    right: const {1, 2, 3},
  );
}

class InstMonthlyClosingScreen extends StatefulWidget {
  const InstMonthlyClosingScreen({super.key});
  @override
  State<InstMonthlyClosingScreen> createState() => _InstMonthlyClosingScreenState();
}

class _InstMonthlyClosingScreenState extends State<InstMonthlyClosingScreen> {
  bool _busy = false;

  Future<void> _go(DateTime m) async {
    setState(() => _busy = true);
    try {
      await shareMonthlyClosing(context, m);
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final now = DateTime.now();
    final months = [for (var i = 0; i < 12; i++) DateTime(now.year, now.month - i, 1)];
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('Monthly Closing', 'ماہانہ کلوزنگ'),
            Loc.t('One page for the owner — PDF or Excel', 'مالک کے لیے ایک صفحہ — PDF یا ایکسل')),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView(padding: const EdgeInsets.all(14), children: [
            for (final m in months)
              Card(
                child: ListTile(
                  leading: Icon(Icons.picture_as_pdf_outlined, color: p.navyInk),
                  title: Text(DateFormat('MMMM yyyy').format(m)),
                  subtitle: Text(m.month == now.month && m.year == now.year
                      ? Loc.t('Running month (till today)', 'چلتا مہینہ (آج تک)')
                      : Loc.t('Closed month', 'گزرا مہینہ')),
                  trailing: const Icon(Icons.ios_share),
                  onTap: _busy ? null : () => _go(m),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}

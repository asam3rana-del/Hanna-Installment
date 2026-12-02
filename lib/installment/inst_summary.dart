import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../db/app_database.dart';
import '../services/session.dart';
import '../services/whatsapp_sender.dart' show loadShopHeader;
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_plan_math.dart';
import 'inst_plan_repository.dart';
import 'inst_purchase_repository.dart';
import 'inst_ui.dart';

// Rozana / mahana khulasa: ek din (ya mahine) mein kitne naye plan, kitni naqd sale, kitni wasooli (advance / qist /
// fine / purana baqaya; naqd aur bank alag), kitni chhoot, kharche, khareedari, supplier ko adaigi aur munafa.
// Mahine mein din war tafseel. WhatsApp / copy ke liye saada text. Sab is device ke DB se (koi cloud read nahi).

// ================================================================== pure (test/summary_test.dart)

typedef SumPlan = ({int at, double total, String status});
typedef SumPay = ({int at, String kind, String method, double amount, double fine});
typedef SumReceipt = ({int at, String method, double amount});
/// Naqd sale: [at] ko becha; [returnedAt] (0 = nahi) ko [refund] wapas diya.
typedef SumSale = ({int at, double price, int returnedAt, double refund});
typedef SumExpense = ({int at, double amount});

class PeriodSummary {
  final int from;
  final int to;
  final int newPlans;
  final double newPlansValue;
  final double advance;
  final double installments;
  final double fines;
  final double discounts;
  final double oldBalance;
  final int cashSalesCount;
  final double cashSales;
  final double inCash;
  final double inBank;
  final double expenses;

  /// Naqd sale ki wapsi par customer ko diya (wapsi ke din).
  final double refunds;
  final int purchaseBills;
  final double purchaseTotal;
  final double supplierPaid;
  final double grossProfit;
  final double netProfit;
  const PeriodSummary({
    required this.from,
    required this.to,
    this.newPlans = 0,
    this.newPlansValue = 0,
    this.advance = 0,
    this.installments = 0,
    this.fines = 0,
    this.discounts = 0,
    this.oldBalance = 0,
    this.cashSalesCount = 0,
    this.cashSales = 0,
    this.inCash = 0,
    this.inBank = 0,
    this.expenses = 0,
    this.refunds = 0,
    this.purchaseBills = 0,
    this.purchaseTotal = 0,
    this.supplierPaid = 0,
    this.grossProfit = 0,
    this.netProfit = 0,
  });

  /// Kul aamad (dukaan mein aaya paisa): advance + qist + fine + purana baqaya + naqd sale.
  double get moneyIn => _r2(advance + installments + fines + oldBalance + cashSales);

  /// Kul sale (nayi qist plans ki qeemat + naqd sale).
  double get totalSale => _r2(newPlansValue + cashSales);

  /// Kul kharch (kharche + supplier ko adaigi + sale wapsi).
  double get moneyOut => _r2(expenses + supplierPaid + refunds);
}

double _r2(double v) => (v * 100).round() / 100;

bool _in(int at, int from, int to) => at >= from && at < to;

PeriodSummary computeSummary({
  required int from,
  required int to,
  required List<SumPlan> plans,
  required List<SumPay> pays,
  required List<SumReceipt> receipts,
  required List<SumSale> sales,
  required List<SumExpense> expenses,
  int purchaseBills = 0,
  double purchaseTotal = 0,
  double supplierPaid = 0,
  double grossProfit = 0,
  double netProfit = 0,
}) {
  var nP = 0;
  double pv = 0, adv = 0, inst = 0, fine = 0, disc = 0, old = 0, cash = 0, bank = 0, cs = 0, ex = 0, ref = 0;
  var nS = 0;
  for (final p in plans) {
    if (!_in(p.at, from, to) || p.status == planCancelled) continue;
    nP++;
    pv += p.total;
  }
  for (final p in pays) {
    if (!_in(p.at, from, to)) continue;
    fine += p.fine;
    if (p.kind == payDiscount) {
      disc += p.amount;
      continue;
    }
    if (p.kind == payAdvance) {
      adv += p.amount;
    } else {
      inst += p.amount;
    }
    if (p.method == 'cash') {
      cash += p.amount + p.fine;
    } else {
      bank += p.amount + p.fine;
    }
  }
  for (final r in receipts) {
    if (!_in(r.at, from, to)) continue;
    old += r.amount;
    if (r.method == 'cash') {
      cash += r.amount;
    } else {
      bank += r.amount;
    }
  }
  // Sale apne din par hi (baad mein wapsi se purana din nahi badalta); wapsi ka paisa wapsi ke din kharch mein.
  for (final s in sales) {
    if (_in(s.at, from, to)) {
      nS++;
      cs += s.price;
    }
    if (s.returnedAt > 0 && _in(s.returnedAt, from, to)) ref += s.refund;
  }
  for (final e in expenses) {
    if (_in(e.at, from, to)) ex += e.amount;
  }
  return PeriodSummary(
    from: from,
    to: to,
    newPlans: nP,
    newPlansValue: _r2(pv),
    advance: _r2(adv),
    installments: _r2(inst),
    fines: _r2(fine),
    discounts: _r2(disc),
    oldBalance: _r2(old),
    cashSalesCount: nS,
    cashSales: _r2(cs),
    inCash: _r2(cash),
    inBank: _r2(bank),
    expenses: _r2(ex),
    refunds: _r2(ref),
    purchaseBills: purchaseBills,
    purchaseTotal: _r2(purchaseTotal),
    supplierPaid: _r2(supplierPaid),
    grossProfit: _r2(grossProfit),
    netProfit: _r2(netProfit),
  );
}

/// Mahine ki din war tafseel: sirf woh din jin mein kuch hua.
class SummaryDay {
  final int day; // din ka shuru (ms)
  final double moneyIn;
  final double sale;
  final double expenses;
  const SummaryDay(this.day, this.moneyIn, this.sale, this.expenses);
}

List<SummaryDay> dayBreakdown({
  required int from,
  required int to,
  required List<SumPlan> plans,
  required List<SumPay> pays,
  required List<SumReceipt> receipts,
  required List<SumSale> sales,
  required List<SumExpense> expenses,
}) {
  final out = <SummaryDay>[];
  var d = DateTime.fromMillisecondsSinceEpoch(from);
  d = DateTime(d.year, d.month, d.day);
  while (d.millisecondsSinceEpoch < to) {
    final next = DateTime(d.year, d.month, d.day + 1);
    final s = computeSummary(
        from: d.millisecondsSinceEpoch,
        to: next.millisecondsSinceEpoch,
        plans: plans,
        pays: pays,
        receipts: receipts,
        sales: sales,
        expenses: expenses);
    if (s.moneyIn > 0 || s.totalSale > 0 || s.expenses > 0 || s.refunds > 0) {
      out.add(SummaryDay(d.millisecondsSinceEpoch, s.moneyIn, s.totalSale, _r2(s.expenses + s.refunds)));
    }
    d = next;
  }
  return out;
}

/// WhatsApp / copy ke liye text.
String summaryText(PeriodSummary s, {required String title, required String shop, bool showProfit = true, List<SummaryDay> days = const []}) {
  final f = DateFormat('dd MMM');
  final b = StringBuffer()
    ..writeln('*$shop*')
    ..writeln(title)
    ..writeln('')
    ..writeln('${Loc.t('Sale', 'سیل')}: ${instRs(s.totalSale)}')
    ..writeln('  ${Loc.t('New qist plans', 'نئے قسط پلان')} (${s.newPlans}): ${instRs(s.newPlansValue)}')
    ..writeln('  ${Loc.t('Cash sales', 'نقد سیل')} (${s.cashSalesCount}): ${instRs(s.cashSales)}')
    ..writeln('${Loc.t('Money in', 'کل آمد')}: ${instRs(s.moneyIn)}')
    ..writeln('  ${Loc.t('Advance', 'ایڈوانس')}: ${instRs(s.advance)}')
    ..writeln('  ${Loc.t('Installments', 'قسطیں')}: ${instRs(s.installments)}');
  if (s.fines > 0) b.writeln('  ${Loc.t('Late fee', 'لیٹ فیس')}: ${instRs(s.fines)}');
  if (s.oldBalance > 0) b.writeln('  ${Loc.t('Old balance', 'پرانا بقایا')}: ${instRs(s.oldBalance)}');
  b
    ..writeln('  ${Loc.t('Cash', 'نقد')}: ${instRs(s.inCash)} • ${Loc.t('Bank / online', 'بینک / آن لائن')}: ${instRs(s.inBank)}');
  if (s.discounts > 0) b.writeln('${Loc.t('Discount given', 'رعایت')}: ${instRs(s.discounts)}');
  b
    ..writeln('${Loc.t('Expenses', 'خرچے')}: ${instRs(s.expenses)}${s.refunds > 0 ? ' • ${Loc.t('Sale returns', 'سیل واپسی')}: ${instRs(s.refunds)}' : ''}')
    ..writeln('${Loc.t('Purchases', 'خریداری')} (${s.purchaseBills}): ${instRs(s.purchaseTotal)} • ${Loc.t('Paid to suppliers', 'سپلائر کو ادا')}: ${instRs(s.supplierPaid)}');
  if (showProfit) {
    b
      ..writeln('${Loc.t('Profit (before expenses)', 'منافع (خرچوں سے پہلے)')}: ${instRs(s.grossProfit)}')
      ..writeln('${Loc.t('Net profit', 'خالص منافع')}: ${instRs(s.netProfit)}');
  }
  if (days.isNotEmpty) {
    b
      ..writeln('')
      ..writeln(Loc.t('Day-wise (in / sale / expense)', 'دن وار (آمد / سیل / خرچ)'));
    for (final d in days) {
      b.writeln('${f.format(DateTime.fromMillisecondsSinceEpoch(d.day))}: ${instRs(d.moneyIn)} / ${instRs(d.sale)} / ${instRs(d.expenses)}');
    }
  }
  return b.toString().trim();
}

// ================================================================== repository

class InstSummaryRepository {
  InstSummaryRepository._();
  static final InstSummaryRepository instance = InstSummaryRepository._();

  Future<bool> _has(dynamic db, String table) async =>
      (await db.rawQuery("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", [table]) as List).isNotEmpty;

  double _d(Object? v) => v is num ? v.toDouble() : 0;
  int _i(Object? v) => v is num ? v.toInt() : 0;

  /// [from, to) ka khulasa + (mahine ke liye) din war.
  Future<(PeriodSummary, List<SummaryDay>)> load({required int from, required int to, bool withDays = false}) async {
    final db = await AppDatabase.instance.database;
    final plans = <SumPlan>[
      for (final r in await db.rawQuery('SELECT createdAt, totalPrice, status FROM inst_plans WHERE createdAt >= ? AND createdAt < ?', [from, to]))
        (at: _i(r['createdAt']), total: _d(r['totalPrice']), status: '${r['status'] ?? ''}'),
    ];
    final pays = <SumPay>[
      for (final r in await db.rawQuery('SELECT paidAt, kind, method, amount, fine FROM inst_payments WHERE paidAt >= ? AND paidAt < ?', [from, to]))
        (at: _i(r['paidAt']), kind: '${r['kind'] ?? ''}', method: '${r['method'] ?? 'cash'}', amount: _d(r['amount']), fine: _d(r['fine'])),
    ];
    final receipts = <SumReceipt>[
      if (await _has(db, 'inst_customer_receipts'))
        for (final r in await db.rawQuery('SELECT paidAt, method, amount FROM inst_customer_receipts WHERE paidAt >= ? AND paidAt < ?', [from, to]))
          (at: _i(r['paidAt']), method: '${r['method'] ?? 'cash'}', amount: _d(r['amount'])),
    ];
    final sales = <SumSale>[
      if (await _has(db, 'inst_cash_sales'))
        for (final r in await db.rawQuery(
            'SELECT soldAt, price, returnedAt, refund FROM inst_cash_sales WHERE (soldAt >= ? AND soldAt < ?) OR (returnedAt >= ? AND returnedAt < ?)',
            [from, to, from, to]))
          (at: _i(r['soldAt']), price: _d(r['price']), returnedAt: _i(r['returnedAt']), refund: _d(r['refund'])),
    ];
    final expenses = <SumExpense>[
      for (final r in await db.rawQuery('SELECT createdAt, amount FROM expenses WHERE createdAt >= ? AND createdAt < ?', [from, to]))
        (at: _i(r['createdAt']), amount: _d(r['amount'])),
    ];
    var buy = const PurchaseSummary();
    try {
      buy = await InstPurchaseRepository.instance.summary(from: from, to: to);
    } catch (_) {}
    double gross = 0, net = 0;
    try {
      final pr = await InstPlanRepository.instance.profit(from: from, to: to);
      gross = pr.grossProfit;
      net = pr.netProfit;
    } catch (_) {}
    final s = computeSummary(
      from: from,
      to: to,
      plans: plans,
      pays: pays,
      receipts: receipts,
      sales: sales,
      expenses: expenses,
      purchaseBills: buy.bills,
      purchaseTotal: buy.total,
      supplierPaid: buy.paid,
      grossProfit: gross,
      netProfit: net,
    );
    final days = withDays
        ? dayBreakdown(from: from, to: to, plans: plans, pays: pays, receipts: receipts, sales: sales, expenses: expenses)
        : const <SummaryDay>[];
    return (s, days);
  }
}

// ================================================================== screen

class InstSummaryScreen extends StatefulWidget {
  final bool monthly;
  const InstSummaryScreen({super.key, this.monthly = false});
  @override
  State<InstSummaryScreen> createState() => _InstSummaryScreenState();
}

class _InstSummaryScreenState extends State<InstSummaryScreen> {
  late bool _monthly = widget.monthly;
  DateTime _date = DateTime.now();
  PeriodSummary? _s;
  List<SummaryDay> _days = const [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  (int, int) get _range {
    if (_monthly) {
      return (DateTime(_date.year, _date.month, 1).millisecondsSinceEpoch, DateTime(_date.year, _date.month + 1, 1).millisecondsSinceEpoch);
    }
    return (DateTime(_date.year, _date.month, _date.day).millisecondsSinceEpoch,
        DateTime(_date.year, _date.month, _date.day + 1).millisecondsSinceEpoch);
  }

  String get _title => _monthly
      ? '${Loc.t('Monthly summary', 'ماہانہ خلاصہ')} — ${DateFormat('MMMM yyyy').format(_date)}'
      : '${Loc.t('Daily summary', 'روزانہ خلاصہ')} — ${DateFormat('dd MMM yyyy, EEEE').format(_date)}';

  Future<void> _load() async {
    setState(() => _busy = true);
    final (from, to) = _range;
    try {
      final (s, days) = await InstSummaryRepository.instance.load(from: from, to: to, withDays: _monthly);
      if (mounted) {
        setState(() {
          _s = s;
          _days = days;
        });
      }
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _shift(int n) {
    setState(() => _date = _monthly ? DateTime(_date.year, _date.month + n, 1) : DateTime(_date.year, _date.month, _date.day + n));
    _load();
  }

  Future<void> _pick() async {
    final d = await showDatePicker(context: context, initialDate: _date, firstDate: DateTime(2020), lastDate: DateTime.now().add(const Duration(days: 1)));
    if (d == null) return;
    setState(() => _date = d);
    _load();
  }

  Future<String> _text() async {
    final s = _s;
    if (s == null) return '';
    var shop = '';
    try {
      shop = (await loadShopHeader()).name;
    } catch (_) {}
    return summaryText(s, title: _title, shop: shop.isEmpty ? 'Hanna Installment' : shop, showProfit: Session.isAdminOrManager, days: _days);
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: await _text()));
    if (mounted) instToast(context, Loc.t('Summary copied.', 'خلاصہ کاپی ہو گیا۔'));
  }

  Future<void> _whatsapp() async {
    final t = await _text();
    final ok = await launchUrl(Uri.parse('https://wa.me/?text=${Uri.encodeComponent(t)}'), mode: LaunchMode.externalApplication);
    if (!ok) await _copy();
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final s = _s;
    final mgr = Session.isAdminOrManager;
    Widget line(String a, String b, {Color? c, bool bold = false, bool sub = false}) => Padding(
          padding: EdgeInsets.fromLTRB(sub ? 14 : 0, 3, 0, 3),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(color: sub ? p.textMuted : p.textDark, fontSize: sub ? 13 : 14))),
            Text(b, style: TextStyle(color: c ?? p.textDark, fontWeight: bold ? FontWeight.bold : FontWeight.w600)),
          ]),
        );
    Widget card(String head, List<Widget> kids) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(14),
          decoration: instCard(p),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(head, style: TextStyle(color: p.textMuted, fontWeight: FontWeight.bold, fontSize: 12.5)),
            const SizedBox(height: 4),
            ...kids,
          ]),
        );
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('Daily / Monthly Summary', 'روزانہ / ماہانہ خلاصہ'), Loc.t('Sale, collection, expense, profit', 'سیل، وصولی، خرچ، منافع'),
            actions: [
              IconButton(tooltip: Loc.t('Copy', 'کاپی'), icon: const Icon(Icons.copy_all_outlined, color: Colors.white), onPressed: s == null ? null : _copy),
              IconButton(tooltip: 'WhatsApp', icon: const Icon(Icons.send_outlined, color: Colors.white), onPressed: s == null ? null : _whatsapp),
            ]),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
          child: SegmentedButton<bool>(
            segments: [
              ButtonSegment(value: false, label: Text(Loc.t('Daily', 'روزانہ')), icon: const Icon(Icons.today_outlined)),
              ButtonSegment(value: true, label: Text(Loc.t('Monthly', 'ماہانہ')), icon: const Icon(Icons.calendar_month_outlined)),
            ],
            selected: {_monthly},
            onSelectionChanged: (v) {
              setState(() => _monthly = v.first);
              _load();
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          child: Row(children: [
            IconButton(icon: const Icon(Icons.chevron_left), onPressed: _busy ? null : () => _shift(-1)),
            Expanded(
              child: InkWell(
                onTap: _pick,
                child: Text(_monthly ? DateFormat('MMMM yyyy').format(_date) : DateFormat('dd MMM yyyy, EEEE').format(_date),
                    textAlign: TextAlign.center, style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
              ),
            ),
            IconButton(icon: const Icon(Icons.chevron_right), onPressed: _busy ? null : () => _shift(1)),
          ]),
        ),
        Expanded(
          child: s == null
              ? const SizedBox()
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(padding: const EdgeInsets.fromLTRB(14, 4, 14, 24), children: [
                    card(Loc.t('SALE', 'سیل'), [
                      line(Loc.t('Total sale', 'کل سیل'), instRs(s.totalSale), bold: true),
                      line('${Loc.t('New qist plans', 'نئے قسط پلان')} (${s.newPlans})', instRs(s.newPlansValue), sub: true),
                      line('${Loc.t('Cash sales', 'نقد سیل')} (${s.cashSalesCount})', instRs(s.cashSales), sub: true),
                    ]),
                    card(Loc.t('MONEY IN', 'آمد'), [
                      line(Loc.t('Total money in', 'کل آمد'), instRs(s.moneyIn), c: p.teal, bold: true),
                      line(Loc.t('Advance', 'ایڈوانس'), instRs(s.advance), sub: true),
                      line(Loc.t('Installments', 'قسطیں'), instRs(s.installments), sub: true),
                      if (s.fines > 0) line(Loc.t('Late fee', 'لیٹ فیس'), instRs(s.fines), sub: true),
                      if (s.oldBalance > 0) line(Loc.t('Old balance', 'پرانا بقایا'), instRs(s.oldBalance), sub: true),
                      if (s.cashSales > 0) line(Loc.t('Cash sales', 'نقد سیل'), instRs(s.cashSales), sub: true),
                      const Divider(),
                      line(Loc.t('In cash (qist / advance / old)', 'نقد میں (قسط / ایڈوانس / پرانا)'), instRs(s.inCash), sub: true),
                      line(Loc.t('In bank / online', 'بینک / آن لائن'), instRs(s.inBank), sub: true),
                      if (s.discounts > 0) line(Loc.t('Discount given', 'رعایت دی'), instRs(s.discounts), c: p.orange),
                    ]),
                    card(Loc.t('MONEY OUT', 'خرچ'), [
                      line(Loc.t('Expenses', 'خرچے'), instRs(s.expenses), c: s.expenses > 0 ? p.red : null),
                      if (s.refunds > 0) line(Loc.t('Cash sale returns (refund)', 'نقد سیل واپسی (رقم واپس)'), instRs(s.refunds), c: p.red),
                      line('${Loc.t('Purchases', 'خریداری')} (${s.purchaseBills})', instRs(s.purchaseTotal)),
                      line(Loc.t('Paid to suppliers', 'سپلائر کو ادا'), instRs(s.supplierPaid)),
                    ]),
                    if (mgr)
                      card(Loc.t('PROFIT', 'منافع'), [
                        line(Loc.t('Profit before expenses', 'منافع (خرچوں سے پہلے)'), instRs(s.grossProfit)),
                        line(Loc.t('Net profit', 'خالص منافع'), instRs(s.netProfit), c: s.netProfit >= 0 ? p.teal : p.red, bold: true),
                        Text(
                            Loc.t('Profit = share of profit in installments received + cash sale profit + late fee.',
                                'منافع = وصول قسطوں میں منافع کا حصہ + نقد سیل کا منافع + لیٹ فیس۔'),
                            style: TextStyle(color: p.textMuted, fontSize: 11)),
                      ]),
                    if (_monthly && _days.isNotEmpty)
                      card(Loc.t('DAY-WISE', 'دن وار'), [
                        Row(children: [
                          Expanded(flex: 3, child: Text(Loc.t('Date', 'تاریخ'), style: TextStyle(color: p.textMuted, fontSize: 12))),
                          Expanded(flex: 3, child: Text(Loc.t('In', 'آمد'), textAlign: TextAlign.end, style: TextStyle(color: p.textMuted, fontSize: 12))),
                          Expanded(flex: 3, child: Text(Loc.t('Sale', 'سیل'), textAlign: TextAlign.end, style: TextStyle(color: p.textMuted, fontSize: 12))),
                          Expanded(flex: 3, child: Text(Loc.t('Expense', 'خرچ'), textAlign: TextAlign.end, style: TextStyle(color: p.textMuted, fontSize: 12))),
                        ]),
                        for (final d in _days)
                          InkWell(
                            onTap: () {
                              setState(() {
                                _monthly = false;
                                _date = DateTime.fromMillisecondsSinceEpoch(d.day);
                              });
                              _load();
                            },
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              child: Row(children: [
                                Expanded(flex: 3, child: Text(DateFormat('dd MMM').format(DateTime.fromMillisecondsSinceEpoch(d.day)), style: TextStyle(color: p.textDark))),
                                Expanded(flex: 3, child: Text(instRs(d.moneyIn), textAlign: TextAlign.end, style: TextStyle(color: p.teal))),
                                Expanded(flex: 3, child: Text(instRs(d.sale), textAlign: TextAlign.end, style: TextStyle(color: p.textDark))),
                                Expanded(flex: 3, child: Text(instRs(d.expenses), textAlign: TextAlign.end, style: TextStyle(color: d.expenses > 0 ? p.red : p.textMuted))),
                              ]),
                            ),
                          ),
                      ]),
                  ]),
                ),
        ),
      ]),
    );
  }
}

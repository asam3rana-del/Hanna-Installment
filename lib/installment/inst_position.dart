import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../db/app_database.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_models.dart' show itemInStock;
import 'inst_plan_repository.dart';
import 'inst_purchase_repository.dart';
import 'inst_ui.dart';

// Ek page ka hisaab (dukaan ki asal halat, aaj): maal (khareed par) + logon se lena + cash + bank − suppliers ko
// dena = dukaan ki qeemat. Har mahine yahi number milane se pata chalta hai ke kahin hisaab toot to nahi raha.

class BusinessPosition {
  final double stock;
  final int stockPieces;
  final double receivable;
  final double cash;
  final double bank;
  final double payable;
  const BusinessPosition({
    this.stock = 0,
    this.stockPieces = 0,
    this.receivable = 0,
    this.cash = 0,
    this.bank = 0,
    this.payable = 0,
  });

  /// Dukaan ki qeemat (jo hai − jo dena hai).
  double get worth => stock + receivable + cash + bank - payable;
}

class InstPositionRepository {
  InstPositionRepository._();
  static final instance = InstPositionRepository._();

  Future<BusinessPosition> load() async {
    final db = await AppDatabase.instance.database;
    final st = (await db.rawQuery(
            'SELECT COUNT(*) AS n, COALESCE(SUM(costPrice), 0) AS v FROM inst_items WHERE status = ?', [itemInStock]))
        .first;
    final money = await db.rawQuery('''
      SELECT CASE WHEN LOWER(method) = 'bank' THEN 'bank' ELSE 'cash' END AS m,
             COALESCE(SUM(CASE WHEN type = 'IN' THEN amount ELSE -amount END), 0) AS v
      FROM cash_transactions GROUP BY m''');
    double cash = 0, bank = 0;
    for (final r in money) {
      final v = ((r['v'] as num?) ?? 0).toDouble();
      if (r['m'] == 'bank') {
        bank = v;
      } else {
        cash = v;
      }
    }
    final stats = await InstPlanRepository.instance.collectionStats();
    var payable = 0.0;
    for (final s in await InstPurchaseRepository.instance.suppliers()) {
      payable += s.balance;
    }
    return BusinessPosition(
      stock: ((st['v'] as num?) ?? 0).toDouble(),
      stockPieces: ((st['n'] as num?) ?? 0).toInt(),
      receivable: stats.receivable,
      cash: cash,
      bank: bank,
      payable: payable,
    );
  }
}

class InstPositionScreen extends StatefulWidget {
  const InstPositionScreen({super.key});
  @override
  State<InstPositionScreen> createState() => _InstPositionScreenState();
}

class _InstPositionScreenState extends State<InstPositionScreen> {
  BusinessPosition? _p;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await InstPositionRepository.instance.load();
      if (mounted) setState(() => _p = r);
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final b = _p;
    Widget row(String label, double v, {String sub = '', bool minus = false, bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(label, style: TextStyle(color: p.textDark, fontWeight: strong ? FontWeight.bold : FontWeight.w500, fontSize: strong ? 16 : 14)),
                if (sub.isNotEmpty) Text(sub, style: TextStyle(color: p.textMuted, fontSize: 12)),
              ]),
            ),
            Text('${minus ? '− ' : ''}${instRs(v)}',
                style: TextStyle(
                    color: strong ? (v < 0 ? p.red : p.teal) : (minus ? p.red : p.textDark),
                    fontWeight: strong ? FontWeight.bold : FontWeight.w600,
                    fontSize: strong ? 18 : 14)),
          ]),
        );
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('Business Position', 'دکان کی حالت'),
            Loc.t('Today: ${DateFormat('dd MMM yyyy').format(DateTime.now())}', 'آج: ${DateFormat('dd MMM yyyy').format(DateTime.now())}'),
            actions: [IconButton(icon: const Icon(Icons.refresh, color: Colors.white), onPressed: _load)]),
        Expanded(
          child: b == null
              ? const Center(child: CircularProgressIndicator())
              : ListView(padding: const EdgeInsets.all(14), children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: instCard(p),
                    child: Column(children: [
                      row(Loc.t('Stock (at purchase cost)', 'اسٹاک (خرید قیمت پر)'), b.stock,
                          sub: Loc.t('${b.stockPieces} pieces in stock', '${b.stockPieces} پیس اسٹاک میں')),
                      row(Loc.t('To receive from customers', 'کسٹمرز سے لینا'), b.receivable,
                          sub: Loc.t('Remaining on running plans + old dues', 'چلتے پلانوں کا باقی + پرانا باقی')),
                      row(Loc.t('Cash (cash book)', 'کیش (کیش بک)'), b.cash),
                      row(Loc.t('Bank', 'بینک'), b.bank),
                      row(Loc.t('To pay suppliers', 'سپلائرز کو دینا'), b.payable, minus: true),
                      const Divider(),
                      row(Loc.t('Shop value', 'دکان کی قیمت'), b.worth, strong: true),
                    ]),
                  ),
                  const SizedBox(height: 12),
                  Text(
                      Loc.t(
                          'Check every month: if Shop value moves without profit, capital or withdrawals explaining it, something is missing. '
                              'Cash shows only what is recorded in the cash book — count the drawer and compare in Cash Register.',
                          'ہر مہینے دیکھیں: اگر دکان کی قیمت منافع، سرمائے یا نکالی گئی رقم کے بغیر بدلے تو کہیں اندراج رہ گیا ہے۔ '
                              'کیش وہی ہے جو کیش بک میں لکھا ہے — دراز گن کر کیش رجسٹر میں ملائیں۔'),
                      style: TextStyle(color: p.textMuted, fontSize: 12.5)),
                ]),
        ),
      ]),
    );
  }
}

import 'package:flutter/material.dart';

import '../db/app_database.dart';
import '../services/session.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_period_lock.dart';
import 'inst_plans_screen.dart' show InstPlanDetailScreen;
import 'inst_sync.dart';
import 'inst_ui.dart';

// Qeemat Jaanch: woh qist plan / naqd sale jin ki KHAREED bechne ki qeemat se zyada likhi hai (nuqsan). Aksar
// ghalti hoti hai: khareed mein extra zero, ya IMEI / serial khareed wale khane mein. Yahi munafa ko minus
// (kabhi crore mein) le jata hai. Yahan se dekh kar khareed theek ki ja sakti hai (Admin; audit mein).

class PriceIssue {
  final String kind; // 'plan' | 'cash'
  final int id;
  final int itemId;
  final String no;
  final String who;
  final String item;
  final double price;
  final double cost;
  final int at;
  const PriceIssue(
      {required this.kind,
      required this.id,
      required this.itemId,
      required this.no,
      required this.who,
      required this.item,
      required this.price,
      required this.cost,
      required this.at});
  double get loss => cost - price;
}

class InstPriceCheckRepository {
  InstPriceCheckRepository._();
  static final instance = InstPriceCheckRepository._();

  Future<List<PriceIssue>> issues() async {
    final db = await AppDatabase.instance.database;
    final out = <PriceIssue>[];
    String title(Map<String, Object?> r) => ['${r['brand'] ?? ''}', '${r['model'] ?? ''}'].where((x) => x.trim().isNotEmpty).join(' ');
    double d(Object? v) => ((v as num?) ?? 0).toDouble();
    for (final r in await db.rawQuery('''
        SELECT p.id, p.itemId, p.planNo, p.totalPrice, p.costPrice, p.createdAt, c.name AS who, i.brand AS brand, i.model AS model
        FROM inst_plans p LEFT JOIN customers c ON c.id = p.customerId LEFT JOIN inst_items i ON i.id = p.itemId
        WHERE p.costPrice > p.totalPrice AND p.totalPrice > 0''')) {
      out.add(PriceIssue(
          kind: 'plan',
          id: (r['id'] as num).toInt(),
          itemId: ((r['itemId'] as num?) ?? 0).toInt(),
          no: '${r['planNo'] ?? ''}',
          who: '${r['who'] ?? ''}',
          item: title(r),
          price: d(r['totalPrice']),
          cost: d(r['costPrice']),
          at: ((r['createdAt'] as num?) ?? 0).toInt()));
    }
    for (final r in await db.rawQuery('''
        SELECT s.id, s.itemId, s.saleNo, s.price, s.costPrice, s.soldAt, s.customerName AS who, i.brand AS brand, i.model AS model
        FROM inst_cash_sales s LEFT JOIN inst_items i ON i.id = s.itemId
        WHERE s.costPrice > s.price AND s.price > 0''')) {
      out.add(PriceIssue(
          kind: 'cash',
          id: (r['id'] as num).toInt(),
          itemId: ((r['itemId'] as num?) ?? 0).toInt(),
          no: '${r['saleNo'] ?? ''}',
          who: '${r['who'] ?? ''}',
          item: title(r),
          price: d(r['price']),
          cost: d(r['costPrice']),
          at: ((r['soldAt'] as num?) ?? 0).toInt()));
    }
    out.sort((a, b) => b.loss.compareTo(a.loss));
    return out;
  }

  /// Khareed theek karo: plan / sale ki khareed + us piece ki khareed. Plan ki munafa history saaf (purani
  /// ghalat khareed se jami hui rate bhi ghalat thi). Sirf Admin; band mahina ho to ruk jata hai; audit.
  Future<void> fixCost(PriceIssue x, double newCost) async {
    if (!Session.isAdmin) throw ArgumentError('Sirf Admin khareed theek kar sakta hai.');
    if (!newCost.isFinite || newCost < 0) throw ArgumentError('Sahi khareed likhein.');
    await InstPeriodLock.check(x.at);
    final db = await AppDatabase.instance.database;
    final now = DateTime.now().millisecondsSinceEpoch;
    await db.transaction((txn) async {
      if (x.kind == 'plan') {
        await txn.update('inst_plans', {'costPrice': newCost, 'profitHistory': '', 'updatedAt': now}, where: 'id = ?', whereArgs: [x.id]);
        await InstSync.enqueuePlan(txn, x.id);
      } else {
        await txn.update('inst_cash_sales', {'costPrice': newCost, 'updatedAt': now}, where: 'id = ?', whereArgs: [x.id]);
        await InstSync.enqueueCashSale(txn, x.id);
      }
      if (x.itemId > 0) {
        await txn.update('inst_items', {'costPrice': newCost, 'updatedAt': now}, where: 'id = ?', whereArgs: [x.itemId]);
        await InstSync.enqueueItem(txn, x.itemId);
      }
      await txn.insert('audit', {
        'username': Session.username ?? 'unknown',
        'action': 'inst_cost_fixed',
        'reference': x.no,
        'details': 'Khareed ${x.cost.round()} -> ${newCost.round()} (${x.kind}, qeemat ${x.price.round()})',
        'createdAt': now,
      });
    });
  }
}

class InstPriceCheckScreen extends StatefulWidget {
  const InstPriceCheckScreen({super.key});
  @override
  State<InstPriceCheckScreen> createState() => _InstPriceCheckScreenState();
}

class _InstPriceCheckScreenState extends State<InstPriceCheckScreen> {
  List<PriceIssue>? _list;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final l = await InstPriceCheckRepository.instance.issues();
      if (mounted) setState(() => _list = l);
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    }
  }

  Future<void> _fix(PriceIssue x) async {
    final c = TextEditingController();
    final v = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Loc.t('Correct purchase cost', 'خرید قیمت ٹھیک کریں')),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${x.item}\n${Loc.t('Sale price', 'بیچنے کی قیمت')}: ${instRs(x.price)}\n${Loc.t('Written cost', 'لکھی ہوئی خرید')}: ${instRs(x.cost)}'),
          const SizedBox(height: 10),
          TextField(
              controller: c,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: Loc.t('Correct cost (Rs)', 'صحیح خرید (روپے)'))),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(Loc.t('Cancel', 'منسوخ'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, instParse(c.text)), child: Text(Loc.t('Save', 'محفوظ'))),
        ],
      ),
    );
    if (v == null) return;
    try {
      await InstPriceCheckRepository.instance.fixCost(x, v);
      if (mounted) instToast(context, Loc.t('Cost corrected. Profit recalculated.', 'خرید ٹھیک ہو گئی۔ منافع دوبارہ حساب ہوا۔'));
      await _load();
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final l = _list;
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('Price Check', 'قیمت جانچ'),
            Loc.t('Sold below purchase cost — often a typing mistake', 'خرید سے کم پر بکا — اکثر لکھنے کی غلطی')),
        Expanded(
          child: l == null
              ? const Center(child: CircularProgressIndicator())
              : l.isEmpty
                  ? Center(
                      child: Text(Loc.t('All prices look fine.', 'سب قیمتیں ٹھیک لگ رہی ہیں۔'), style: TextStyle(color: p.textMuted)))
                  : ListView(padding: const EdgeInsets.all(14), children: [
                      for (final x in l)
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: instCard(p),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(
                                child: Text('${x.no} — ${x.who}', style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold)),
                              ),
                              Text('${Loc.t('Loss', 'نقصان')} ${instRs(x.loss)}',
                                  style: TextStyle(color: p.red, fontWeight: FontWeight.bold)),
                            ]),
                            const SizedBox(height: 4),
                            Text(x.item, style: TextStyle(color: p.textMuted)),
                            Text(
                                '${x.kind == 'plan' ? Loc.t('Qist total', 'قسط کل') : Loc.t('Cash price', 'نقد قیمت')}: ${instRs(x.price)}  •  '
                                '${Loc.t('Cost', 'خرید')}: ${instRs(x.cost)}',
                                style: TextStyle(color: p.textDark, fontSize: 13)),
                            const SizedBox(height: 8),
                            Row(children: [
                              if (x.kind == 'plan')
                                TextButton.icon(
                                    onPressed: () => Navigator.of(context)
                                        .push(MaterialPageRoute(builder: (_) => InstPlanDetailScreen(planId: x.id))),
                                    icon: const Icon(Icons.open_in_new, size: 18),
                                    label: Text(Loc.t('Open plan', 'پلان کھولیں'))),
                              const Spacer(),
                              if (Session.isAdmin)
                                FilledButton.icon(
                                    onPressed: () => _fix(x),
                                    icon: const Icon(Icons.edit_outlined, size: 18),
                                    label: Text(Loc.t('Fix cost', 'خرید ٹھیک کریں'))),
                            ]),
                          ]),
                        ),
                    ]),
        ),
      ]),
    );
  }
}

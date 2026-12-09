import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../db/app_database.dart';
import '../services/session.dart';
import '../sync/sync_queue_helper.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_period_lock.dart';
import 'inst_plan_math.dart';
import 'inst_sync.dart';
import 'inst_ui.dart';

// Purana data theek karna: app shuru karte waqt purane customers ke plan jis din daale gaye (maslan 29–30 Nov),
// report mein us din ki SALE, WASOOLI aur MUNAFA ban gaye — asal mein wo mahinon pehle ke the. Ye tool aise plan ko
// "purana" mark karta hai:
//   • plan ki tareekh  -> asal sale ki tareekh (andaza: pehli qist se 1 mahina pehle; badli ja sakti hai)
//   • advance (aur chahein to usi din likhi qisten) -> usi purani tareekh par
//   • un ki cash book entries hat jati hain (wo paisa us din dukaan mein nahi aaya tha)
// Customer ka baqi / qisten bilkul nahi badalte. Sirf Admin; band mahina ho to ruk jata hai; audit.

/// Pure: pehli qist se ek mahina pehle (mahine ka aakhri din sambhal kar).
int instGuessSaleDate(int firstDue) {
  final f = DateTime.fromMillisecondsSinceEpoch(firstDue);
  final prev = DateTime(f.year, f.month - 1, 1);
  final last = DateTime(prev.year, prev.month + 1, 0).day;
  return DateTime(prev.year, prev.month, f.day > last ? last : f.day).millisecondsSinceEpoch;
}

class OldPlanRow {
  final int id;
  final String planNo;
  final String customer;
  final int createdAt;
  final int firstDue;
  final double advance;
  final double sameDayQist;
  int saleDate;
  bool selected = true;
  OldPlanRow({
    required this.id,
    required this.planNo,
    required this.customer,
    required this.createdAt,
    required this.firstDue,
    required this.advance,
    required this.sameDayQist,
  }) : saleDate = instGuessSaleDate(firstDue);
}

class InstOldDataRepository {
  InstOldDataRepository._();
  static final instance = InstOldDataRepository._();

  /// Jin dinon zyada plan bane (5+): (din ki shuruaat, ginti), sab se zyada pehle.
  Future<List<(int, int)>> busyDays() async {
    final db = await AppDatabase.instance.database;
    final rows = await db.rawQuery('SELECT createdAt FROM inst_plans');
    final c = <int, int>{};
    for (final r in rows) {
      final d = dayStart(DateTime.fromMillisecondsSinceEpoch(((r['createdAt'] as num?) ?? 0).toInt()));
      c[d] = (c[d] ?? 0) + 1;
    }
    final l = [for (final e in c.entries) if (e.value >= 5) (e.key, e.value)]..sort((a, b) => b.$2.compareTo(a.$2));
    return l;
  }

  Future<List<OldPlanRow>> plansOn(int day) async {
    final db = await AppDatabase.instance.database;
    final end = DateTime.fromMillisecondsSinceEpoch(day).add(const Duration(days: 1)).millisecondsSinceEpoch;
    final rows = await db.rawQuery('''
      SELECT p.id, p.planNo, p.createdAt, p.firstDueDate, c.name AS who,
        (SELECT COALESCE(SUM(amount), 0) FROM inst_payments x WHERE x.planId = p.id AND x.kind = '$payAdvance') AS adv,
        (SELECT COALESCE(SUM(amount), 0) FROM inst_payments x WHERE x.planId = p.id AND x.kind = '$payInstallment'
           AND x.paidAt >= ? AND x.paidAt < ?) AS same
      FROM inst_plans p LEFT JOIN customers c ON c.id = p.customerId
      WHERE p.createdAt >= ? AND p.createdAt < ? ORDER BY p.createdAt''', [day, end, day, end]);
    double d(Object? v) => ((v as num?) ?? 0).toDouble();
    return [
      for (final r in rows)
        OldPlanRow(
          id: (r['id'] as num).toInt(),
          planNo: '${r['planNo'] ?? ''}',
          customer: '${r['who'] ?? ''}',
          createdAt: ((r['createdAt'] as num?) ?? 0).toInt(),
          firstDue: ((r['firstDueDate'] as num?) ?? 0).toInt(),
          advance: d(r['adv']),
          sameDayQist: d(r['same']),
        ),
    ];
  }

  Future<void> _deleteCash(DatabaseExecutor txn, int planId, int payId, int? cashTxId) async {
    await SyncQueueHelper.deleteCashTransactionsByReference(txn, 'inst-pay:$planId-$payId');
    if (cashTxId == null) return;
    final rows = await txn.query('cash_transactions', where: 'id = ?', whereArgs: [cashTxId], limit: 1);
    if (rows.isEmpty) return;
    final row = Map<String, Object?>.from(rows.first);
    if (!(row['reference'] as String? ?? '').startsWith('inst-pay:')) return;
    await txn.delete('cash_transactions', where: 'id = ?', whereArgs: [cashTxId]);
    await SyncQueueHelper.enqueueDelete(txn, 'cash_transaction', SyncQueueHelper.cashTransactionEntityId(row));
  }

  /// Ek plan "purana": tareekh + advance (+ usi din ki qisten) purani tareekh par, cash entries hatao.
  Future<void> markOld(OldPlanRow r, {required bool sameDayToo}) async {
    if (!Session.isAdmin) throw ArgumentError('Sirf Admin purana data theek kar sakta hai.');
    if (r.saleDate >= r.createdAt) throw ArgumentError('${r.planNo}: purani tareekh, darj karne ke din se pehle honi chahiye.');
    await InstPeriodLock.check(r.createdAt);
    await InstPeriodLock.check(r.saleDate);
    final db = await AppDatabase.instance.database;
    final dayEnd = DateTime.fromMillisecondsSinceEpoch(dayStart(DateTime.fromMillisecondsSinceEpoch(r.createdAt)))
        .add(const Duration(days: 1))
        .millisecondsSinceEpoch;
    final day0 = dayStart(DateTime.fromMillisecondsSinceEpoch(r.createdAt));
    await db.transaction((txn) async {
      final pays = await txn.rawQuery(
          "SELECT id, kind, paidAt, cashTxId FROM inst_payments WHERE planId = ? AND (kind = '$payAdvance'"
          "${sameDayToo ? " OR (kind = '$payInstallment' AND paidAt >= ? AND paidAt < ?)" : ''})",
          [r.id, if (sameDayToo) day0, if (sameDayToo) dayEnd]);
      var moved = 0.0;
      for (final p in pays) {
        final id = (p['id'] as num).toInt();
        await _deleteCash(txn, r.id, id, (p['cashTxId'] as num?)?.toInt());
        await txn.update('inst_payments', {'paidAt': r.saleDate, 'cashTxId': null}, where: 'id = ?', whereArgs: [id]);
        await InstSync.enqueuePayment(txn, id);
        moved += 1;
      }
      await txn.update('inst_plans', {'createdAt': r.saleDate, 'updatedAt': DateTime.now().millisecondsSinceEpoch},
          where: 'id = ?', whereArgs: [r.id]);
      await InstSync.enqueuePlan(txn, r.id);
      await txn.insert('audit', {
        'username': Session.username ?? 'unknown',
        'action': 'inst_plan_marked_old',
        'reference': r.planNo,
        'details': 'Tareekh ${DateFormat('dd/MM/yyyy').format(DateTime.fromMillisecondsSinceEpoch(r.createdAt))} -> '
            '${DateFormat('dd/MM/yyyy').format(DateTime.fromMillisecondsSinceEpoch(r.saleDate))}; '
            '${moved.toInt()} wasooli purani, cash entries hatin',
        'createdAt': DateTime.now().millisecondsSinceEpoch,
      });
    });
  }
}

class InstOldDataFixScreen extends StatefulWidget {
  const InstOldDataFixScreen({super.key});
  @override
  State<InstOldDataFixScreen> createState() => _InstOldDataFixScreenState();
}

class _InstOldDataFixScreenState extends State<InstOldDataFixScreen> {
  final _repo = InstOldDataRepository.instance;
  List<(int, int)> _days = const [];
  int? _day;
  List<OldPlanRow> _rows = const [];
  bool _sameDay = false;
  bool _busy = false;
  final _f = DateFormat('dd MMM yyyy');

  @override
  void initState() {
    super.initState();
    _loadDays();
  }

  Future<void> _loadDays() async {
    final d = await _repo.busyDays();
    if (mounted) setState(() => _days = d);
  }

  Future<void> _pickDay(int day) async {
    setState(() {
      _day = day;
      _busy = true;
    });
    final r = await _repo.plansOn(day);
    if (mounted) {
      setState(() {
        _rows = r;
        _busy = false;
      });
    }
  }

  Future<void> _editDate(OldPlanRow r) async {
    final d = await showDatePicker(
      context: context,
      initialDate: DateTime.fromMillisecondsSinceEpoch(r.saleDate),
      firstDate: DateTime(2015),
      lastDate: DateTime.fromMillisecondsSinceEpoch(r.createdAt),
    );
    if (d != null) setState(() => r.saleDate = dayStart(d));
  }

  Future<void> _apply() async {
    final sel = _rows.where((r) => r.selected).toList();
    if (sel.isEmpty) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Loc.t('Mark ${sel.length} plans as old?', '${sel.length} پلان پرانے کریں؟')),
        content: Text(Loc.t(
            'Sale date and advance${_sameDay ? ' + same-day installments' : ''} move to the old date. Their cash book entries are removed. Balances do not change.',
            'سیل کی تاریخ اور ایڈوانس${_sameDay ? ' + اسی دن کی قسطیں' : ''} پرانی تاریخ پر چلے جائیں گے۔ ان کی کیش بک انٹری ہٹ جائے گی۔ باقی نہیں بدلے گا۔')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Cancel', 'منسوخ'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Mark old', 'پرانے کریں'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() => _busy = true);
    var done = 0;
    String? err;
    for (final r in sel) {
      try {
        await _repo.markOld(r, sameDayToo: _sameDay);
        done++;
      } catch (e) {
        err ??= instErr(e);
      }
    }
    if (!mounted) return;
    instToast(context, err == null ? Loc.t('$done plans fixed.', '$done پلان ٹھیک ہو گئے۔') : '$done ✓ — $err');
    await _loadDays();
    if (_day != null) await _pickDay(_day!);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final selCount = _rows.where((r) => r.selected).length;
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('Fix Old Data', 'پرانا ڈیٹا ٹھیک کریں'),
            Loc.t('Old customers entered on one day', 'ایک دن میں ڈالے گئے پرانے کسٹمر')),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: !Session.isAdmin
              ? Center(child: Text(Loc.t('Admin only.', 'صرف ایڈمن۔'), style: TextStyle(color: p.textMuted)))
              : ListView(padding: const EdgeInsets.all(14), children: [
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: instCard(p),
                    child: Text(
                        Loc.t(
                            'When old customers were typed in on one day, that day shows their whole sale, advance and profit. Pick that day, check the old sale dates (guess: one month before first installment) and mark them old. Customer balances do not change.',
                            'جب پرانے کسٹمر ایک دن میں ڈالے گئے تو اس دن ان کی پوری سیل، ایڈوانس اور منافع آ گیا۔ وہ دن چنیں، پرانی سیل کی تاریخ دیکھیں (اندازہ: پہلی قسط سے ایک مہینہ پہلے) اور پرانے کر دیں۔ کسٹمر کا باقی نہیں بدلتا۔'),
                        style: TextStyle(color: p.textMuted, fontSize: 12.5)),
                  ),
                  const SizedBox(height: 10),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    for (final (d, n) in _days)
                      ChoiceChip(
                        selected: _day == d,
                        label: Text('${_f.format(DateTime.fromMillisecondsSinceEpoch(d))} · $n'),
                        onSelected: (_) => _pickDay(d),
                      ),
                    if (_days.isEmpty) Text(Loc.t('No day with 5+ plans.', 'کسی دن 5+ پلان نہیں بنے۔'), style: TextStyle(color: p.textMuted)),
                  ]),
                  if (_rows.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    SwitchListTile(
                      value: _sameDay,
                      onChanged: (v) => setState(() => _sameDay = v),
                      title: Text(Loc.t('Installments typed that day are also old', 'اس دن لکھی قسطیں بھی پرانی ہیں')),
                      subtitle: Text(Loc.t('Turn on only if you entered past installments that day', 'صرف تب جب اس دن پچھلی قسطیں لکھی تھیں')),
                    ),
                    for (final r in _rows)
                      Card(
                        child: CheckboxListTile(
                          value: r.selected,
                          onChanged: (v) => setState(() => r.selected = v ?? false),
                          title: Text('${r.planNo} — ${r.customer}'),
                          subtitle: Text(
                              '${Loc.t('Advance', 'ایڈوانس')} ${instRs(r.advance)}'
                              '${r.sameDayQist > 0 ? ' · ${Loc.t('same-day qist', 'اسی دن قسط')} ${instRs(r.sameDayQist)}' : ''}\n'
                              '${Loc.t('Old sale date', 'پرانی سیل تاریخ')}: ${_f.format(DateTime.fromMillisecondsSinceEpoch(r.saleDate))}'),
                          secondary: IconButton(
                              tooltip: Loc.t('Change date', 'تاریخ بدلیں'),
                              icon: const Icon(Icons.edit_calendar_outlined),
                              onPressed: () => _editDate(r)),
                        ),
                      ),
                    const SizedBox(height: 10),
                    instPrimaryButton(p, Loc.t('Mark $selCount as old', '$selCount پرانے کریں'), _busy || selCount == 0 ? null : _apply,
                        icon: Icons.history),
                  ],
                ]),
        ),
      ]),
    );
  }
}

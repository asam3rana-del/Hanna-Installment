import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/app_database.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_plans_screen.dart' show InstPlanDetailScreen;
import 'inst_ui.dart';

// Dohri wasooli ki jaanch (offline bhi): do mukhtalif device / do mukhtalif staff ne ek hi plan ki ek jaisi qist
// thore waqt ke andar le li (net band tha, dono ko pata nahi chala). Sab is device ke DB se — koi cloud read nahi.
// Manager jora dekh kar ghalat wali payment plan mein se delete kare, ya "Dono sahi" daba kar chhupa de.

// ================================================================== pure (test/duplicate_check_test.dart)

typedef DupPay = ({int id, int planId, double amount, int paidAt, String receivedBy, String serverId});

class DupPair {
  final DupPay a;
  final DupPay b;
  final bool otherDevice;
  final bool otherStaff;
  const DupPair(this.a, this.b, {required this.otherDevice, required this.otherStaff});

  /// "Dono sahi" yaad rakhne ki chaabi (tarteeb se be-niyaz).
  String get key {
    String k(DupPay p) => p.serverId.isNotEmpty ? p.serverId : 'local:${p.id}';
    final x = [k(a), k(b)]..sort();
    return x.join('|');
  }
}

/// `inst_payment:<TAG>-<id>` → TAG (kis device ne banaya). Na ho to ''.
String paymentOrigin(String serverId) {
  final i = serverId.indexOf(':');
  if (i < 0) return '';
  final rest = serverId.substring(i + 1);
  final j = rest.lastIndexOf('-');
  return j <= 0 ? '' : rest.substring(0, j);
}

const dupWindowMs = 12 * 60 * 60 * 1000;

/// Ek plan, ek jaisi raqam, [windowMs] ke andar, aur device ya staff mukhtalif → shak wala jora.
/// (Ek hi device + ek hi staff ki foran dohri entry pehle hi receive dialog rok deta hai.)
List<DupPair> findSuspectDuplicates(List<DupPay> pays, {int windowMs = dupWindowMs, Set<String> dismissed = const {}}) {
  final byPlan = <int, List<DupPay>>{};
  for (final p in pays) {
    if (p.amount <= 0) continue;
    byPlan.putIfAbsent(p.planId, () => []).add(p);
  }
  final out = <DupPair>[];
  for (final list in byPlan.values) {
    list.sort((x, y) => x.paidAt.compareTo(y.paidAt));
    for (var i = 0; i < list.length; i++) {
      for (var j = i + 1; j < list.length; j++) {
        final a = list[i], b = list[j];
        if (b.paidAt - a.paidAt > windowMs) break;
        if ((a.amount - b.amount).abs() > 0.009) continue;
        final oa = paymentOrigin(a.serverId), ob = paymentOrigin(b.serverId);
        final otherDevice = oa.isNotEmpty && ob.isNotEmpty && oa != ob;
        final ra = a.receivedBy.trim().toLowerCase(), rb = b.receivedBy.trim().toLowerCase();
        final otherStaff = ra.isNotEmpty && rb.isNotEmpty && ra != rb;
        if (!otherDevice && !otherStaff) continue;
        final pair = DupPair(a, b, otherDevice: otherDevice, otherStaff: otherStaff);
        if (dismissed.contains(pair.key)) continue;
        out.add(pair);
      }
    }
  }
  out.sort((x, y) => y.b.paidAt.compareTo(x.b.paidAt));
  return out;
}

// ================================================================== data

class InstDuplicateRepository {
  InstDuplicateRepository._();
  static final instance = InstDuplicateRepository._();
  static const dismissedKey = 'inst_dup_dismissed_v1';

  /// Pichle [days] din ki qist wasooliyan.
  Future<List<DupPay>> recent({int days = 60}) async {
    final db = await AppDatabase.instance.database;
    final from = DateTime.now().subtract(Duration(days: days)).millisecondsSinceEpoch;
    final rows = await db.rawQuery(
        "SELECT id, planId, amount, paidAt, receivedBy, serverId FROM inst_payments WHERE kind = 'installment' AND paidAt >= ?", [from]);
    return [
      for (final r in rows)
        (
          id: (r['id'] as num).toInt(),
          planId: (r['planId'] as num).toInt(),
          amount: (r['amount'] as num?)?.toDouble() ?? 0,
          paidAt: (r['paidAt'] as num?)?.toInt() ?? 0,
          receivedBy: '${r['receivedBy'] ?? ''}',
          serverId: '${r['serverId'] ?? ''}',
        ),
    ];
  }

  Future<Set<String>> dismissed() async => ((await SharedPreferences.getInstance()).getStringList(dismissedKey) ?? const []).toSet();

  Future<void> dismiss(String key) async {
    final sp = await SharedPreferences.getInstance();
    final l = sp.getStringList(dismissedKey) ?? <String>[];
    if (!l.contains(key)) l.add(key);
    // Bahut purane hata do (list choti rahe).
    await sp.setStringList(dismissedKey, l.length > 500 ? l.sublist(l.length - 500) : l);
  }

  /// planId → (planNo, customer name).
  Future<Map<int, (String, String)>> planLabels(Iterable<int> ids) async {
    if (ids.isEmpty) return {};
    final db = await AppDatabase.instance.database;
    final list = ids.toSet().toList();
    final rows = await db.rawQuery(
        'SELECT p.id, p.planNo, c.name FROM inst_plans p LEFT JOIN customers c ON c.id = p.customerId WHERE p.id IN (${List.filled(list.length, '?').join(',')})',
        list);
    return {for (final r in rows) (r['id'] as num).toInt(): ('${r['planNo'] ?? ''}', '${r['name'] ?? ''}')};
  }

  Future<List<DupPair>> load() async => findSuspectDuplicates(await recent(), dismissed: await dismissed());
}

// ================================================================== screen

class InstDuplicateCheckScreen extends StatefulWidget {
  const InstDuplicateCheckScreen({super.key});
  @override
  State<InstDuplicateCheckScreen> createState() => _InstDuplicateCheckScreenState();
}

class _InstDuplicateCheckScreenState extends State<InstDuplicateCheckScreen> {
  final _repo = InstDuplicateRepository.instance;
  List<DupPair> _pairs = const [];
  Map<int, (String, String)> _labels = const {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _busy = true);
    try {
      final pairs = await _repo.load();
      final labels = await _repo.planLabels(pairs.map((e) => e.a.planId));
      if (mounted) {
        setState(() {
          _pairs = pairs;
          _labels = labels;
        });
      }
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _dismiss(DupPair d) async {
    await _repo.dismiss(d.key);
    if (mounted) {
      setState(() => _pairs = [..._pairs]..remove(d));
      instToast(context, Loc.t('Marked as both correct.', 'دونوں درست مان لی گئیں۔'));
    }
  }

  Future<void> _open(DupPair d) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstPlanDetailScreen(planId: d.a.planId)));
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final f = DateFormat('dd MMM, hh:mm a');
    String who(DupPay x) {
      final o = paymentOrigin(x.serverId);
      final parts = [if (x.receivedBy.trim().isNotEmpty) x.receivedBy.trim(), if (o.isNotEmpty) '${Loc.t('device', 'ڈیوائس')} $o'];
      return parts.isEmpty ? '-' : parts.join(' · ');
    }

    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('Duplicate Collection Check', 'دوہری وصولی کی جانچ'),
            Loc.t('Same installment taken twice (last 60 days)', 'ایک ہی قسط دو دفعہ لی گئی (پچھلے 60 دن)'),
            actions: [IconButton(icon: const Icon(Icons.refresh, color: Colors.white), onPressed: _busy ? null : _load)]),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _pairs.isEmpty && !_busy
              ? Center(
                  child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(Loc.t('No suspicious double collection found.', 'کوئی مشکوک دوہری وصولی نہیں ملی۔'),
                      textAlign: TextAlign.center, style: TextStyle(color: p.textMuted)),
                ))
              : ListView(padding: const EdgeInsets.all(14), children: [
                  Container(
                    margin: const EdgeInsets.only(bottom: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: instCard(p),
                    child: Text(
                        Loc.t('Two devices/staff took the same amount on the same plan within 12 hours. Open the plan and delete the wrong payment, or press "Both correct".',
                            'دو ڈیوائس / اسٹاف نے ایک ہی پلان کی ایک جیسی رقم 12 گھنٹے کے اندر لی۔ پلان کھول کر غلط وصولی ڈیلیٹ کریں، یا "دونوں درست" دبائیں۔'),
                        style: TextStyle(color: p.textMuted, fontSize: 12.5)),
                  ),
                  for (final d in _pairs)
                    Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(14),
                      decoration: instCard(p),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Icon(Icons.warning_amber_rounded, color: p.red),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('${_labels[d.a.planId]?.$1 ?? '#${d.a.planId}'} — ${_labels[d.a.planId]?.$2 ?? ''}',
                                style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold)),
                          ),
                          Text(instRs(d.a.amount), style: TextStyle(color: p.red, fontWeight: FontWeight.bold)),
                        ]),
                        const SizedBox(height: 6),
                        Text('1) ${f.format(DateTime.fromMillisecondsSinceEpoch(d.a.paidAt))} — ${who(d.a)}', style: TextStyle(color: p.textDark, fontSize: 13)),
                        Text('2) ${f.format(DateTime.fromMillisecondsSinceEpoch(d.b.paidAt))} — ${who(d.b)}', style: TextStyle(color: p.textDark, fontSize: 13)),
                        const SizedBox(height: 8),
                        Row(children: [
                          Expanded(
                            child: OutlinedButton.icon(
                                onPressed: () => _dismiss(d),
                                icon: const Icon(Icons.done_all, size: 18),
                                label: Text(Loc.t('Both correct', 'دونوں درست'))),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: FilledButton.icon(
                                onPressed: () => _open(d),
                                icon: const Icon(Icons.open_in_new, size: 18),
                                label: Text(Loc.t('Open plan', 'پلان کھولیں'))),
                          ),
                        ]),
                      ]),
                    ),
                ]),
        ),
      ]),
    );
  }
}

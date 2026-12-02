import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../sync/sync_types.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_branches.dart';
import 'inst_plan_math.dart';
import 'inst_plan_qr.dart' show planNoFromScan;
import 'inst_plans_screen.dart' show planStatusLabel;
import 'inst_ui.dart';

// Maalik ke liye doosri branch ka record — SIRF DEKHNA. Data cloud (Firestore) se us waqt aata hai, is phone mein save
// nahi hota, aur yahan se koi entry / wasooli / delete nahi hoti. Rules: `owner: true` wala device har branch ka record
// parh sakta hai, likh nahi sakta (firebase/firestore.rules). Reads bachane ke liye kuch bhi pehle se load nahi: sirf
// SEARCH (plan no. / phone / CNIC / naam) par woh customer, phir us ka profile + zamin + plans, aur plan kholne par
// us ki wasooliyan + saman.

// ================================================================== pure (test/branches_test.dart)

bool _alive(Map<String, Object?> m) => m['_deleted'] != true;
double _d(Object? v) => v is num ? v.toDouble() : (double.tryParse('$v') ?? 0);
int _i(Object? v) => v is num ? v.toInt() : (int.tryParse('$v') ?? 0);
String _s(Object? v) => v == null ? '' : '$v';

/// Doosri branch ka ek plan (cloud document + customer ka naam).
class BranchPlanRow {
  final String serverId;
  final String planNo;
  final String customerServerId;
  final String customerName;
  final String customerPhone;
  final String itemServerId;
  final String status;
  final double totalPrice;
  final double advance;
  final int createdAt;
  final List<({int seq, int dueDate, double amount})> schedule;
  const BranchPlanRow({
    required this.serverId,
    required this.planNo,
    required this.customerServerId,
    required this.customerName,
    required this.customerPhone,
    required this.itemServerId,
    required this.status,
    required this.totalPrice,
    required this.advance,
    required this.createdAt,
    required this.schedule,
  });

  bool matches(String q) {
    final t = q.trim().toLowerCase();
    if (t.isEmpty) return true;
    return planNo.toLowerCase().contains(t) || customerName.toLowerCase().contains(t) || customerPhone.contains(t);
  }
}

/// Cloud ke plans + customers => list (mita hua chhor kar), jaari pehle, phir naye pehle.
List<BranchPlanRow> branchPlanRows(List<Map<String, Object?>> plans, List<Map<String, Object?>> customers) {
  final cust = {for (final c in customers.where(_alive)) _s(c['serverId']).isEmpty ? _s(c['id']) : _s(c['serverId']): c};
  final out = <BranchPlanRow>[];
  for (final p in plans.where(_alive)) {
    final c = cust[_s(p['customerServerId'])];
    final raw = p['schedule'];
    out.add(BranchPlanRow(
      serverId: _s(p['serverId']).isEmpty ? _s(p['id']) : _s(p['serverId']),
      planNo: _s(p['planNo']),
      customerServerId: _s(p['customerServerId']),
      customerName: c == null ? '—' : _s(c['name']),
      customerPhone: c == null ? '' : _s(c['phone']),
      itemServerId: _s(p['itemServerId']),
      status: _s(p['status']),
      totalPrice: _d(p['totalPrice']),
      advance: _d(p['advance']),
      createdAt: _i(p['createdAt']),
      schedule: [
        if (raw is List)
          for (final r in raw)
            if (r is Map) (seq: _i(r['seq']), dueDate: _i(r['dueDate']), amount: _d(r['amount']))
      ]..sort((a, b) => a.seq.compareTo(b.seq)),
    ));
  }
  out.sort((a, b) {
    final aa = a.status == planActive ? 0 : 1, bb = b.status == planActive ? 0 : 1;
    if (aa != bb) return aa - bb;
    return b.createdAt.compareTo(a.createdAt);
  });
  return out;
}

/// Plan ki wasooli ka hisaab (cloud payments se). Advance + qist + chhoot sab qeemat mein se ghatte hain.
class BranchPlanMoney {
  final double paid; // advance + qist + chhoot
  final double installmentsPaid; // qist + chhoot (schedule ke khane bharne ke liye)
  final double remaining;
  final double fines;
  const BranchPlanMoney(this.paid, this.installmentsPaid, this.remaining, this.fines);
}

BranchPlanMoney branchPlanMoney(BranchPlanRow plan, List<Map<String, Object?>> payments) {
  double paid = 0, inst = 0, fines = 0;
  for (final p in payments.where(_alive)) {
    final a = _d(p['amount']);
    paid += a;
    if (_s(p['kind']) != payAdvance) inst += a;
    fines += _d(p['fine']);
  }
  final rem = plan.totalPrice - paid;
  return BranchPlanMoney(_r2(paid), _r2(inst), _r2(rem < 0.005 ? 0 : rem), _r2(fines));
}

double _r2(double v) => (v * 100).round() / 100;

/// Schedule ke har khane ki haalat: 'paid' / 'part' / 'late' / 'due' (wasool qist pehle khanon se bharti hai).
List<String> branchScheduleState(BranchPlanRow plan, double installmentsPaid, int now) {
  var left = installmentsPaid;
  return [
    for (final r in plan.schedule)
      () {
        if (left >= r.amount - 0.005) {
          left -= r.amount;
          return 'paid';
        }
        final part = left > 0.005;
        left = 0;
        if (r.dueDate < now) return 'late';
        return part ? 'part' : 'due';
      }()
  ];
}

// ------------------------------------------------------------------ search (pure)

enum BranchSearchKind { plan, phone, cnic, imei, name, tooShort }

/// Kya likha hai: plan no. (Q-...), CNIC (13 hindse), IMEI (14+ hindse) / serial (harf + hindse, bina space),
/// phone (7+ hindse) ya naam (2+ harf).
BranchSearchKind branchSearchKind(String raw) {
  final q = raw.trim();
  if (planNoFromScan(q) != null) return BranchSearchKind.plan;
  final digits = q.replaceAll(RegExp(r'[^0-9]'), '');
  final mostlyDigits = q.isNotEmpty && RegExp(r'^[0-9+\-\s]+$').hasMatch(q);
  if (mostlyDigits && digits.length == 13) return BranchSearchKind.cnic;
  if (mostlyDigits && !q.startsWith('+') && digits.length >= 14) return BranchSearchKind.imei;
  if (q.length >= 5 && !q.contains(' ') && RegExp(r'[A-Za-z]').hasMatch(q) && RegExp(r'[0-9]').hasMatch(q)) {
    return BranchSearchKind.imei; // serial (R58M12AB...)
  }
  if (mostlyDigits && digits.length >= 7) return BranchSearchKind.phone;
  if (q.length >= 2 && !mostlyDigits) return BranchSearchKind.name;
  return BranchSearchKind.tooShort;
}

/// Phone ke mumkin roop (jaise dukaan ne likha ho): 03001234567 / +923001234567 / 923001234567.
List<String> phoneVariants(String raw) {
  final d = raw.replaceAll(RegExp(r'[^0-9]'), '');
  final out = <String>{raw.trim(), d};
  if (d.startsWith('0') && d.length >= 10) {
    out.add('+92${d.substring(1)}');
    out.add('92${d.substring(1)}');
  } else if (d.startsWith('92') && d.length >= 11) {
    out.add('0${d.substring(2)}');
    out.add('+$d');
  }
  return out.where((x) => x.isNotEmpty).toList();
}

/// CNIC ke roop: 3520112345671 / 35201-1234567-1.
List<String> cnicVariants(String raw) {
  final d = raw.replaceAll(RegExp(r'[^0-9]'), '');
  final out = <String>{raw.trim(), d};
  if (d.length == 13) out.add('${d.substring(0, 5)}-${d.substring(5, 12)}-${d.substring(12)}');
  return out.where((x) => x.isNotEmpty).toList();
}

/// Naam ke roop (Firestore bare / chhote harf alag samajhta hai): jaisa likha + pehla harf bara + har lafz bara.
List<String> nameVariants(String raw) {
  final q = raw.trim();
  String cap(String w) => w.isEmpty ? w : w[0].toUpperCase() + w.substring(1);
  final out = <String>{q, cap(q), q.split(RegExp(r'\s+')).map(cap).join(' ')};
  return out.where((x) => x.isNotEmpty).toList();
}

/// Item ke IMEI / serial (cloud par JSON text ya map).
Map<String, String> branchItemIds(Object? v) {
  Object? m = v;
  if (v is String && v.trim().isNotEmpty) {
    try {
      m = jsonDecode(v);
    } catch (_) {
      m = null;
    }
  }
  if (m is! Map) return const {};
  return {for (final e in m.entries) if ('${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}'.trim()};
}

String branchItemTitle(Map<String, Object?> it) {
  final ids = branchItemIds(it['idValues']);
  final t = [_s(it['brand']), _s(it['model'])].where((s) => s.trim().isNotEmpty).join(' ');
  return ids.isEmpty ? t : '$t • ${ids.values.first}';
}

// ================================================================== screens

String _date(int ms) => ms <= 0 ? '—' : DateFormat('dd MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(ms));

String _sid(Map<String, Object?> m) => _s(m['serverId']).isEmpty ? _s(m['id']) : _s(m['serverId']);

/// Doosri branch ka record — SEARCH se: kuch pehle se load nahi (reads bachane ko). Plan no., phone, CNIC ya naam.
class InstBranchRecordsScreen extends StatefulWidget {
  final String branch;
  const InstBranchRecordsScreen({super.key, required this.branch});
  @override
  State<InstBranchRecordsScreen> createState() => _InstBranchRecordsScreenState();
}

class _InstBranchRecordsScreenState extends State<InstBranchRecordsScreen> {
  final repo = InstBranchRepository.instance;
  final _q = TextEditingController();
  List<Map<String, Object?>> _customers = const [];
  bool _busy = false;
  bool _searched = false;
  String? _error;

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<List<Map<String, Object?>>> _any(BranchSharing api, String col, String field, List<String> values) async {
    for (final v in values) {
      final r = (await api.branchDocs(col, widget.branch, where: {field: v}, limit: 10)).where(_alive).toList();
      if (r.isNotEmpty) return r;
    }
    return const [];
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    final kind = branchSearchKind(q);
    if (kind == BranchSearchKind.tooShort) {
      instToast(context, Loc.t('Type a plan no., phone, CNIC, IMEI or at least 2 letters of the name.',
          'پلان نمبر، فون، شناختی کارڈ، IMEI یا نام کے کم از کم 2 حرف لکھیں۔'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = await repo.api();
      var customers = <Map<String, Object?>>[];
      if (kind == BranchSearchKind.plan) {
        final plans = await _any(api, 'inst_plans', 'planNo', [planNoFromScan(q)!]);
        if (plans.isNotEmpty) {
          final c = await _any(api, 'customers', 'serverId', [_s(plans.first['customerServerId'])]);
          final row = branchPlanRows(plans, c).first;
          if (mounted) {
            setState(() => _busy = false);
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstBranchPlanScreen(branch: widget.branch, plan: row)));
          }
          return;
        }
      } else if (kind == BranchSearchKind.phone) {
        final v = phoneVariants(q);
        customers = await _any(api, 'customers', 'phone', v);
        if (customers.isEmpty) {
          // Dusra number (phone2) profile mein hota hai.
          final prof = await _any(api, 'inst_customer_profiles', 'phone2', v);
          if (prof.isNotEmpty) customers = await _any(api, 'customers', 'serverId', [_s(prof.first['customerServerId'])]);
        }
      } else if (kind == BranchSearchKind.imei) {
        final key = q.replaceAll(RegExp(r'\s+'), '').toUpperCase();
        final items = (await api.branchDocs('inst_items', widget.branch, where: {'imeiList[]': key}, limit: 5)).where(_alive).toList();
        if (items.isNotEmpty) {
          final it = items.first;
          final plans = (await api.branchDocs('inst_plans', widget.branch, where: {'itemServerId': _sid(it)}, limit: 5)).where(_alive).toList();
          if (plans.isNotEmpty) {
            final c = await _any(api, 'customers', 'serverId', [_s(plans.first['customerServerId'])]);
            final row = branchPlanRows(plans, c).first;
            if (mounted) {
              setState(() => _busy = false);
              await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstBranchPlanScreen(branch: widget.branch, plan: row)));
            }
            return;
          }
          if (mounted) {
            setState(() {
              _searched = true;
              _customers = const [];
              _error = '${branchItemTitle(it)} — ${Loc.t('status', 'حالت')}: ${_s(it['status'])} (${Loc.t('no qist plan', 'کوئی قسط پلان نہیں')})';
            });
          }
          return;
        }
      } else if (kind == BranchSearchKind.cnic) {
        final prof = await _any(api, 'inst_customer_profiles', 'cnic', cnicVariants(q));
        if (prof.isNotEmpty) customers = await _any(api, 'customers', 'serverId', [_s(prof.first['customerServerId'])]);
      } else {
        final seen = <String>{};
        for (final v in nameVariants(q)) {
          for (final c in (await api.branchPrefix('customers', widget.branch, 'name', v, limit: 20)).where(_alive)) {
            if (seen.add(_sid(c))) customers.add(c);
          }
          if (customers.length >= 20) break;
        }
      }
      if (mounted) {
        setState(() {
          _customers = customers;
          _searched = true;
        });
      }
    } catch (e) {
      final t = '$e'.toLowerCase();
      if (mounted) {
        setState(() => _error = t.contains('index')
            ? Loc.t('This search needs a Firebase index (name / IMEI). Run "Deploy Firebase" (indexes) on GitHub once.',
                'اس تلاش کے لیے Firebase انڈیکس چاہیے (نام / IMEI)۔ GitHub پر "Deploy Firebase" (indexes) ایک دفعہ چلائیں۔')
            : repo.explain(e));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, '${Loc.t('Branch', 'برانچ')}: ${widget.branch}', Loc.t('Search records — view only', 'ریکارڈ تلاش — صرف دیکھنا')),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
          child: Row(children: [
            Expanded(
              child: TextField(
                controller: _q,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: Loc.t('Plan no. / phone / CNIC / IMEI / name', 'پلان نمبر / فون / شناختی کارڈ / IMEI / نام'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(onPressed: _busy ? null : _search, child: Text(Loc.t('Search', 'تلاش'))),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.all(12), children: [
            if (_error != null)
              Container(padding: const EdgeInsets.all(14), decoration: instCard(p), child: Text(_error!, style: TextStyle(color: p.textDark))),
            for (final c in _customers)
              Card(
                child: ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text(_s(c['name']), style: TextStyle(color: p.textDark, fontWeight: FontWeight.w600)),
                  subtitle: Text(_s(c['phone']), style: TextStyle(color: p.textMuted, fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => InstBranchCustomerScreen(branch: widget.branch, customer: c))),
                ),
              ),
            if (_searched && _customers.isEmpty && _error == null)
              Text(Loc.t('Nothing found in this branch.', 'اس برانچ میں کچھ نہیں ملا۔'), style: TextStyle(color: p.textMuted)),
            if (!_searched && _error == null)
              Text(
                  Loc.t('Search to open a customer\'s full record (profile, guarantors, plans, installments, payments). Nothing is loaded in advance, to save Firebase reads.',
                      'کسی کسٹمر کا پورا ریکارڈ (پروفائل، ضامن، پلان، قسطیں، وصولیاں) تلاش سے کھولیں۔ Firebase ریڈز بچانے کے لیے پہلے سے کچھ لوڈ نہیں ہوتا۔'),
                  style: TextStyle(color: p.textMuted, fontSize: 13)),
          ]),
        ),
      ]),
    );
  }
}

/// Doosri branch ka ek customer: profile, zamin aur sab plans — sirf dekhna.
class InstBranchCustomerScreen extends StatefulWidget {
  final String branch;
  final Map<String, Object?> customer;
  const InstBranchCustomerScreen({super.key, required this.branch, required this.customer});
  @override
  State<InstBranchCustomerScreen> createState() => _InstBranchCustomerScreenState();
}

class _InstBranchCustomerScreenState extends State<InstBranchCustomerScreen> {
  final repo = InstBranchRepository.instance;
  Map<String, Object?>? _profile;
  List<Map<String, Object?>> _guarantors = const [];
  List<BranchPlanRow> _plans = const [];
  bool _busy = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = await repo.api();
      final sid = _sid(widget.customer);
      final prof = (await api.branchDocs('inst_customer_profiles', widget.branch, where: {'customerServerId': sid}, limit: 1)).where(_alive);
      final gs = (await api.branchDocs('inst_guarantors', widget.branch, where: {'customerServerId': sid}, limit: 10)).where(_alive).toList();
      final plans = await api.branchDocs('inst_plans', widget.branch, where: {'customerServerId': sid}, limit: 50);
      if (!mounted) return;
      setState(() {
        _profile = prof.isEmpty ? null : prof.first;
        _guarantors = gs;
        _plans = branchPlanRows(plans, [widget.customer]);
      });
    } catch (e) {
      if (mounted) setState(() => _error = repo.explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final c = widget.customer;
    final pr = _profile;
    Widget row(String a, String b) => b.trim().isEmpty
        ? const SizedBox()
        : Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 120, child: Text(a, style: TextStyle(color: p.textMuted))),
              Expanded(child: Text(b, style: TextStyle(color: p.textDark, fontWeight: FontWeight.w600))),
            ]),
          );
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, _s(c['name']), '${Loc.t('Branch', 'برانچ')}: ${widget.branch} — ${Loc.t('view only', 'صرف دیکھنا')}'),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView(padding: const EdgeInsets.all(14), children: [
            if (_error != null)
              Container(padding: const EdgeInsets.all(14), decoration: instCard(p), child: Text(_error!, style: TextStyle(color: p.textDark))),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: instCard(p),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                row(Loc.t('Phone', 'فون'), _s(c['phone'])),
                if (pr != null) ...[
                  row(Loc.t('Phone 2', 'دوسرا فون'), _s(pr['phone2'])),
                  row(Loc.t('Father', 'والد'), _s(pr['fatherName'])),
                  row(Loc.t('CNIC', 'شناختی کارڈ'), _s(pr['cnic'])),
                  row(Loc.t('Address', 'پتہ'), _s(pr['address'])),
                  row(Loc.t('Work', 'کام'), [_s(pr['occupation']), _s(pr['workAddress'])].where((x) => x.trim().isNotEmpty).join(' • ')),
                  row(Loc.t('Khata no.', 'کھاتہ نمبر'), _s(pr['khataNo'])),
                  if (_d(pr['openingBalance']) > 0) row(Loc.t('Old balance', 'پرانا بقایا'), instRs(_d(pr['openingBalance']))),
                  if (_s(pr['blockedReason']).isNotEmpty) row(Loc.t('Blocked', 'بلاک'), _s(pr['blockedReason'])),
                ],
              ]),
            ),
            if (_guarantors.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(Loc.t('Guarantors', 'ضامن'), style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold)),
              for (final g in _guarantors)
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.shield_outlined),
                    title: Text('${_s(g['name'])}${_s(g['relation']).isEmpty ? '' : ' (${_s(g['relation'])})'}', style: TextStyle(color: p.textDark)),
                    subtitle: Text([_s(g['phone']), _s(g['phone2']), _s(g['cnic'])].where((x) => x.trim().isNotEmpty).join(' • '),
                        style: TextStyle(color: p.textMuted, fontSize: 12)),
                  ),
                ),
            ],
            const SizedBox(height: 12),
            Text('${Loc.t('Plans', 'پلان')} (${_plans.length})', style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold)),
            for (final x in _plans)
              Card(
                child: ListTile(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstBranchPlanScreen(branch: widget.branch, plan: x))),
                  leading: const Icon(Icons.receipt_long_outlined),
                  title: Text(x.planNo, style: TextStyle(color: p.textDark, fontWeight: FontWeight.w600)),
                  subtitle: Text('${planStatusLabel(x.status)} • ${instRs(x.totalPrice)} • ${_date(x.createdAt)}',
                      style: TextStyle(color: p.textMuted, fontSize: 12)),
                  trailing: const Icon(Icons.chevron_right),
                ),
              ),
            if (!_busy && _plans.isEmpty) Text(Loc.t('No plans.', 'کوئی پلان نہیں۔'), style: TextStyle(color: p.textMuted)),
          ]),
        ),
      ]),
    );
  }
}

/// Doosri branch ka ek plan: qeemat, wasool, baqi, qiston ka khaka aur har wasooli — sirf dekhna.
class InstBranchPlanScreen extends StatefulWidget {
  final String branch;
  final BranchPlanRow plan;
  const InstBranchPlanScreen({super.key, required this.branch, required this.plan});
  @override
  State<InstBranchPlanScreen> createState() => _InstBranchPlanScreenState();
}

class _InstBranchPlanScreenState extends State<InstBranchPlanScreen> {
  final repo = InstBranchRepository.instance;
  List<Map<String, Object?>> _pays = const [];
  Map<String, Object?>? _item;
  String? _error;
  bool _busy = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final api = await repo.api();
      final pays = await api.branchDocs('inst_payments', widget.branch, where: {'planServerId': widget.plan.serverId}, limit: 400);
      final items = widget.plan.itemServerId.isEmpty
          ? const <Map<String, Object?>>[]
          : await api.branchDocs('inst_items', widget.branch, where: {'serverId': widget.plan.itemServerId}, limit: 1);
      if (!mounted) return;
      setState(() {
        _pays = pays.where(_alive).toList()..sort((a, b) => _i(b['paidAt']).compareTo(_i(a['paidAt'])));
        _item = items.isEmpty ? null : items.first;
      });
    } catch (e) {
      if (mounted) setState(() => _error = repo.explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final pl = widget.plan;
    final money = branchPlanMoney(pl, _pays);
    final states = branchScheduleState(pl, money.installmentsPaid, DateTime.now().millisecondsSinceEpoch);
    final it = _item;
    Widget row(String a, String b, {Color? c}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(color: p.textMuted))),
            Text(b, style: TextStyle(color: c ?? p.textDark, fontWeight: FontWeight.w600)),
          ]),
        );
    Color stateColor(String s) => switch (s) { 'paid' => p.teal, 'late' => p.red, 'part' => p.orange, _ => p.textMuted };
    String stateLabel(String s) => switch (s) {
          'paid' => Loc.t('Paid', 'ادا'),
          'late' => Loc.t('Late', 'لیٹ'),
          'part' => Loc.t('Part', 'کچھ'),
          _ => Loc.t('Due', 'باقی'),
        };
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, '${pl.planNo} • ${pl.customerName}', '${Loc.t('Branch', 'برانچ')}: ${widget.branch} — ${Loc.t('view only', 'صرف دیکھنا')}'),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView(padding: const EdgeInsets.all(14), children: [
            if (_error != null)
              Container(padding: const EdgeInsets.all(14), decoration: instCard(p), child: Text(_error!, style: TextStyle(color: p.textDark))),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: instCard(p),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                row(Loc.t('Customer', 'کسٹمر'), '${pl.customerName}${pl.customerPhone.isEmpty ? '' : ' • ${pl.customerPhone}'}'),
                if (it != null) row(Loc.t('Item', 'سامان'), branchItemTitle(it)),
                row(Loc.t('Status', 'حالت'), planStatusLabel(pl.status)),
                row(Loc.t('Total price', 'کل قیمت'), instRs(pl.totalPrice)),
                row(Loc.t('Received', 'وصول'), instRs(money.paid), c: p.teal),
                row(Loc.t('Remaining', 'باقی'), instRs(money.remaining), c: money.remaining > 0 ? p.red : p.teal),
                if (money.fines > 0) row(Loc.t('Late fee received', 'لیٹ فیس وصول'), instRs(money.fines)),
                row(Loc.t('Started', 'شروع'), _date(pl.createdAt)),
              ]),
            ),
            const SizedBox(height: 12),
            Text(Loc.t('Installments', 'قسطیں'), style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold)),
            for (var i = 0; i < pl.schedule.length; i++)
              ListTile(
                dense: true,
                leading: CircleAvatar(radius: 14, backgroundColor: stateColor(states[i]).withOpacity(0.15), child: Text('${pl.schedule[i].seq}')),
                title: Text('${_date(pl.schedule[i].dueDate)} • ${instRs(pl.schedule[i].amount)}', style: TextStyle(color: p.textDark)),
                trailing: Text(stateLabel(states[i]), style: TextStyle(color: stateColor(states[i]), fontWeight: FontWeight.w600)),
              ),
            const SizedBox(height: 12),
            Text('${Loc.t('Payments', 'وصولیاں')} (${_pays.length})', style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold)),
            for (final x in _pays)
              ListTile(
                dense: true,
                leading: Icon(_s(x['kind']) == payDiscount ? Icons.percent : Icons.payments_outlined, color: p.teal),
                title: Text('${instRs(_d(x['amount']))}${_d(x['fine']) > 0 ? ' + ${instRs(_d(x['fine']))}' : ''}', style: TextStyle(color: p.textDark)),
                subtitle: Text('${_date(_i(x['paidAt']))} • ${_s(x['kind'])} • ${_s(x['method'])}${_s(x['receivedBy']).isEmpty ? '' : ' • ${_s(x['receivedBy'])}'}',
                    style: TextStyle(color: p.textMuted, fontSize: 12)),
              ),
            if (!_busy && _pays.isEmpty) Text(Loc.t('No payments yet.', 'ابھی کوئی وصولی نہیں۔'), style: TextStyle(color: p.textMuted)),
          ]),
        ),
      ]),
    );
  }
}

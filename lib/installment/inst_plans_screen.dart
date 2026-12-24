import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/party_photo_store.dart';
import '../services/printer_service.dart';
import '../services/session.dart';
import '../services/whatsapp_sender.dart';
import '../theme/theme_manager.dart';
import '../utils/desktop_layout.dart';
import '../services/payment_info.dart';
import '../utils/loc.dart';
import '../widgets/party_avatar.dart';
import 'inst_scan.dart';
import 'inst_exports.dart';
import 'inst_customers_screen.dart';
import 'inst_items_screen.dart';
import 'inst_models.dart';
import 'inst_pdf.dart';
import 'inst_photo_widgets.dart';
import 'inst_plan_math.dart';
import 'inst_plan_repository.dart';
import 'inst_cash_sale_repository.dart';
import 'inst_cash_sale_screens.dart';
import 'inst_repository.dart';
import 'inst_security_screens.dart';
import 'inst_signature.dart';
import 'inst_ui.dart';
import 'kyc_photo_store.dart';

// Bari file ke hisse (sirf tarteeb; private naam sab hisson mein chalte hain).
part 'inst_new_plan_screen.dart';
part 'inst_plan_detail_screen.dart';
part 'inst_plan_dialogs.dart';

String _d(int ms) => DateFormat('dd MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(ms));
String _dt(int ms) => DateFormat('dd MMM yyyy, h:mm a').format(DateTime.fromMillisecondsSinceEpoch(ms));

String freqLabel(String f) => switch (f) {
      freqWeekly => Loc.t('Weekly', 'ہفتہ وار'),
      freqFortnightly => Loc.t('Every 15 days', 'ہر 15 دن'),
      freqDaily => Loc.t('Daily', 'روزانہ'),
      _ => Loc.t('Monthly', 'ماہانہ'),
    };

String planStatusLabel(String s) => switch (s) {
      planActive => Loc.t('Active', 'جاری'),
      planCompleted => Loc.t('Completed', 'مکمل'),
      planRepossessed => Loc.t('Item taken back', 'سامان واپس'),
      planCancelled => Loc.t('Cancelled', 'منسوخ'),
      _ => s,
    };

/// Customer ko WhatsApp par qist ki yaad-dahani (late / agli qist / kul baqi).
String planReminderText(PlanView v, ShopHeader shop) {
  final st = v.status;
  final amount = st.dueNow > 0.5 ? st.dueNow : (st.next?.remaining ?? 0);
  return [
    'Assalam o Alaikum ${v.customerName},',
    'Aap ki qist (${v.plan.planNo} — ${v.itemTitle}):',
    if (st.overdue > 0.5) 'Late: Rs ${st.overdue.round()} (${st.daysLate} din)',
    if (st.next != null) 'Raqam: Rs ${amount.round()} — tareekh ${_d(st.next!.dueDate)}',
    'Kul baqi: Rs ${st.remaining.round()}',
    if (shop.name.isNotEmpty) '— ${shop.name}${shop.phone.isNotEmpty ? ' (${shop.phone})' : ''}',
  ].join('\n');
}

Future<void> remindPlan(BuildContext context, PlanView v, {String? phone}) async {
  final shop = await loadShopHeader();
  if (!context.mounted) return;
  await sendOnWhatsApp(context, phone: phone ?? v.customerPhone, text: planReminderText(v, shop));
}

/// List / customer detail mein ek plan.
class PlanTile extends StatelessWidget {
  final PlanView view;
  final bool showCustomer;
  final VoidCallback onTap;
  const PlanTile({super.key, required this.view, required this.onTap, this.showCustomer = true});

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final v = view;
    final st = v.status;
    final Color c;
    final String badge;
    if (!v.plan.isActive) {
      c = v.plan.status == planCompleted ? p.teal : p.textMuted;
      badge = planStatusLabel(v.plan.status);
    } else if (st.overdue > 0.5) {
      c = p.red;
      badge = Loc.t('${st.daysLate} days late', '${st.daysLate} دن لیٹ');
    } else if (st.dueNow > 0.5) {
      c = p.amber;
      badge = Loc.t('Due today', 'آج واجب');
    } else {
      c = p.teal;
      badge = st.next == null ? Loc.t('Paid', 'ادا') : '${Loc.t('Next', 'اگلی')} ${DateFormat('dd MMM').format(DateTime.fromMillisecondsSinceEpoch(st.next!.dueDate))}';
    }
    final progress = st.installmentTotal <= 0 ? 0.0 : (st.paid / st.installmentTotal).clamp(0.0, 1.0);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: instCard(p),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            if (showCustomer) ...[
              PartyAvatar(isCustomer: true, partyId: v.plan.customerId, name: v.customerName, radius: 20),
              const SizedBox(width: 10),
            ],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(showCustomer ? v.customerName : v.itemTitle,
                    style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold, fontSize: 15)),
                Text('${v.plan.planNo}  •  ${showCustomer ? v.itemTitle : freqLabel(v.plan.frequency)}',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: p.textMuted, fontSize: 12)),
              ]),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: c.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
              child: Text(badge, style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.bold)),
            ),
          ]),
          // Band / wapas plan: "Remaining" nahi (dhoka deta tha — saman wapas aa chuka); sirf halat.
          if (!v.plan.isActive) ...[
            const SizedBox(height: 8),
            Text(
              v.plan.status == planCompleted
                  ? '${Loc.t('Fully paid', 'پورا ادا')} · ${instRs(st.paid + v.advancePaid)}'
                  : Loc.t('Closed · not in balance', 'بند · باقی میں شامل نہیں'),
              style: TextStyle(color: p.textMuted, fontSize: 12),
            ),
          ] else ...[
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: progress, minHeight: 6, backgroundColor: p.border, color: p.teal),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Text('${Loc.t('Paid', 'ادا')} ${instRs(st.paid)}', style: TextStyle(color: p.textMuted, fontSize: 12)),
            const Spacer(),
            Text('${Loc.t('Remaining', 'باقی')} ${instRs(st.remaining)}',
                style: TextStyle(color: st.overdue > 0.5 ? p.red : p.navyInk, fontSize: 12.5, fontWeight: FontWeight.bold)),
          ]),
          ],
        ]),
      ),
    );
  }
}

// ===================================================================== plans list

enum PlanFilter { dueToday, overdue, active, completed, closed, all }

class InstPlansScreen extends StatefulWidget {
  final PlanFilter initial;
  const InstPlansScreen({super.key, this.initial = PlanFilter.active});

  @override
  State<InstPlansScreen> createState() => _InstPlansScreenState();
}

class _InstPlansScreenState extends State<InstPlansScreen> {
  List<PlanView> _all = const [];
  bool _loaded = false;
  String _q = '';
  late PlanFilter _f = widget.initial;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final list = await InstPlanRepository.instance.list();
    if (!mounted) return;
    setState(() {
      _all = list;
      _loaded = true;
    });
  }

  bool _pass(PlanView v) {
    final active = v.plan.isActive;
    return switch (_f) {
      PlanFilter.dueToday => active && v.status.dueNow > 0.5 && v.status.overdue <= 0.5,
      PlanFilter.overdue => active && v.status.overdue > 0.5,
      PlanFilter.active => active,
      PlanFilter.completed => v.plan.status == planCompleted,
      PlanFilter.closed => v.plan.status == planRepossessed || v.plan.status == planCancelled,
      PlanFilter.all => true,
    };
  }

  String _label(PlanFilter f) => switch (f) {
        PlanFilter.dueToday => Loc.t('Due today', 'آج واجب'),
        PlanFilter.overdue => Loc.t('Late', 'لیٹ'),
        PlanFilter.active => Loc.t('Active', 'جاری'),
        PlanFilter.completed => Loc.t('Completed', 'مکمل'),
        PlanFilter.closed => Loc.t('Taken back', 'واپس'),
        PlanFilter.all => Loc.t('All', 'سب'),
      };

  Future<void> _open(PlanView v) async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstPlanDetailScreen(planId: v.plan.id)));
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final list = _all.where((v) => _pass(v) && v.matches(_q)).toList();
    if (_f == PlanFilter.overdue) list.sort((a, b) => b.status.daysLate.compareTo(a.status.daysLate));
    final sumRemaining = list.fold<double>(0, (a, v) => a + (v.plan.isActive ? v.status.remaining : 0));
    final sumOverdue = list.fold<double>(0, (a, v) => a + (v.plan.isActive ? v.status.overdue : 0));
    return Scaffold(
      backgroundColor: p.bg,
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: p.teal,
        foregroundColor: Colors.white,
        onPressed: () async {
          await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NewInstallmentScreen()));
          await _reload();
        },
        icon: const Icon(Icons.add_card),
        label: Text(Loc.t('New Installment', 'نئی قسط')),
      ),
      body: Column(children: [
        instHeader(context, p, Loc.t('Installments', 'قسطیں'), Loc.t('${_all.length} plans', '${_all.length} پلان'), actions: [
            IconButton(
              tooltip: Loc.t('Excel / PDF', 'ایکسل / PDF'),
              icon: const Icon(Icons.table_chart_outlined, color: Colors.white),
              onPressed: list.isEmpty ? null : () => exportPlans(context, base: 'Installments', title: Loc.t('Installments', 'قسطیں'), plans: list),
            ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
          child: TextField(
            onChanged: (v) => setState(() => _q = v),
            decoration: instDeco(p, Loc.t('Search customer, plan no., IMEI', 'کسٹمر، پلان نمبر، IMEI سے تلاش'), suffix: const Icon(Icons.search)),
          ),
        ),
        SizedBox(
          height: 46,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final f in PlanFilter.values)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                child: ChoiceChip(label: Text(_label(f)), selected: _f == f, onSelected: (_) => setState(() => _f = f)),
              ),
          ]),
        ),
        if (_loaded && list.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 0),
            child: Row(children: [
              Text(Loc.t('${list.length} plans', '${list.length} پلان'), style: TextStyle(color: p.textMuted, fontWeight: FontWeight.bold)),
              const Spacer(),
              if (sumOverdue > 0.5)
                Text('${Loc.t('Late', 'لیٹ')} ${instRs(sumOverdue)}  •  ', style: TextStyle(color: p.red, fontSize: 12, fontWeight: FontWeight.bold)),
              Text('${Loc.t('Remaining', 'باقی')} ${instRs(sumRemaining)}', style: TextStyle(color: p.textMuted, fontSize: 12)),
            ]),
          ),
        Expanded(
          child: !_loaded
              ? const Center(child: CircularProgressIndicator())
              : list.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _all.isEmpty
                              ? Loc.t('No installment plans yet. Tap "New Installment".', 'ابھی کوئی قسط پلان نہیں۔ "نئی قسط" دبائیں۔')
                              : Loc.t('Nothing here.', 'یہاں کچھ نہیں۔'),
                          textAlign: TextAlign.center,
                          style: TextStyle(color: p.textMuted),
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: _reload,
                      child: DeskListView(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                        itemCount: list.length,
                        itemBuilder: (_, i) => PlanTile(view: list[i], onTap: () => _open(list[i])),
                      ),
                    ),
        ),
      ]),
    );
  }
}

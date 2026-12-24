// Hissa: inst_plans_screen.dart (Dart `part`) — imports wahan hain. Plan ki tafseel.
part of 'inst_plans_screen.dart';

// ===================================================================== plan detail

class InstPlanDetailScreen extends StatefulWidget {
  final int planId;
  /// Customer QR scan se aaye: plan khulte hi wasooli (Receive) ka dialog.
  final bool openReceive;
  const InstPlanDetailScreen({super.key, required this.planId, this.openReceive = false});

  @override
  State<InstPlanDetailScreen> createState() => _InstPlanDetailScreenState();
}

class _InstPlanDetailScreenState extends State<InstPlanDetailScreen> {
  PlanView? _v;
  List<Guarantor> _g = const [];
  bool _loaded = false;
  bool _autoReceiveDone = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final v = await InstPlanRepository.instance.view(widget.planId);
    var g = const <Guarantor>[];
    if (v != null) {
      final all = await InstRepository.instance.guarantors(v.plan.customerId);
      g = all.where((x) => v.plan.guarantorIds.contains(x.id)).toList();
    }
    await KycPhotoStore.instance.ensureLoaded();
    if (!mounted) return;
    setState(() {
      _v = v;
      _g = g;
      _loaded = true;
    });
    if (widget.openReceive && !_autoReceiveDone) {
      _autoReceiveDone = true;
      if (v != null && v.plan.isActive) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _receive(v);
        });
      } else if (v != null) {
        instToast(context, '${v.plan.planNo}: ${planStatusLabel(v.plan.status)}');
      }
    }
  }

  /// Customer ka khata card (naam + plan no. + QR) — print ya WhatsApp. Agli dafa scan se seedha wasooli.
  Future<void> _card(PlanView v) async {
    final how = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.print_outlined),
            title: Text(Loc.t('Print QR card', 'QR کارڈ پرنٹ کریں')),
            onTap: () => Navigator.pop(ctx, 'print'),
          ),
          ListTile(
            leading: const Icon(Icons.send_outlined),
            title: Text(Loc.t('Send QR card on WhatsApp', 'QR کارڈ واٹس ایپ پر بھیجیں')),
            onTap: () => Navigator.pop(ctx, 'send'),
          ),
        ]),
      ),
    );
    if (how == null || !mounted) return;
    try {
      if (how == 'print') {
        await Printing.layoutPdf(name: 'Card ${v.plan.planNo} - ${v.customerName}', onLayout: (_) => InstPdf.cardBytes(v));
      } else {
        await InstPdf.sendCard(context, v);
      }
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    }
  }

  /// Baad mein anguthe ki tasveer (kaghaz par lagaya tha): customer ya zamin.
  Future<void> _thumb(PlanView v) async {
    final kyc = KycPhotoStore.instance;
    final who = _g.isEmpty
        ? planThumbCustomer
        : await showModalBottomSheet<String>(
            context: context,
            builder: (ctx) => SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                  leading: const Icon(Icons.fingerprint),
                  title: Text('${Loc.t('Customer thumb', 'کسٹمر کا انگوٹھا')}: ${v.customerName}'),
                  onTap: () => Navigator.pop(ctx, planThumbCustomer),
                ),
                ListTile(
                  leading: const Icon(Icons.fingerprint),
                  title: Text('${Loc.t('Guarantor thumb', 'ضامن کا انگوٹھا')}: ${_g.first.name}'),
                  onTap: () => Navigator.pop(ctx, planThumbGuarantor),
                ),
              ]),
            ),
          );
    if (who == null || !mounted) return;
    final path = await pickThumbPhoto(context);
    if (path == null || !mounted) return;
    try {
      await kyc.saveFrom(path, owner: 'p', id: v.plan.id, kind: who);
      if (mounted) instToast(context, Loc.t('Thumb photo saved. It prints on the agreement.', 'انگوٹھے کی تصویر محفوظ۔ اقرار نامے پر چھپے گی۔'));
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    }
  }

  Future<String> _receipt(PlanView v, InstPayment pay) async {
    final shop = await loadShopHeader();
    // Payment ke waqt ka baqi: is payment ke baad wali qist-payments ko wapas jor kar.
    final later = v.payments
        .where((x) => (x.kind == payInstallment || x.kind == payDiscount) && (x.paidAt > pay.paidAt || (x.paidAt == pay.paidAt && x.id > pay.id)))
        .fold<double>(0, (a, x) => a + x.amount);
    final remaining = v.status.remaining + later;
    final next = v.status.next;
    final lines = v.status.lines;
    return receiptText(
      shopName: shop.name,
      shopPhone: shop.phone,
      receiptNo: '${v.plan.planNo}-${pay.id}',
      // Advance + qiston ka kul (reschedule / exchange ke baad bhi sahi; plan.totalPrice purana reh sakta hai).
      totalPrice: v.advancePaid + v.status.installmentTotal,
      // Qiston ki ginti sirf taza (aakhri) payment ki raseed par — purani raseed par aaj ki ginti ghalat hogi.
      installmentsPaid: later > 0 ? 0 : lines.where((l) => l.remaining <= 0.5).length,
      installmentsTotal: later > 0 ? 0 : lines.length,
      planNo: v.plan.planNo,
      customerName: v.customerName,
      itemTitle: v.itemTitle,
      amount: pay.amount,
      fine: pay.fine,
      method: pay.method,
      paidAt: pay.paidAt,
      remaining: remaining,
      nextDue: later > 0 ? null : next?.dueDate,
      nextAmount: next?.remaining ?? 0,
      kind: pay.kind,
      payInfo: await PaymentInfo.load(),
      khataNo: (await InstRepository.instance.profile(v.plan.customerId))?.khataNo ?? '',
    );
  }

  /// Is payment ke foran baad kitna baqi tha (baad wali qist-payments wapas jor kar).
  double _remainingAfter(PlanView v, InstPayment pay) =>
      v.status.remaining +
      v.payments
          .where((x) => (x.kind == payInstallment || x.kind == payDiscount) && (x.paidAt > pay.paidAt || (x.paidAt == pay.paidAt && x.id > pay.id)))
          .fold<double>(0, (a, x) => a + x.amount);

  Future<void> _sendReceipt(PlanView v, InstPayment pay) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.picture_as_pdf_outlined),
            title: Text(Loc.t('PDF receipt (with photo)', 'PDF رسید (تصویر کے ساتھ)')),
            onTap: () => Navigator.pop(ctx, 'pdf'),
          ),
          ListTile(
            leading: const Icon(Icons.chat_outlined),
            title: Text(Loc.t('Text message', 'سادہ میسج')),
            onTap: () => Navigator.pop(ctx, 'text'),
          ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.print_outlined),
            title: Text(Loc.t('Print — receipt printer (thermal)', 'پرنٹ — رسید پرنٹر (تھرمل)')),
            subtitle: Text(Loc.t('Bluetooth / USB / network printer from Settings', 'Settings میں چنا ہوا بلوٹوتھ / USB / نیٹ ورک پرنٹر')),
            onTap: () => Navigator.pop(ctx, 'thermal'),
          ),
          ListTile(
            leading: const Icon(Icons.local_printshop_outlined),
            title: Text(Loc.t('Print — normal / Windows printer (PDF)', 'پرنٹ — عام / کمپیوٹر پرنٹر (PDF)')),
            onTap: () => Navigator.pop(ctx, 'printpdf'),
          ),
        ]),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'thermal') {
      final err = await PrinterService.instance.printText(await _receipt(v, pay));
      if (mounted) instToast(context, err ?? Loc.t('Sent to printer', 'پرنٹر کو بھیج دیا'));
      return;
    }
    if (choice == 'printpdf') {
      try {
        await Printing.layoutPdf(
          name: 'Receipt ${v.plan.planNo}',
          onLayout: (_) => InstPdf.receiptBytes(v, pay, remainingAfter: _remainingAfter(v, pay)),
        );
      } catch (e) {
        if (mounted) instToast(context, instErr(e));
      }
      return;
    }
    if (choice == 'pdf') {
      await InstPdf.sendReceipt(context, v, pay, remainingAfter: _remainingAfter(v, pay));
      return;
    }
    final text = await _receipt(v, pay);
    if (!mounted) return;
    await sendOnWhatsApp(context, phone: v.customerPhone, text: text);
  }

  /// A4 par plan ka poora kagaz (customer, zamin, saman, schedule, wasooliyan, shartein, dastakhat) — seedha printer.
  Future<void> _printStatement(PlanView v) async {
    try {
      await Printing.layoutPdf(name: 'Plan ${v.plan.planNo} - ${v.customerName}', onLayout: (_) => InstPdf.statementBytes(v));
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    }
  }

  Future<void> _remind(PlanView v) => remindPlan(context, v);

  Future<void> _receive(PlanView v) async {
    final st = v.status;
    final today = dayStart(DateTime.now());
    final suggest = st.dueNow > 0.5 ? st.dueNow : (st.next?.remaining ?? st.remaining);
    final fine = suggestedFine(status: st, lateFee: v.plan.lateFee, graceDays: v.plan.graceDays, today: today, finesAlreadyTaken: v.finesTaken);
    final res = await showDialog<_ReceiveResult>(
      context: context,
      builder: (_) => _ReceiveDialog(
          defaultAmount: suggest, max: st.remaining, suggestedFine: fine, allowDiscount: Session.isAdminOrManager),
    );
    if (res == null || !mounted) return;
    try {
      Future<int> save(bool allowDup) => InstPlanRepository.instance.receive(v.plan.id,
          amount: res.amount,
          fine: res.fine,
          method: res.method,
          note: res.note,
          discount: res.discount,
          paidAt: res.paidAt,
          allowRecentDuplicate: allowDup);
      int payId;
      try {
        payId = await save(false);
      } on DuplicateCollectionException catch (d) {
        if (!mounted) return;
        final again = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(Loc.t('Already received?', 'پہلے ہی وصول ہو چکا؟')),
            content: Text(Loc.t(
                '${instRs(d.amount)} was recorded on this plan a moment ago. Record it AGAIN only if the customer really paid twice.',
                '${instRs(d.amount)} اس پلان پر ابھی ابھی درج ہو چکا ہے۔ دوبارہ صرف تب درج کریں جب کسٹمر نے واقعی دو دفعہ دیا ہو۔')),
            actions: [
              FilledButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('No, don\'t save', 'نہیں، محفوظ نہ کریں'))),
              TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Yes, record again', 'ہاں، دوبارہ درج کریں'))),
            ],
          ),
        );
        if (again != true || !mounted) return;
        payId = await save(true);
      }
      await _reload();
      if (!mounted) return;
      final fresh = _v;
      final pay = fresh?.payments.where((x) => x.id == payId).firstOrNull;
      final send = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(Loc.t('Received', 'وصول ہو گیا')),
          content: Text('${instRs(res.amount + res.fine)}'
              '${res.discount > 0 ? '\n${Loc.t('Discount', 'رعایت')}: ${instRs(res.discount)}' : ''}'
              '\n${Loc.t('Remaining', 'باقی')}: ${instRs(fresh?.status.remaining ?? 0)}'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Close', 'بند'))),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, true),
              icon: const Icon(Icons.receipt_outlined),
              label: Text(Loc.t('Receipt — send / print', 'رسید — بھیجیں / پرنٹ')),
            ),
          ],
        ),
      );
      if (send == true && fresh != null && pay != null && mounted) await _sendReceipt(fresh, pay);
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    }
  }

  Future<void> _deletePayment(InstPayment pay) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Loc.t('Remove this payment?', 'یہ وصولی ہٹائیں؟')),
        content: Text('${instRs(pay.amount + pay.fine)} — ${_dt(pay.paidAt)}\n${Loc.t('Its cash entry will also be removed.', 'اس کی کیش انٹری بھی ہٹ جائے گی۔')}'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Cancel', 'منسوخ'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Remove', 'ہٹائیں'))),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await InstPlanRepository.instance.deletePayment(pay);
      await _reload();
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    }
  }

  Future<void> _menu(String action, PlanView v) async {
    if (action == 'thumb') return _thumb(v);
    if (action == 'exchange') {
      final ok = await showDialog<bool>(context: context, builder: (_) => _ExchangeDialog(v: v));
      if (ok == true) await _reload();
      return;
    }
    if (action == 'reschedule') {
      final ok = await showDialog<bool>(context: context, builder: (_) => _RescheduleDialog(v: v));
      if (ok == true) await _reload();
      return;
    }
    if (action == 'repossess') {
      final note = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(Loc.t('Take item back?', 'سامان واپس لیں؟')),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(Loc.t('Plan will close. Money already received stays in record.', 'پلان بند ہو جائے گا۔ وصول شدہ رقم ریکارڈ میں رہے گی۔')),
            const SizedBox(height: 10),
            TextField(controller: note, decoration: InputDecoration(hintText: Loc.t('Reason / condition of item', 'وجہ / سامان کی حالت'))),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Cancel', 'منسوخ'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Take back', 'واپس لیں'))),
          ],
        ),
      );
      if (ok != true) return;
      try {
        await InstPlanRepository.instance.repossess(v.plan.id, note: note.text);
        await _reload();
      } catch (e) {
        if (mounted) instToast(context, instErr(e));
      }
    } else if (action == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(Loc.t('Delete this plan?', 'یہ پلان حذف کریں؟')),
          content: Text(Loc.t('Only for a plan made by mistake. Item goes back to stock; the advance cash entry is removed.',
              'صرف غلطی سے بنا پلان۔ سامان اسٹاک میں واپس، ایڈوانس کی کیش انٹری ہٹ جائے گی۔')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Cancel', 'منسوخ'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Delete', 'حذف'))),
          ],
        ),
      );
      if (ok != true) return;
      try {
        await InstPlanRepository.instance.deletePlan(v.plan.id);
        if (mounted) Navigator.of(context).pop();
      } catch (e) {
        if (mounted) instToast(context, instErr(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final v = _v;
    return Scaffold(
      backgroundColor: p.bg,
      floatingActionButton: v != null && v.plan.isActive
          ? FloatingActionButton.extended(
              backgroundColor: p.gold,
              foregroundColor: const Color(0xFF0D1B4B),
              onPressed: () => _receive(v),
              icon: const Icon(Icons.payments_outlined),
              label: Text(Loc.t('Receive Qist', 'قسط وصول کریں')),
            )
          : null,
      body: Column(children: [
        instHeader(
          context,
          p,
          v == null ? Loc.t('Plan', 'پلان') : (v.itemTitle.isNotEmpty ? v.itemTitle : v.plan.planNo),
          v == null ? '' : '${v.plan.planNo}  •  ${v.customerName}  •  ${planStatusLabel(v.plan.status)}',
          actions: [
            if (v != null && v.plan.isActive)
              IconButton(
                  tooltip: Loc.t('Send reminder', 'یاد دہانی بھیجیں'),
                  icon: const Icon(Icons.notifications_active_outlined, color: Colors.white),
                  onPressed: () => _remind(v)),
            // Executive: header mein sirf yaad-dahani + ⋮; PDF / print / QR card menu mein (pehle 5 icon the).
            if (v != null)
              PopupMenuButton<String>(
                iconColor: Colors.white,
                onSelected: (a) {
                  switch (a) {
                    case 'pdf':
                      InstPdf.sendStatement(context, v);
                    case 'print':
                      _printStatement(v);
                    case 'card':
                      _card(v);
                    default:
                      _menu(a, v);
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(value: 'pdf', child: Text(Loc.t('PDF statement', 'PDF اسٹیٹمنٹ'))),
                  PopupMenuItem(value: 'print', child: Text(Loc.t('Print agreement / statement (A4)', 'اقرار نامہ / اسٹیٹمنٹ پرنٹ (A4)'))),
                  PopupMenuItem(value: 'card', child: Text(Loc.t('Customer QR card', 'کسٹمر QR کارڈ'))),
                  if (Session.isAdminOrManager) ...[
                  const PopupMenuDivider(),
                  PopupMenuItem(value: 'thumb', child: Text(Loc.t('Add thumb photo', 'انگوٹھے کی تصویر لگائیں'))),
                  if (v.plan.isActive) PopupMenuItem(value: 'exchange', child: Text(Loc.t('Exchange item', 'سامان بدلیں'))),
                  if (v.plan.isActive) PopupMenuItem(value: 'reschedule', child: Text(Loc.t('Change installments (reschedule)', 'قسطیں تبدیل کریں'))),
                  if (v.plan.isActive) PopupMenuItem(value: 'repossess', child: Text(Loc.t('Take item back', 'سامان واپس لیں'))),
                  if (Session.isAdmin) PopupMenuItem(value: 'delete', child: Text(Loc.t('Delete plan (mistake)', 'پلان حذف (غلطی)'))),
                  ],
                ],
              ),
          ],
        ),
        Expanded(
          child: !_loaded
              ? const Center(child: CircularProgressIndicator())
              : v == null
                  ? Center(child: Text(Loc.t('Plan not found.', 'پلان نہیں ملا۔'), style: TextStyle(color: p.textMuted)))
                  : RefreshIndicator(
                      onRefresh: _reload,
                      child: ListView(padding: const EdgeInsets.fromLTRB(16, 16, 16, 100), children: [
                        // PC: bayen customer + hisaab + wasooliyan, dayen qiston ka schedule.
                        ...deskSplit(context, [
                          _totals(p, v),
                          const SizedBox(height: 12),
                          _people(p, v),
                        ], [
                          instSectionTitle(p, Loc.t('SCHEDULE', 'قسطوں کا شیڈول')),
                          Container(
                            decoration: instCard(p),
                            child: Column(children: [for (final l in v.status.lines) _line(p, l, v)]),
                          ),
                        ], leftTail: [
                          instSectionTitle(p, Loc.t('PAYMENTS', 'وصولیاں')),
                          if (v.payments.isEmpty)
                            Text(Loc.t('No payment yet.', 'ابھی کوئی وصولی نہیں۔'), style: TextStyle(color: p.textMuted)),
                          for (final pay in v.payments) _payment(p, v, pay),
                        ]),
                        PlanSecuritiesSection(key: ValueKey('sec-${v.plan.id}-${v.plan.status}'), planId: v.plan.id, planActive: v.plan.isActive),
                        if (v.plan.note.isNotEmpty) ...[
                          instSectionTitle(p, Loc.t('NOTE', 'نوٹ')),
                          Text(v.plan.note, style: TextStyle(color: p.textDark)),
                        ],
                        const SizedBox(height: 8),
                        Text(
                          '${Loc.t('Created', 'بنایا')} ${_dt(v.plan.createdAt)}${v.plan.createdBy.isNotEmpty ? ' • ${v.plan.createdBy}' : ''}',
                          style: TextStyle(color: p.textMuted, fontSize: 11),
                        ),
                      ]),
                    ),
        ),
      ]),
    );
  }

  Widget _people(AppPalette p, PlanView v) {
    final it = v.item;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: instCard(p, 18),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          PartyAvatar(
            isCustomer: true,
            partyId: v.plan.customerId,
            name: v.customerName,
            radius: 32,
            onTap: () async {
              await showPartyPhotoSheet(context, isCustomer: true, partyId: v.plan.customerId);
              if (mounted) setState(() {});
            },
          ),
          const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstCustomerDetailScreen(customerId: v.plan.customerId)));
                await _reload();
              },
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(v.customerName, style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold, fontSize: 17)),
                if (v.customerPhone.isNotEmpty) Text(v.customerPhone, style: TextStyle(color: p.textMuted, fontSize: 12.5)),
              ]),
            ),
          ),
          if (v.customerPhone.isNotEmpty)
            IconButton(
              icon: Icon(Icons.call_outlined, color: p.teal),
              onPressed: () async {
                try {
                  await launchUrl(Uri(scheme: 'tel', path: v.customerPhone.replaceAll(RegExp(r'[^0-9+]'), '')));
                } catch (_) {}
              },
            ),
        ]),
        const Divider(height: 22),
        Row(children: [
          Icon(Icons.inventory_2_outlined, color: p.blue),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(v.itemTitle, style: TextStyle(color: p.textDark, fontWeight: FontWeight.w600)),
              if (it != null)
                for (final e in it.idValues.entries) Text('${e.key}: ${e.value}', style: TextStyle(color: p.textMuted, fontSize: 12)),
            ]),
          ),
        ]),
        if (_g.isNotEmpty) ...[
          const Divider(height: 22),
          Text(Loc.t('Guarantors', 'ضامن'), style: TextStyle(color: p.textMuted, fontSize: 12, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Wrap(spacing: 14, runSpacing: 10, children: [
            for (final g in _g)
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () async {
                  await Navigator.of(context)
                      .push(MaterialPageRoute(builder: (_) => InstGuarantorFormScreen(customerId: v.plan.customerId, existing: g)));
                  await _reload();
                },
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  KycAvatar(owner: 'g', id: g.id!, name: g.name, radius: 22),
                  const SizedBox(width: 8),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(g.name, style: TextStyle(color: p.textDark, fontWeight: FontWeight.w600)),
                    if (g.phone.isNotEmpty) Text(g.phone, style: TextStyle(color: p.textMuted, fontSize: 11.5)),
                  ]),
                ]),
              ),
          ]),
        ] else if (v.plan.isActive) ...[
          const Divider(height: 22),
          Text(Loc.t('No guarantor on this plan', 'اس پلان پر کوئی ضامن نہیں'), style: TextStyle(color: p.red, fontSize: 12.5)),
        ],
      ]),
    );
  }

  /// Executive (Dec 2026): navy card — baqi raqam sab se bari, progress, kitni qisten ada; phir agli / late patti;
  /// phir plan ka hisaab (naqd qeemat, advance, kul, qisten) saaf label ke saath.
  Widget _totals(AppPalette p, PlanView v) {
    final st = v.status;
    final total = v.advancePaid + st.installmentTotal;
    final received = st.paid + v.advancePaid;
    final pct = total <= 0 ? 0.0 : (received / total).clamp(0.0, 1.0);
    final linesPaid = st.lines.where((l) => l.remaining <= 0.5).length;
    final (chip, chipColor) = !v.plan.isActive
        ? (planStatusLabel(v.plan.status), const Color(0xFFC9CFE3))
        : st.overdue > 0.5
            ? (Loc.t('${st.daysLate} days late', '${st.daysLate} دن لیٹ'), const Color(0xFFFFC9C2))
            : (Loc.t('On time', 'وقت پر'), const Color(0xFFBFF0DD));
    Widget row(String k, String val, {bool strong = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 9),
          child: Row(children: [
            Expanded(child: Text(k, style: TextStyle(color: p.textMuted, fontSize: 13))),
            Text(val, style: TextStyle(color: strong ? p.navyInk : p.textDark, fontSize: 13.5, fontWeight: strong ? FontWeight.w800 : FontWeight.w600)),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(
          color: p.navy,
          borderRadius: BorderRadius.circular(18),
          border: Border(bottom: BorderSide(color: p.gold, width: 3)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(Loc.t('REMAINING', 'باقی'), style: TextStyle(color: p.goldLight, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
          const SizedBox(height: 2),
          Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Text(instRs(st.remaining), style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(color: Colors.white.withOpacity(0.12), borderRadius: BorderRadius.circular(20)),
              child: Text(chip, style: TextStyle(color: chipColor, fontSize: 12, fontWeight: FontWeight.w600)),
            ),
          ]),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: pct, minHeight: 8, backgroundColor: Colors.white.withOpacity(0.15), color: p.gold),
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(
              child: Text('${instRs(received)} ${Loc.t('received of', 'وصول، کل')} ${instRs(total)}',
                  style: const TextStyle(color: Color(0xFFC9CFE3), fontSize: 12)),
            ),
            Text(Loc.t('$linesPaid of ${st.lines.length} paid', '${st.lines.length} میں سے $linesPaid ادا'),
                style: const TextStyle(color: Color(0xFFC9CFE3), fontSize: 12)),
          ]),
        ]),
      ),
      if (v.plan.isActive && (st.overdue > 0.5 || st.next != null)) ...[
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          decoration: BoxDecoration(color: st.overdue > 0.5 ? p.flatCoralBg : p.flatTealBg, borderRadius: BorderRadius.circular(14)),
          child: Row(children: [
            Icon(st.overdue > 0.5 ? Icons.warning_amber_rounded : Icons.event_available,
                color: st.overdue > 0.5 ? p.flatCoralFg : p.flatTealFg),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                st.overdue > 0.5
                    ? Loc.t('Late: ${instRs(st.overdue)} (${st.overdueCount} qist, ${st.daysLate} days)',
                        'لیٹ: ${instRs(st.overdue)} (${st.overdueCount} قسط، ${st.daysLate} دن)')
                    : Loc.t('Next: ${instRs(st.next!.remaining)} on ${_d(st.next!.dueDate)}',
                        'اگلی: ${instRs(st.next!.remaining)} — ${_d(st.next!.dueDate)}'),
                style: TextStyle(color: st.overdue > 0.5 ? p.flatCoralFg : p.flatTealFg, fontWeight: FontWeight.w700),
              ),
            ),
          ]),
        ),
      ],
      instSectionTitle(p, Loc.t('PLAN', 'پلان')),
      Container(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        decoration: instCard(p),
        child: Column(children: [
          row(Loc.t('Cash price', 'نقد قیمت'), instRs(v.plan.cashPrice)),
          row(Loc.t('Advance', 'ایڈوانس'), instRs(v.plan.advance)),
          row(Loc.t('Total price', 'کل قیمت'), instRs(v.plan.totalPrice), strong: true),
          row(Loc.t('Installments', 'قسطیں'), '${v.plan.count} × ${freqLabel(v.plan.frequency)}'),
          if (v.finesTaken > 0) row(Loc.t('Fines', 'جرمانہ'), instRs(v.finesTaken)),
          if (v.discountGiven > 0) row(Loc.t('Discount', 'رعایت'), instRs(v.discountGiven)),
        ]),
      ),
      if (kShowProfitOutsideReports && Session.isAdminOrManager && v.plan.costPrice > 0)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(
            // Discount: qist mein ginti hoti hai magar paisa nahi aata — munafe se poora kam.
            '${Loc.t('Profit', 'منافع')}: ${instRs(planRealizedProfitOf(v.plan, v.payments) ?? 0)}'
            ' ${Loc.t('received of', 'وصول، کل')} ${instRs(v.plan.totalPrice - v.plan.costPrice - v.discountGiven)}',
            style: TextStyle(color: p.textMuted, fontSize: 11.5),
          ),
        ),
    ]);
  }

  /// Qist ki tareekh badlo (Admin / Manager, chalta plan, poori ada qist nahi).
  Future<void> _changeDue(PlanView v, ScheduleLine l) async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        helpText: Loc.t('New date for installment ${l.seq}', 'قسط ${l.seq} کی نئی تاریخ'),
        initialDate: DateTime.fromMillisecondsSinceEpoch(l.dueDate),
        firstDate: DateTime(now.year - 2),
        lastDate: DateTime(now.year + 5));
    if (d == null || !mounted) return;
    final isLast = l.seq >= v.status.lines.length;
    bool? shift = false;
    if (!isLast) {
      shift = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(Loc.t('Installment ${l.seq}: ${_d(d.millisecondsSinceEpoch)}', 'قسط ${l.seq}: ${_d(d.millisecondsSinceEpoch)}')),
          content: Text(Loc.t('Move the later installments by the same number of days too?',
              'کیا اس کے بعد والی قسطیں بھی اتنے ہی دن آگے / پیچھے کریں؟')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Only this one', 'صرف یہ'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('This + later ones', 'یہ + بعد والی'))),
          ],
        ),
      );
      if (shift == null) return;
    }
    try {
      await InstPlanRepository.instance.setDueDate(v.plan.id, l.seq, d.millisecondsSinceEpoch, shiftRest: shift == true);
      await _reload();
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    }
  }

  Widget _line(AppPalette p, ScheduleLine l, PlanView v) {
    final canEdit = v.plan.isActive && Session.isAdminOrManager && l.state != InstallmentState.paid;
    final (Color c, String label) = switch (l.state) {
      InstallmentState.paid => (p.teal, Loc.t('Paid', 'ادا')),
      InstallmentState.partial => (p.amber, Loc.t('Part paid', 'کچھ ادا')),
      InstallmentState.dueToday => (p.amber, Loc.t('Today', 'آج')),
      InstallmentState.overdue => (p.red, Loc.t('Late', 'لیٹ')),
      InstallmentState.upcoming => (p.textMuted, Loc.t('Upcoming', 'آنے والی')),
    };
    return InkWell(
      onTap: canEdit ? () => _changeDue(v, l) : null,
      child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.border.withOpacity(0.6)))),
      child: Row(children: [
        SizedBox(width: 30, child: Text('${l.seq}', style: TextStyle(color: p.textMuted, fontWeight: FontWeight.bold))),
        Expanded(child: Text(_d(l.dueDate), style: TextStyle(color: p.textDark))),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(instRs(l.amount), style: TextStyle(color: p.textDark, fontWeight: FontWeight.w600)),
          if (l.paid > 0.5 && l.state != InstallmentState.paid)
            Text('${Loc.t('paid', 'ادا')} ${instRs(l.paid)}', style: TextStyle(color: p.textMuted, fontSize: 11)),
        ]),
        const SizedBox(width: 10),
        Container(
          width: 78,
          padding: const EdgeInsets.symmetric(vertical: 3),
          decoration: BoxDecoration(color: c.withOpacity(0.12), borderRadius: BorderRadius.circular(8)),
          child: Text(label, textAlign: TextAlign.center, style: TextStyle(color: c, fontSize: 11, fontWeight: FontWeight.bold)),
        ),
      ]),
      ),
    );
  }

  Widget _payment(AppPalette p, PlanView v, InstPayment pay) => Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        decoration: instCard(p),
        child: Row(children: [
          Icon(
              pay.kind == payAdvance
                  ? Icons.savings_outlined
                  : (pay.kind == payDiscount ? Icons.local_offer_outlined : Icons.payments_outlined),
              color: pay.kind == payDiscount ? p.amber : p.teal),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(
                '${pay.kind == payAdvance ? Loc.t('Advance', 'ایڈوانس') : (pay.kind == payDiscount ? Loc.t('Discount', 'رعایت') : Loc.t('Qist', 'قسط'))}  ${instRs(pay.amount)}'
                '${pay.fine > 0 ? '  + ${Loc.t('fine', 'جرمانہ')} ${instRs(pay.fine)}' : ''}',
                style: TextStyle(color: p.textDark, fontWeight: FontWeight.w600),
              ),
              Text(
                '${_dt(pay.paidAt)}  •  ${pay.kind == payDiscount ? Loc.t('no cash', 'بغیر کیش') : (pay.method == 'bank' ? Loc.t('Bank', 'بینک') : Loc.t('Cash', 'کیش'))}'
                '${pay.receivedBy.isNotEmpty ? '  •  ${pay.receivedBy}' : ''}${pay.note.isNotEmpty ? '\n${pay.note}' : ''}',
                style: TextStyle(color: p.textMuted, fontSize: 11.5),
              ),
            ]),
          ),
          IconButton(
            tooltip: Loc.t('Receipt — WhatsApp / print', 'رسید — واٹس ایپ / پرنٹ'),
            icon: Icon(Icons.receipt_outlined, color: p.teal),
            onPressed: () => _sendReceipt(v, pay),
          ),
          if (Session.isAdminOrManager && pay.kind != payAdvance)
            IconButton(icon: Icon(Icons.delete_outline, color: p.textMuted), onPressed: () => _deletePayment(pay)),
        ]),
      );
}

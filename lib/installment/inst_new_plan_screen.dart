// Hissa: inst_plans_screen.dart (Dart `part`) — imports wahan hain. Nayi qist (plan) banana + picker.
part of 'inst_plans_screen.dart';

// ===================================================================== new plan

class NewInstallmentScreen extends StatefulWidget {
  final int? customerId;
  final int? itemId;
  const NewInstallmentScreen({super.key, this.customerId, this.itemId});

  @override
  State<NewInstallmentScreen> createState() => _NewInstallmentScreenState();
}

class _NewInstallmentScreenState extends State<NewInstallmentScreen> {
  static const _prefRound = 'inst_default_round';

  InstCustomerRow? _customer;
  List<Guarantor> _guarantors = const [];
  final Set<int> _gSel = {};
  InstItem? _item;

  final _cash = TextEditingController();
  final _advance = TextEditingController();
  /// Step 30: form hamesha Qist par; Naqd chunein to isi form se cash sale (customer, item, qeemat).
  bool _cashSale = false;
  final _count = TextEditingController(text: '12');
  final _lateFee = TextEditingController();
  final _grace = TextEditingController(); // form se hata diya: koi jurmana / riayat nahi
  final _note = TextEditingController();
  String _freq = freqMonthly;
  int _roundTo = 10;
  String _advanceMethod = 'cash';
  late int _firstDue = dayStart(addMonthsClamped(DateTime.now(), 1));
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    for (final c in [_cash, _advance, _count, _lateFee, _grace, _note]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _init() async {
    try {
      final sp = await SharedPreferences.getInstance();
      _roundTo = sp.getInt(_prefRound) ?? _roundTo;
    } catch (_) {}
    await PartyPhotoStore.instance.ensureLoaded();
    await KycPhotoStore.instance.ensureLoaded();
    if (widget.customerId != null) {
      final rows = await InstRepository.instance.listCustomers();
      final c = rows.where((r) => r.id == widget.customerId).firstOrNull;
      if (c != null) await _setCustomer(c);
    }
    if (widget.itemId != null) {
      final items = await InstRepository.instance.items(status: itemInStock);
      final it = items.where((i) => i.id == widget.itemId).firstOrNull;
      if (it != null) _setItem(it);
    }
    if (mounted) setState(() {});
  }

  Future<void> _setCustomer(InstCustomerRow c) async {
    final g = await InstRepository.instance.guarantors(c.id);
    if (!mounted) return;
    setState(() {
      _customer = c;
      _guarantors = g;
      _gSel
        ..clear()
        ..addAll(g.map((x) => x.id!));
    });
  }

  void _setItem(InstItem it) {
    setState(() {
      _item = it;
      // Khareed ke waqt likhi qist qeemat khud bhar do (dukaandar badal sakta hai). Na likhi ho to khaali.
      if (it.instPrice > 0) _cash.text = instPlain(it.instPrice);
    });
  }

  Future<void> _reloadCustomer() async {
    final c = _customer;
    if (c == null) return;
    final rows = await InstRepository.instance.listCustomers();
    final fresh = rows.where((r) => r.id == c.id).firstOrNull;
    if (fresh == null) return;
    final keep = Set<int>.of(_gSel);
    final known = _guarantors.map((g) => g.id!).toSet();
    await _setCustomer(fresh);
    if (!mounted) return;
    // Naya bana guarantor khud select; purane jo hataye the wo hate rahein.
    setState(() {
      final all = _guarantors.map((g) => g.id!).toSet();
      _gSel
        ..clear()
        ..addAll(keep.intersection(all))
        ..addAll(all.difference(known));
    });
  }

  /// Step 29: dukaandar seedha qist par sale price likhta hai (advance samet) — us mein munafa shamil hai, upar se
  /// koi munafa nahi lagta. Asal munafa = sale price − khareed (item ki cost), reports isi se nikalti hain.
  String get _effMode => profitFixed;
  double get _effProfit => 0;

  PlanQuote? _quote() {
    try {
      return quotePlan(
        cashPrice: instParse(_cash.text),
        advance: instParse(_advance.text),
        profitMode: _effMode,
        profitValue: _effProfit,
        count: int.tryParse(_count.text.trim()) ?? 0,
        roundTo: _roundTo,
        frequency: _freq,
      );
    } catch (_) {
      return null;
    }
  }

  String? _quoteError() {
    try {
      quotePlan(
        cashPrice: instParse(_cash.text),
        advance: instParse(_advance.text),
        profitMode: _effMode,
        profitValue: _effProfit,
        count: int.tryParse(_count.text.trim()) ?? 0,
        roundTo: _roundTo,
        frequency: _freq,
      );
      return null;
    } catch (e) {
      return instErr(e);
    }
  }

  // ---------------------------------------------------------------- pickers

  Future<void> _pickCustomer() async {
    final rows = await InstRepository.instance.listCustomers();
    if (!mounted) return;
    final picked = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _PickerSheet<InstCustomerRow>(
        title: Loc.t('Choose customer', 'کسٹمر چنیں'),
        items: rows,
        matches: (r, q) => r.matches(q),
        addLabel: Loc.t('New customer', 'نیا کسٹمر'),
        tile: (r) => ListTile(
          leading: PartyAvatar(isCustomer: true, partyId: r.id, name: r.name),
          title: Text(r.name),
          subtitle: Text([if (r.profile?.cnic.isNotEmpty ?? false) r.profile!.cnic, if (r.phone.isNotEmpty) r.phone].join('  •  ')),
        ),
      ),
    );
    if (!mounted || picked == null) return;
    if (picked == _PickerSheet.addNew) {
      final id = await Navigator.of(context).push<int>(MaterialPageRoute(builder: (_) => const InstCustomerFormScreen()));
      if (id == null) return;
      final fresh = (await InstRepository.instance.listCustomers()).where((r) => r.id == id).firstOrNull;
      if (fresh != null) await _setCustomer(fresh);
      return;
    }
    if (picked is InstCustomerRow) await _setCustomer(picked);
  }

  /// Dabbe ka barcode / IMEI scan => stock ka wahi piece chun lo.
  Future<void> _scanItem() async {
    final items = await InstRepository.instance.items(status: itemInStock);
    if (!mounted) return;
    final it = await scanStockItem(context, items);
    if (it != null && mounted) _setItem(it);
  }

  Future<void> _pickItem() async {
    final items = await InstRepository.instance.items(status: itemInStock);
    final cats = {for (final c in await InstRepository.instance.categories()) c.id: c.name};
    if (!mounted) return;
    final picked = await showModalBottomSheet<Object>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _PickerSheet<InstItem>(
        title: Loc.t('Choose item (in stock)', 'سامان چنیں (اسٹاک میں)'),
        items: items,
        matches: (i, q) => i.matches(q),
        addLabel: Loc.t('Add item to stock', 'اسٹاک میں نیا سامان'),
        tile: (i) => ListTile(
          title: Text(i.title.isEmpty ? i.model : i.title),
          // Qeemat nahi dikhate (customer saath baitha hota hai) — sirf naam, category, pehchan number.
          subtitle: Text([cats[i.categoryId] ?? '', if (i.primaryId.isNotEmpty) i.primaryId].join('  •  ')),
        ),
      ),
    );
    if (!mounted || picked == null) return;
    if (picked == _PickerSheet.addNew) {
      final catList = await InstRepository.instance.categories();
      if (!mounted) return;
      if (catList.isEmpty) {
        instToast(context, Loc.t('Add a category first.', 'پہلے کیٹیگری بنائیں۔'));
        return;
      }
      final before = (await InstRepository.instance.items()).map((i) => i.id).toSet();
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstItemFormScreen(categories: catList)));
      final after = await InstRepository.instance.items(status: itemInStock);
      final added = after.where((i) => !before.contains(i.id)).firstOrNull;
      if (added != null) _setItem(added);
      return;
    }
    if (picked is InstItem) _setItem(picked);
  }

  Future<void> _pickFirstDue() async {
    final init = DateTime.fromMillisecondsSinceEpoch(_firstDue);
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context, initialDate: init, firstDate: DateTime(now.year - 1), lastDate: DateTime(now.year + 2));
    if (d != null) setState(() => _firstDue = dayStart(d));
  }

  // ---------------------------------------------------------------- save

  /// Naqd sale isi form se (Step 30): customer ikhtiyari, piece aur qeemat zaroori. Ban kar us ki raseed khulti hai.
  Future<void> _saveCash() async {
    if (_saving) return;
    final it = _item;
    if (it == null || it.id == null) return instToast(context, Loc.t('Choose an item.', 'سامان چنیں۔'));
    final price = instParse(_cash.text);
    if (price <= 0) return instToast(context, Loc.t('Write the price.', 'قیمت لکھیں۔'));
    if (!await instLossCheck(context, price: price, cost: it.costPrice) || !mounted) return;
    final c = _customer;
    setState(() => _saving = true);
    try {
      final id = await InstCashSaleRepository.instance.sell(
        itemId: it.id!,
        price: price,
        customerId: c?.id,
        customerName: c?.name ?? '',
        phone: c?.phone ?? '',
        method: _advanceMethod,
      );
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => InstCashSaleDetailScreen(saleId: id)));
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        instToast(context, instErr(e));
      }
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final c = _customer;
    final it = _item;
    if (c == null) return instToast(context, Loc.t('Choose a customer.', 'کسٹمر چنیں۔'));
    if (it == null) return instToast(context, Loc.t('Choose an item.', 'سامان چنیں۔'));
    final qErr = _quoteError();
    if (qErr != null) return instToast(context, qErr);
    final q = _quote()!;
    if (!await instRiskCheck(context, c.id, guarantorIds: [for (final id in _gSel) id])) return; // blacklist / saman wapas / zamin
    if (!mounted) return;
    if (!await instLossCheck(context, price: q.totalPrice, cost: it.costPrice) || !mounted) return;

    // Kaghzat / tasveerein ki kami: rokte nahi, poochte hain.
    final issues = <String>[];
    if (PartyPhotoStore.instance.pathFor(true, c.id) == null) issues.add(Loc.t('Customer photo is missing', 'کسٹمر کی تصویر نہیں'));
    if (c.profile == null || cnicDigits(c.profile!.cnic).length != 13) issues.add(Loc.t('Customer CNIC is missing', 'کسٹمر کا شناختی کارڈ نمبر نہیں'));
    if (_gSel.isEmpty) issues.add(Loc.t('No guarantor selected', 'کوئی ضامن نہیں چنا'));
    for (final g in _guarantors.where((g) => _gSel.contains(g.id))) {
      if (KycPhotoStore.instance.pathFor('g', g.id!, KycPhotoStore.photo) == null) {
        issues.add(Loc.t('Photo missing: ${g.name}', 'تصویر نہیں: ${g.name}'));
      }
    }
    if (issues.isNotEmpty) {
      final go = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(Loc.t('Missing documents', 'کاغذات کی کمی')),
          content: Text(issues.map((e) => '•  $e').join('\n')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Go back', 'واپس'))),
            TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Save anyway', 'پھر بھی محفوظ'))),
          ],
        ),
      );
      if (go != true || !mounted) return;
    }

    // Step 32: tasdeeq ki jagah iqrar nama — khulasa + sharait + customer / zamin ke dastakhat (tab / mobile par).
    final gNames = [for (final g in _guarantors.where((g) => _gSel.contains(g.id))) g.name];
    final sign = await Navigator.of(context).push<AgreementSignResult>(MaterialPageRoute(
        builder: (_) => InstAgreementSignScreen(
              customerName: c.name,
              guarantorName: gNames.isEmpty ? null : gNames.first,
              summary: [
                '${c.name} — ${it.title.isEmpty ? it.model : it.title}',
                '${Loc.t('Total price', 'کل قیمت')}: ${instRs(q.totalPrice)}',
                if (q.advance > 0) '${Loc.t('Advance now', 'ابھی ایڈوانس')}: ${instRs(q.advance)}',
                '${q.count} × ${instRs(q.each)}${q.last != q.each ? ' (${Loc.t('last', 'آخری')} ${instRs(q.last)})' : ''}',
                '${Loc.t('First due', 'پہلی قسط')}: ${_d(_firstDue)}',
              ],
            )));
    if (sign == null || !mounted) return;

    setState(() => _saving = true);
    try {
      final id = await InstPlanRepository.instance.createPlan(
        customerId: c.id,
        itemId: it.id!,
        guarantorIds: _gSel.toList(),
        cashPrice: q.cashPrice,
        advance: q.advance,
        advanceMethod: _advanceMethod,
        profitMode: _effMode,
        profitValue: _effProfit,
        count: q.count,
        frequency: _freq,
        firstDueDate: _firstDue,
        roundTo: _roundTo,
        lateFee: instParse(_lateFee.text),
        graceDays: int.tryParse(_grace.text.trim()) ?? 0,
        note: _note.text,
      );
      try {
        final sp = await SharedPreferences.getInstance();
        await sp.setInt(_prefRound, _roundTo);
      } catch (_) {}
      // Dastakhat plan ke saath (sync bhi hote hain, PDF mein chhapte hain).
      try {
        final kyc = KycPhotoStore.instance;
        if (sign.customerSig != null) await kyc.saveFrom(sign.customerSig!, owner: 'p', id: id, kind: planSignCustomer);
        if (sign.guarantorSig != null) await kyc.saveFrom(sign.guarantorSig!, owner: 'p', id: id, kind: planSignGuarantor);
        if (sign.customerThumb != null) await kyc.saveFrom(sign.customerThumb!, owner: 'p', id: id, kind: planThumbCustomer);
        if (sign.guarantorThumb != null) await kyc.saveFrom(sign.guarantorThumb!, owner: 'p', id: id, kind: planThumbGuarantor);
      } catch (_) {}
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => InstPlanDetailScreen(planId: id)));
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        instToast(context, instErr(e));
      }
    }
  }

  // ---------------------------------------------------------------- UI

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final q = _quote();
    final err = _quoteError();
    final money = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    void re(_) => setState(() {});
    Widget gap() => const SizedBox(height: 12);
    final deskTwo = isDesktopWide(context);
    final leftCol = <Widget>[
            instSectionTitle(p, Loc.t('1. CUSTOMER', '1۔ کسٹمر')),
            _customerCard(p),
            if (_customer != null && !_cashSale) ...[
              instSectionTitle(p, Loc.t('GUARANTORS', 'ضامن')),
              _guarantorCard(p),
            ],
            instSectionTitle(p, Loc.t('2. ITEM', '2۔ سامان')),
            _itemCard(p),
    ];
    final rightCol = <Widget>[
            if (_cashSale) ...[
              instSectionTitle(p, Loc.t('3. PRICE', '3۔ قیمت')),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: instCard(p),
                child: Column(children: [
                  TextField(
                      controller: _cash,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: money,
                      onChanged: re,
                      decoration: instDeco(p, Loc.t('Cash sale price', 'نقد فروخت قیمت'))),
                  const SizedBox(height: 10),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: 'cash', label: Text(Loc.t('Cash', 'کیش'))),
                      ButtonSegment(value: 'bank', label: Text(Loc.t('Bank', 'بینک'))),
                    ],
                    selected: {_advanceMethod},
                    onSelectionChanged: (s) => setState(() => _advanceMethod = s.first),
                  ),
                  if (kShowProfitOutsideReports && Session.isAdminOrManager && (_item?.costPrice ?? 0) > 0 && instParse(_cash.text) > 0) ...[
                    const SizedBox(height: 10),
                    Row(children: [
                      Expanded(child: Text(Loc.t('Profit (sale − purchase)', 'منافع (فروخت − خرید)'), style: TextStyle(color: p.textMuted))),
                      Text(instRs(instParse(_cash.text) - _item!.costPrice),
                          style: TextStyle(color: instParse(_cash.text) >= _item!.costPrice ? p.teal : p.red, fontWeight: FontWeight.bold)),
                    ]),
                  ],
                ]),
              ),
              const SizedBox(height: 20),
              instPrimaryButton(
                p,
                _saving ? Loc.t('Saving...', 'محفوظ ہو رہا ہے...') : Loc.t('Save cash sale', 'نقد سیل محفوظ کریں'),
                _saving ? null : _saveCash,
                icon: Icons.point_of_sale,
              ),
            ] else ...[
            instSectionTitle(p, Loc.t('3. PLAN', '3۔ پلان')),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: instCard(p),
              child: Column(children: [
                TextField(
                    controller: _cash,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: money,
                    onChanged: re,
                    decoration: instDeco(p, Loc.t('Sale price (on installment)', 'قسط پر فروخت قیمت'))),
                gap(),
                TextField(
                    controller: _advance,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    inputFormatters: money,
                    onChanged: re,
                    decoration: instDeco(p, Loc.t('Advance (down payment)', 'ایڈوانس'))),
                if (instParse(_advance.text) > 0) ...[
                  const SizedBox(height: 8),
                  SegmentedButton<String>(
                    segments: [
                      ButtonSegment(value: 'cash', label: Text(Loc.t('Cash', 'کیش'))),
                      ButtonSegment(value: 'bank', label: Text(Loc.t('Bank', 'بینک'))),
                    ],
                    selected: {_advanceMethod},
                    onSelectionChanged: (s) => setState(() => _advanceMethod = s.first),
                  ),
                ],
                gap(),
                Row(children: [
                  Expanded(
                    child: TextField(
                      controller: _count,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: re,
                      decoration: instDeco(p, Loc.t('No. of installments', 'قسطوں کی تعداد')),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      value: _freq,
                      isExpanded: true,
                      decoration: instDeco(p, Loc.t('Every', 'ہر')),
                      items: [for (final f in planFrequencies) DropdownMenuItem(value: f, child: Text(freqLabel(f)))],
                      onChanged: (v) {
                        if (v != null) setState(() => _freq = v);
                      },
                    ),
                  ),
                ]),
                gap(),
                InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: _pickFirstDue,
                  child: InputDecorator(
                    decoration: instDeco(p, Loc.t('First installment date', 'پہلی قسط کی تاریخ'), suffix: const Icon(Icons.event)),
                    child: Text(_d(_firstDue), style: TextStyle(color: p.textDark, fontSize: 15)),
                  ),
                ),
                gap(),
                DropdownButtonFormField<int>(
                  value: _roundTo,
                  decoration: instDeco(p, Loc.t('Round installment to', 'قسط کو گول کریں')),
                  items: [
                    for (final r in const [1, 10, 50, 100, 500])
                      DropdownMenuItem(value: r, child: Text(r == 1 ? Loc.t('No rounding', 'گول نہیں') : 'Rs $r')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _roundTo = v);
                  },
                ),
              ]),
            ),
            instSectionTitle(p, Loc.t('SUMMARY', 'خلاصہ')),
            _summary(p, q, err),
            const SizedBox(height: 20),
            instPrimaryButton(
              p,
              _saving ? Loc.t('Saving...', 'محفوظ ہو رہا ہے...') : Loc.t('Create installment plan', 'قسط پلان بنائیں'),
              _saving ? null : _save,
              icon: Icons.add_card,
            ),
            ],
    ];
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, _cashSale ? Loc.t('Cash Sale', 'نقد سیل') : Loc.t('New Installment', 'نئی قسط'),
            Loc.t('Customer → item → plan', 'کسٹمر ← سامان ← پلان')),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 40), children: [
            const SizedBox(height: 8),
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, icon: const Icon(Icons.add_card), label: Text(Loc.t('Installment', 'قسط'))),
                ButtonSegment(value: true, icon: const Icon(Icons.point_of_sale), label: Text(Loc.t('Cash sale', 'نقد سیل'))),
              ],
              selected: {_cashSale},
              onSelectionChanged: (v) => setState(() => _cashSale = v.first),
            ),
            // PC: bayen kaun / kya (customer, zamin, saman), dayen plan + khulasa + button — scroll kam.
            if (deskTwo)
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: leftCol)),
                const SizedBox(width: 20),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rightCol)),
              ])
            else ...[...leftCol, ...rightCol],
          ]),
        ),
      ]),
    );
  }

  Widget _customerCard(AppPalette p) {
    final c = _customer;
    if (c == null) {
      return OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        icon: const Icon(Icons.person_search),
        label: Text(Loc.t('Choose customer', 'کسٹمر چنیں')),
        onPressed: _pickCustomer,
      );
    }
    final hasPhoto = PartyPhotoStore.instance.pathFor(true, c.id) != null;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: instCard(p),
      child: Row(children: [
        Column(children: [
          PartyAvatar(
            isCustomer: true,
            partyId: c.id,
            name: c.name,
            radius: 30,
            onTap: () async {
              await showPartyPhotoSheet(context, isCustomer: true, partyId: c.id);
              if (mounted) setState(() {});
            },
          ),
          if (!hasPhoto)
            Text(Loc.t('Tap for snap', 'تصویر لیں'), style: TextStyle(color: p.red, fontSize: 10.5, fontWeight: FontWeight.bold)),
        ]),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.name, style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold, fontSize: 16)),
            if (c.profile?.fatherName.isNotEmpty ?? false)
              Text('${Loc.t('s/o', 'ولد')} ${c.profile!.fatherName}', style: TextStyle(color: p.textMuted, fontSize: 12)),
            Text(
              c.profile?.cnic.isNotEmpty ?? false ? c.profile!.cnic : Loc.t('No CNIC', 'شناختی کارڈ نہیں'),
              style: TextStyle(color: (c.profile?.cnic.isNotEmpty ?? false) ? p.textMuted : p.red, fontSize: 12),
            ),
          ]),
        ),
        TextButton(onPressed: _pickCustomer, child: Text(Loc.t('Change', 'بدلیں'))),
      ]),
    );
  }

  Widget _guarantorCard(AppPalette p) {
    final c = _customer!;
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: instCard(p),
      child: Column(children: [
        if (_guarantors.isEmpty)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Row(children: [
              Icon(Icons.warning_amber_rounded, color: p.red),
              const SizedBox(width: 8),
              Expanded(child: Text(Loc.t('This customer has no guarantor.', 'اس کسٹمر کا کوئی ضامن نہیں۔'), style: TextStyle(color: p.textDark))),
            ]),
          ),
        for (final g in _guarantors)
          CheckboxListTile(
            value: _gSel.contains(g.id),
            onChanged: (v) => setState(() => v == true ? _gSel.add(g.id!) : _gSel.remove(g.id)),
            secondary: InkWell(
              customBorder: const CircleBorder(),
              onTap: () async {
                await Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => InstGuarantorFormScreen(customerId: c.id, existing: g)));
                await _reloadCustomer();
              },
              child: KycAvatar(owner: 'g', id: g.id!, name: g.name),
            ),
            title: Text(g.name),
            subtitle: Text(
              [
                if (g.relation.isNotEmpty) g.relation,
                if (KycPhotoStore.instance.pathFor('g', g.id!, KycPhotoStore.photo) == null) Loc.t('no photo — tap picture', 'تصویر نہیں — تصویر دبائیں'),
              ].join('  •  '),
              style: TextStyle(
                  color: KycPhotoStore.instance.pathFor('g', g.id!, KycPhotoStore.photo) == null ? p.red : p.textMuted, fontSize: 12),
            ),
          ),
        TextButton.icon(
          icon: const Icon(Icons.person_add_alt),
          label: Text(Loc.t('Add guarantor (with photo)', 'ضامن شامل کریں (تصویر کے ساتھ)')),
          onPressed: () async {
            await Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstGuarantorFormScreen(customerId: c.id)));
            await _reloadCustomer();
          },
        ),
      ]),
    );
  }

  Widget _itemCard(AppPalette p) {
    final it = _item;
    if (it == null) {
      final choose = OutlinedButton.icon(
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
        icon: const Icon(Icons.inventory_2_outlined),
        label: Text(Loc.t('Choose item from stock', 'اسٹاک سے سامان چنیں')),
        onPressed: _pickItem,
      );
      if (!instHasCamera) return choose; // PC: list ke search mein USB scanner / IMEI likhein
      return Row(children: [
        Expanded(child: choose),
        const SizedBox(width: 10),
        SizedBox(
          height: 56,
          child: FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: p.teal),
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(Loc.t('Scan', 'اسکین')),
            onPressed: _scanItem,
          ),
        ),
      ]);
    }
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: instCard(p),
      child: Row(children: [
        Icon(Icons.inventory_2_outlined, color: p.blue, size: 30),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(it.title.isEmpty ? it.model : it.title, style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold, fontSize: 15.5)),
            if (it.primaryId.isNotEmpty) Text(it.primaryId, style: TextStyle(color: p.textMuted, fontSize: 12)),
            // Khareed qeemat yahan nahi (customer ke saamne screen hoti hai).
          ]),
        ),
        TextButton(onPressed: _pickItem, child: Text(Loc.t('Change', 'بدلیں'))),
      ]),
    );
  }

  Widget _summary(AppPalette p, PlanQuote? q, String? err) {
    if (q == null) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: instCard(p),
        child: Text(err ?? '', style: TextStyle(color: p.textMuted)),
      );
    }
    Widget line(String a, String b, {Color? c, bool bold = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(color: p.textMuted))),
            Text(b, style: TextStyle(color: c ?? p.textDark, fontWeight: bold ? FontWeight.bold : FontWeight.w600, fontSize: bold ? 16 : 14)),
          ]),
        );
    final cost = _item?.costPrice ?? 0;
    final dates = [for (var i = 0; i < q.count; i++) dueDateOf(_firstDue, _freq, i)];
    // Executive (Dec 2026): navy card — har qist ki raqam sab se bari, phir kul / advance / tareekhen.
    Widget cell(String a, String b, {bool gold = false}) => Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(a, style: const TextStyle(color: Color(0xFFC9CFE3), fontSize: 11)),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(b, style: TextStyle(color: gold ? p.goldLight : Colors.white, fontWeight: FontWeight.w700, fontSize: 14)),
            ),
          ]),
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Container(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        decoration: BoxDecoration(color: p.navy, borderRadius: BorderRadius.circular(16), border: Border(bottom: BorderSide(color: p.gold, width: 3))),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${freqLabel(_freq).toUpperCase()} ${Loc.t('INSTALLMENT', 'قسط')}',
              style: TextStyle(color: p.goldLight, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.6)),
          const SizedBox(height: 2),
          Text(instRs(q.each), style: const TextStyle(color: Colors.white, fontSize: 30, fontWeight: FontWeight.w800)),
          Text(
            '× ${q.count}${q.last != q.each ? '  •  ${Loc.t('last', 'آخری')} ${instRs(q.last)}' : ''}  •  ${_d(dates.first)} → ${_d(dates.last)}',
            style: const TextStyle(color: Color(0xFFC9CFE3), fontSize: 12.5),
          ),
          const SizedBox(height: 12),
          Container(height: 1, color: Colors.white.withOpacity(0.15)),
          const SizedBox(height: 10),
          Row(children: [
            cell(Loc.t('Sale price', 'فروخت قیمت'), instRs(q.totalPrice), gold: true),
            cell(Loc.t('Advance', 'ایڈوانس'), instRs(q.advance)),
            cell(Loc.t('In installments', 'قسطوں میں'), instRs(q.installmentTotal)),
          ]),
        ]),
      ),
      if (kShowProfitOutsideReports && Session.isAdminOrManager && cost > 0)
        Container(
          margin: const EdgeInsets.only(top: 8),
          padding: const EdgeInsets.all(12),
          decoration: instCard(p),
          child: Column(children: [
            line(Loc.t('Purchase (cost)', 'خرید'), instRs(cost)),
            line(Loc.t('Profit (sale − purchase)', 'منافع (فروخت − خرید)'), instRs(q.totalPrice - cost),
                c: q.totalPrice >= cost ? p.teal : p.red),
          ]),
        ),
    ]);
  }
}

/// Search wali list (customer / item chunne ke liye). "Naya" dabane par [addNew] wapas.
class _PickerSheet<T> extends StatefulWidget {
  static const addNew = '__add_new__';
  final String title;
  final List<T> items;
  final bool Function(T, String) matches;
  final Widget Function(T) tile;
  final String addLabel;
  const _PickerSheet({super.key, required this.title, required this.items, required this.matches, required this.tile, required this.addLabel});

  @override
  State<_PickerSheet<T>> createState() => _PickerSheetState<T>();
}

class _PickerSheetState<T> extends State<_PickerSheet<T>> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final list = widget.items.where((e) => widget.matches(e, _q)).toList();
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.8,
          child: Column(children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(children: [
                Expanded(child: Text(widget.title, style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold, fontSize: 17))),
                TextButton.icon(
                  icon: const Icon(Icons.add),
                  label: Text(widget.addLabel),
                  onPressed: () => Navigator.pop(context, _PickerSheet.addNew),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                autofocus: true,
                onChanged: (v) => setState(() => _q = v),
                decoration: instDeco(p, Loc.t('Search', 'تلاش'), suffix: const Icon(Icons.search)),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: list.isEmpty
                  ? Center(child: Text(Loc.t('Nothing found.', 'کچھ نہیں ملا۔'), style: TextStyle(color: p.textMuted)))
                  : ListView.builder(
                      itemCount: list.length,
                      itemBuilder: (_, i) => InkWell(onTap: () => Navigator.pop(context, list[i]), child: widget.tile(list[i])),
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}

// Hissa: inst_plans_screen.dart (Dart `part`) — imports wahan hain. Wasooli / reschedule / exchange dialogs.
part of 'inst_plans_screen.dart';

// ===================================================================== receive dialog

class _ReceiveResult {
  final double amount;
  final double fine;
  final String method;
  final String note;
  final double discount;
  final int paidAt; // Step 30: wasooli ki tareekh (pichhli tareekh bhi)
  const _ReceiveResult(this.amount, this.fine, this.method, this.note, this.paidAt, [this.discount = 0]);
}

class _ReceiveDialog extends StatefulWidget {
  final double defaultAmount;
  final double max;
  final double suggestedFine;

  /// Admin / Manager: poori adaigi par chhoot.
  final bool allowDiscount;
  const _ReceiveDialog({required this.defaultAmount, required this.max, required this.suggestedFine, this.allowDiscount = false});

  @override
  State<_ReceiveDialog> createState() => _ReceiveDialogState();
}

class _ReceiveDialogState extends State<_ReceiveDialog> {
  late final _amount = TextEditingController(text: instPlain(widget.defaultAmount.clamp(0, widget.max).toDouble()));
  late final _fine = TextEditingController(text: widget.suggestedFine > 0 ? instPlain(widget.suggestedFine) : '');
  final _note = TextEditingController();
  final _discount = TextEditingController();
  String _method = 'cash';
  String? _error;
  bool _settle = false;
  int _paidAt = DateTime.now().millisecondsSinceEpoch;

  /// Wasooli ki tareekh: aaj (abhi ka waqt) ya pichhli koi tareekh (us din 12 baje). Aage ki tareekh nahi.
  Future<void> _pickPaid() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        initialDate: DateTime.fromMillisecondsSinceEpoch(_paidAt),
        firstDate: DateTime(now.year - 2),
        lastDate: now);
    if (d == null) return;
    final today = d.year == now.year && d.month == now.month && d.day == now.day;
    setState(() => _paidAt = today ? now.millisecondsSinceEpoch : DateTime(d.year, d.month, d.day, 12).millisecondsSinceEpoch);
  }

  @override
  void dispose() {
    for (final c in [_amount, _fine, _note, _discount]) {
      c.dispose();
    }
    super.dispose();
  }

  /// Poora hisaab: raqam = baqi − discount (discount badle to raqam bhi).
  void _fillSettle() {
    final d = instParse(_discount.text).clamp(0, widget.max).toDouble();
    _amount.text = instPlain(widget.max - d);
  }

  void _ok() {
    final a = instParse(_amount.text);
    final f = instParse(_fine.text);
    final d = widget.allowDiscount ? instParse(_discount.text) : 0.0;
    if (a <= 0 && f <= 0 && d <= 0) return setState(() => _error = Loc.t('Enter amount', 'رقم لکھیں'));
    if (a + d > widget.max + 0.5) {
      return setState(() => _error = Loc.t('Amount + discount more than remaining (${instRs(widget.max)})',
          'رقم + رعایت باقی (${instRs(widget.max)}) سے زیادہ'));
    }
    Navigator.pop(context, _ReceiveResult(a, f, _method, _note.text, _paidAt, d));
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final money = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];
    return AlertDialog(
      title: Text(Loc.t('Receive installment', 'قسط وصول کریں')),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(
            controller: _amount,
            autofocus: true,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: money,
            onChanged: (_) => setState(() {}),
            style: TextStyle(color: p.navyInk, fontSize: 22, fontWeight: FontWeight.w800),
            decoration: instDeco(p, Loc.t('Amount', 'رقم')).copyWith(prefixText: 'Rs '),
          ),
          const SizedBox(height: 8),
          // Executive: jaldi chunne ke button — 1 qist / 2 qist / poora baqi.
          Wrap(spacing: 6, runSpacing: 6, children: [
            for (final (label, val) in <(String, double)>[
              if (widget.defaultAmount > 0.5) (Loc.t('1 qist', '1 قسط'), widget.defaultAmount),
              if (widget.defaultAmount > 0.5 && widget.defaultAmount * 2 < widget.max - 0.5) (Loc.t('2 qist', '2 قسط'), widget.defaultAmount * 2),
              (Loc.t('Full', 'پورا'), widget.max),
            ])
              ChoiceChip(
                label: Text('$label ${instRs(val)}'),
                selected: (instParse(_amount.text) - val).abs() < 0.5,
                onSelected: (_) => setState(() => _amount.text = instPlain(val)),
              ),
          ]),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
            decoration: BoxDecoration(color: p.navy, borderRadius: BorderRadius.circular(12)),
            child: Row(children: [
              Expanded(
                child: Text(Loc.t('Remaining after this', 'اس کے بعد باقی'),
                    style: const TextStyle(color: Color(0xFFC9CFE3), fontSize: 12.5)),
              ),
              Text(
                instRs((widget.max - instParse(_amount.text) - (widget.allowDiscount ? instParse(_discount.text) : 0)).clamp(0, widget.max).toDouble()),
                style: TextStyle(color: p.goldLight, fontWeight: FontWeight.w800, fontSize: 15),
              ),
            ]),
          ),
          if (widget.allowDiscount) ...[
            const SizedBox(height: 8),
            CheckboxListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: _settle,
              title: Text(Loc.t('Full settlement (pay all remaining)', 'پورا حساب (سارا باقی ایک ساتھ)')),
              onChanged: (v) => setState(() {
                _settle = v == true;
                if (_settle) {
                  _fillSettle();
                } else {
                  _discount.clear();
                }
              }),
            ),
            if (_settle) ...[
              TextField(
                controller: _discount,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                inputFormatters: money,
                onChanged: (_) => setState(_fillSettle),
                decoration: instDeco(p, Loc.t('Discount', 'رعایت (ڈسکاؤنٹ)')),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '${Loc.t('Customer pays', 'کسٹمر دے گا')}: ${instRs(instParse(_amount.text))}'
                    '${instParse(_discount.text) > 0 ? '  •  ${Loc.t('discount', 'رعایت')} ${instRs(instParse(_discount.text))}' : ''}',
                    style: TextStyle(color: p.teal, fontWeight: FontWeight.bold, fontSize: 12.5),
                  ),
                ),
              ),
            ],
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _fine,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: money,
            decoration: instDeco(p, Loc.t('Late fine (optional)', 'لیٹ جرمانہ (اختیاری)')),
          ),
          if (widget.suggestedFine > 0)
            Align(
              alignment: Alignment.centerLeft,
              child: Text('${Loc.t('Suggested', 'تجویز')}: ${instRs(widget.suggestedFine)}', style: TextStyle(color: p.red, fontSize: 11.5)),
            ),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'cash', label: Text(Loc.t('Cash', 'کیش'))),
              ButtonSegment(value: 'bank', label: Text(Loc.t('Bank', 'بینک'))),
            ],
            selected: {_method},
            onSelectionChanged: (s) => setState(() => _method = s.first),
          ),
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: _pickPaid,
            child: InputDecorator(
              decoration: instDeco(p, Loc.t('Received on', 'وصولی کی تاریخ'), suffix: const Icon(Icons.event)),
              child: Text(_d(_paidAt), style: TextStyle(color: p.textDark, fontSize: 15)),
            ),
          ),
          const SizedBox(height: 10),
          TextField(controller: _note, decoration: instDeco(p, Loc.t('Note', 'نوٹ'))),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: p.red))),
        ]),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(Loc.t('Cancel', 'منسوخ'))),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: p.gold, foregroundColor: const Color(0xFF0D1B4B)),
          onPressed: _ok,
          child: Text('${Loc.t('Receive', 'وصول')} ${instRs(instParse(_amount.text))}', style: const TextStyle(fontWeight: FontWeight.w800)),
        ),
      ],
    );
  }
}


/// Qisten badalna (Step 17): customer ki halat ke mutabiq baqi raqam nayi qiston mein. Preview ke saath.
class _RescheduleDialog extends StatefulWidget {
  final PlanView v;
  const _RescheduleDialog({required this.v});
  @override
  State<_RescheduleDialog> createState() => _RescheduleDialogState();
}

class _RescheduleDialogState extends State<_RescheduleDialog> {
  final _count = TextEditingController();
  final _extra = TextEditingController();
  final _note = TextEditingController();
  late String _freq = widget.v.plan.frequency;
  late int _first;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final st = widget.v.status;
    final unpaid = st.lines.where((l) => l.remaining > 0.5).length;
    _count.text = '${unpaid < 1 ? 1 : unpaid}';
    final now = DateTime.now();
    final nx = st.next?.dueDate ?? 0;
    _first = nx > dayStart(now) ? nx : dayStart(addMonthsClamped(now, 1));
  }

  @override
  void dispose() {
    _count.dispose();
    _extra.dispose();
    _note.dispose();
    super.dispose();
  }

  double get _paid =>
      widget.v.payments.where((x) => x.kind == payInstallment || x.kind == payDiscount).fold<double>(0, (a, x) => a + x.amount);

  (List<(int, double)>?, String?) _preview() {
    try {
      final lines = rescheduleLines(
        schedule: widget.v.schedule,
        paid: _paid,
        count: int.tryParse(_count.text.trim()) ?? 0,
        firstDue: _first,
        frequency: _freq,
        extra: double.tryParse(_extra.text.trim().isEmpty ? '0' : _extra.text.trim()) ?? -1,
        roundTo: widget.v.plan.roundTo,
      );
      return (lines, null);
    } catch (e) {
      return (null, instErr(e));
    }
  }

  Future<void> _pick() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        initialDate: DateTime.fromMillisecondsSinceEpoch(_first),
        firstDate: DateTime(now.year - 1),
        lastDate: DateTime(now.year + 3));
    if (d != null) setState(() => _first = dayStart(d));
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await InstPlanRepository.instance.reschedule(widget.v.plan.id,
          count: int.tryParse(_count.text.trim()) ?? 0,
          firstDue: _first,
          frequency: _freq,
          extra: double.tryParse(_extra.text.trim().isEmpty ? '0' : _extra.text.trim()) ?? -1,
          note: _note.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        instToast(context, instErr(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final (lines, err) = _preview();
    final kept = lines == null ? 0 : lines.length - (int.tryParse(_count.text.trim()) ?? 0);
    final newLines = lines == null ? const <(int, double)>[] : lines.sublist(kept < 0 ? 0 : kept);
    return AlertDialog(
      title: Text(Loc.t('Change installments', 'قسطیں تبدیل کریں')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${Loc.t('Remaining', 'باقی')}: Rs ${widget.v.status.remaining.round()}  •  '
                '${Loc.t('Paid', 'ادا')}: Rs ${_paid.round()}'),
            const SizedBox(height: 10),
            Row(children: [
              Expanded(
                child: TextField(
                  controller: _count,
                  keyboardType: TextInputType.number,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(labelText: Loc.t('New installments', 'نئی قسطیں')),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  value: _freq,
                  isExpanded: true,
                  decoration: InputDecoration(labelText: Loc.t('Every', 'ہر')),
                  items: [for (final f in planFrequencies) DropdownMenuItem(value: f, child: Text(freqLabel(f)))],
                  onChanged: (f) => setState(() => _freq = f ?? _freq),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            ListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              leading: const Icon(Icons.event),
              title: Text('${Loc.t('First new installment', 'پہلی نئی قسط')}: ${_d(_first)}'),
              onTap: _pick,
            ),
            TextField(
              controller: _extra,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                  labelText: Loc.t('Extra charge (optional)', 'اضافی چارج (اختیاری)'),
                  helperText: Loc.t('Added to remaining and counted as profit', 'باقی میں جمع، منافع شمار ہو گا')),
              onChanged: (_) => setState(() {}),
            ),
            TextField(controller: _note, decoration: InputDecoration(labelText: Loc.t('Reason', 'وجہ'))),
            const SizedBox(height: 12),
            if (err != null)
              Text(err, style: const TextStyle(color: Colors.red))
            else ...[
              Text(Loc.t('New schedule', 'نیا شیڈول'), style: const TextStyle(fontWeight: FontWeight.bold)),
              for (var i = 0; i < newLines.length; i++)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(children: [
                    Expanded(child: Text('${i + 1}.  ${_d(newLines[i].$1)}')),
                    Text('Rs ${newLines[i].$2.round()}'),
                  ]),
                ),
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: Text(Loc.t('Cancel', 'منسوخ'))),
        TextButton(
            onPressed: _saving || err != null ? null : _save,
            child: Text(_saving ? '...' : Loc.t('Save', 'محفوظ کریں'))),
      ],
    );
  }
}


/// Saman badalna (Step 24): naya piece (stock se), qeemat ka farq, nayi qisten. Preview ke saath.
class _ExchangeDialog extends StatefulWidget {
  final PlanView v;
  const _ExchangeDialog({required this.v});
  @override
  State<_ExchangeDialog> createState() => _ExchangeDialogState();
}

class _ExchangeDialogState extends State<_ExchangeDialog> {
  List<InstItem> _stock = const [];
  InstItem? _item;
  final _q = TextEditingController();
  final _diff = TextEditingController();
  final _count = TextEditingController();
  final _note = TextEditingController();
  late int _first;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final st = widget.v.status;
    final unpaid = st.lines.where((l) => l.remaining > 0.5).length;
    _count.text = '${unpaid < 1 ? 1 : unpaid}';
    final now = DateTime.now();
    final nx = st.next?.dueDate ?? 0;
    _first = nx > dayStart(now) ? nx : dayStart(addMonthsClamped(now, 1));
    InstRepository.instance.items(status: itemInStock).then((l) {
      if (mounted) setState(() => _stock = l);
    });
  }

  @override
  void dispose() {
    _q.dispose();
    _diff.dispose();
    _count.dispose();
    _note.dispose();
    super.dispose();
  }

  double get _paid =>
      widget.v.payments.where((x) => x.kind == payInstallment || x.kind == payDiscount).fold<double>(0, (a, x) => a + x.amount);

  double get _diffValue {
    final t = _diff.text.trim().replaceAll(',', '');
    return double.tryParse(t.isEmpty ? '0' : t) ?? double.nan;
  }

  void _pick(InstItem it) {
    final oldPrice = (widget.v.item?.cashPrice ?? 0) > 0 ? widget.v.item!.cashPrice : widget.v.plan.cashPrice;
    setState(() {
      _item = it;
      _diff.text = instPlain(it.cashPrice - oldPrice);
    });
  }

  (List<(int, double)>?, String?) _preview() {
    if (_item == null) return (null, Loc.t('Choose the new item.', 'نیا سامان چنیں۔'));
    try {
      return (
        rescheduleLines(
          schedule: widget.v.schedule,
          paid: _paid,
          count: int.tryParse(_count.text.trim()) ?? 0,
          firstDue: _first,
          frequency: widget.v.plan.frequency,
          extra: _diffValue,
          roundTo: widget.v.plan.roundTo,
        ),
        null
      );
    } catch (e) {
      return (null, instErr(e));
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
        context: context,
        initialDate: DateTime.fromMillisecondsSinceEpoch(_first),
        firstDate: DateTime(now.year - 1),
        lastDate: DateTime(now.year + 3));
    if (d != null) setState(() => _first = dayStart(d));
  }

  Future<void> _save() async {
    final it = _item;
    if (_saving || it == null) return;
    setState(() => _saving = true);
    try {
      await InstPlanRepository.instance.exchange(widget.v.plan.id,
          newItemId: it.id!,
          priceDiff: _diffValue,
          count: int.tryParse(_count.text.trim()) ?? 0,
          firstDue: _first,
          note: _note.text);
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        instToast(context, instErr(e));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final (lines, err) = _preview();
    final n = int.tryParse(_count.text.trim()) ?? 0;
    final fresh = lines == null || n <= 0 || n > lines.length ? const <(int, double)>[] : lines.sublist(lines.length - n);
    final q = _q.text.trim();
    final matches = q.isEmpty ? _stock.take(6).toList() : _stock.where((i) => i.matches(q)).take(8).toList();
    return AlertDialog(
      title: Text(Loc.t('Exchange item', 'سامان بدلیں')),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${Loc.t('Old', 'پرانا')}: ${widget.v.itemTitle}  •  ${Loc.t('Remaining', 'باقی')} ${instRs(widget.v.status.remaining)}'),
            const SizedBox(height: 8),
            if (_item == null) ...[
              TextField(
                controller: _q,
                decoration: InputDecoration(
                    prefixIcon: const Icon(Icons.search), labelText: Loc.t('New item: model / IMEI', 'نیا سامان: ماڈل / IMEI')),
                onChanged: (_) => setState(() {}),
              ),
              for (final it in matches)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(it.title.isEmpty ? it.model : it.title),
                  subtitle: Text([it.primaryId, if (it.cashPrice > 0) instRs(it.cashPrice)].where((x) => x.isNotEmpty).join('  •  ')),
                  onTap: () => _pick(it),
                ),
              if (_stock.isEmpty) Text(Loc.t('No item in stock.', 'اسٹاک میں کوئی سامان نہیں۔')),
            ] else ...[
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.swap_horiz),
                title: Text('${Loc.t('New', 'نیا')}: ${_item!.title.isEmpty ? _item!.model : _item!.title}',
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(_item!.primaryId),
                trailing: TextButton(onPressed: () => setState(() => _item = null), child: Text(Loc.t('Change', 'بدلیں'))),
              ),
              TextField(
                controller: _diff,
                keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
                decoration: InputDecoration(
                    labelText: Loc.t('Price difference (+ costlier / - cheaper)', 'قیمت کا فرق (+ مہنگا / - سستا)')),
                onChanged: (_) => setState(() {}),
              ),
              TextField(
                controller: _count,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(labelText: Loc.t('Installments for the rest', 'باقی کی قسطیں')),
                onChanged: (_) => setState(() {}),
              ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                leading: const Icon(Icons.event),
                title: Text('${Loc.t('First new installment', 'پہلی نئی قسط')}: ${_d(_first)}'),
                onTap: _pickDate,
              ),
              TextField(controller: _note, decoration: InputDecoration(labelText: Loc.t('Reason', 'وجہ'))),
              const SizedBox(height: 10),
              if (err != null)
                Text(err, style: const TextStyle(color: Colors.red))
              else ...[
                Text(Loc.t('New schedule', 'نیا شیڈول'), style: const TextStyle(fontWeight: FontWeight.bold)),
                for (var i = 0; i < fresh.length; i++)
                  Row(children: [Expanded(child: Text('${i + 1}.  ${_d(fresh[i].$1)}')), Text('Rs ${fresh[i].$2.round()}')]),
              ],
            ],
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: Text(Loc.t('Cancel', 'منسوخ'))),
        TextButton(onPressed: _saving || err != null ? null : _save, child: Text(Loc.t('Exchange', 'بدلیں'))),
      ],
    );
  }
}

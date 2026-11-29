import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/session.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_models.dart';
import 'inst_repository.dart';
import 'inst_scan.dart';
import 'inst_ui.dart';

// Stock ki physical ginti (stock count / audit): dukaan mein pare pieces scan (IMEI / serial) ya tick karein; app
// batati hai kitne mile, kaun se GUM hain (system mein stock, dukaan mein nahi) aur kaun se scan "system mein nahi"
// (stock mein darj hi nahi). Ginti adhoori chhor kar app band ho jaye to wapas wahin se (is device par yaad).
// Sirf dekhna / report — kisi piece ki haalat khud nahi badalti.

// ================================================================== pure (test/stock_count_test.dart)

class StockCountSummary {
  final int total;
  final int found;
  final List<InstItem> missing;
  final double totalCost;
  final double missingCost;
  const StockCountSummary({required this.total, required this.found, required this.missing, required this.totalCost, required this.missingCost});
  bool get complete => missing.isEmpty;
}

StockCountSummary stockCountSummary(List<InstItem> inStock, Set<int> foundIds) {
  final missing = inStock.where((i) => !foundIds.contains(i.id)).toList();
  final total = inStock.fold(0.0, (a, i) => a + i.costPrice);
  final miss = missing.fold(0.0, (a, i) => a + i.costPrice);
  return StockCountSummary(
    total: inStock.length,
    found: inStock.length - missing.length,
    missing: missing,
    totalCost: (total * 100).round() / 100,
    missingCost: (miss * 100).round() / 100,
  );
}

/// Ginti ki report (WhatsApp / copy ke liye saada text).
String stockCountReport(StockCountSummary s, {required List<String> extras, required String shop, required DateTime at, bool showCost = true}) {
  final b = StringBuffer()
    ..writeln('${Loc.t('Stock count', 'اسٹاک گنتی')} — $shop')
    ..writeln('${at.day}/${at.month}/${at.year} ${at.hour}:${at.minute.toString().padLeft(2, '0')}')
    ..writeln('${Loc.t('Found', 'ملے')}: ${s.found} / ${s.total}');
  if (s.missing.isNotEmpty) {
    b.writeln('${Loc.t('Missing', 'گم')}: ${s.missing.length}${showCost ? ' (${instRs(s.missingCost)})' : ''}');
    for (final i in s.missing) {
      b.writeln('• ${i.title}${i.primaryId.isEmpty ? '' : ' — ${i.primaryId}'}');
    }
  }
  if (extras.isNotEmpty) {
    b.writeln('${Loc.t('Scanned but not in stock', 'اسکین ہوا مگر اسٹاک میں نہیں')}: ${extras.length}');
    for (final e in extras) {
      b.writeln('• $e');
    }
  }
  return b.toString().trim();
}

// ================================================================== screen

class InstStockCountScreen extends StatefulWidget {
  const InstStockCountScreen({super.key});
  @override
  State<InstStockCountScreen> createState() => _InstStockCountScreenState();
}

class _InstStockCountScreenState extends State<InstStockCountScreen> {
  static const _prefFound = 'stock_count_found_ids';
  static const _prefExtra = 'stock_count_extras';

  final _q = TextEditingController();
  final _focus = FocusNode();
  List<InstItem> _items = const [];
  final Set<int> _found = {};
  final List<String> _extras = [];
  bool _onlyMissing = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _q.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final items = (await InstRepository.instance.items(status: itemInStock)).toList();
    final p = await SharedPreferences.getInstance();
    final ids = items.map((i) => i.id).toSet();
    final saved = (p.getStringList(_prefFound) ?? const []).map(int.tryParse).whereType<int>().where(ids.contains);
    if (!mounted) return;
    setState(() {
      _items = items;
      _found
        ..clear()
        ..addAll(saved);
      _extras
        ..clear()
        ..addAll(p.getStringList(_prefExtra) ?? const []);
      _loaded = true;
    });
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_prefFound, [for (final i in _found) '$i']);
    await p.setStringList(_prefExtra, _extras);
  }

  void _toggle(InstItem it, bool on) {
    setState(() => on ? _found.add(it.id!) : _found.remove(it.id));
    _save();
  }

  /// Scan / likha hua code: stock ka piece => "mila"; warna "system mein nahi" list.
  void _hit(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return;
    final m = matchScan(_items, scanCandidates(text));
    _q.clear();
    if (m.isNotEmpty) {
      final it = m.first;
      final already = _found.contains(it.id);
      setState(() => _found.add(it.id!));
      instToast(context, already ? '${Loc.t('Already counted', 'پہلے گنا جا چکا')}: ${it.title}' : '✓ ${it.title}');
    } else {
      if (!_extras.contains(text)) setState(() => _extras.add(text));
      instToast(context, '${Loc.t('Not in stock', 'اسٹاک میں نہیں')}: $text');
    }
    _save();
    _focus.requestFocus();
  }

  Future<void> _camera() async {
    final code = await Navigator.of(context).push<String>(MaterialPageRoute(
        builder: (_) => InstBarcodeScanPage(
              accept: (_) => true,
              hint: Loc.t('Scan each piece\'s IMEI / serial', 'ہر پیس کا IMEI / سیریل اسکین کریں'),
            )));
    if (code != null && mounted) _hit(code);
  }

  Future<void> _reset() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        content: Text(Loc.t('Start a new count? Current ticks will be cleared.', 'نئی گنتی شروع کریں؟ موجودہ نشان ہٹ جائیں گے۔')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('No', 'نہیں'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Yes', 'ہاں'))),
        ],
      ),
    );
    if (ok != true) return;
    setState(() {
      _found.clear();
      _extras.clear();
    });
    await _save();
    await _load();
  }

  Future<void> _copyReport(StockCountSummary s) async {
    final text = stockCountReport(s,
        extras: _extras, shop: Loc.t('Shop', 'دکان'), at: DateTime.now(), showCost: Session.isAdminOrManager);
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) instToast(context, Loc.t('Report copied — paste in WhatsApp.', 'رپورٹ کاپی ہو گئی — واٹس ایپ میں پیسٹ کریں۔'));
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final s = stockCountSummary(_items, _found);
    final shown = _items.where((i) => (!_onlyMissing || !_found.contains(i.id)) && i.matches(_q.text)).toList();
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('Stock Count', 'اسٹاک گنتی'), Loc.t('Physical check of stock', 'اسٹاک کی اصل گنتی'), actions: [
          IconButton(
              tooltip: Loc.t('Copy report', 'رپورٹ کاپی'),
              icon: const Icon(Icons.copy_all_outlined, color: Colors.white),
              onPressed: () => _copyReport(s)),
          IconButton(tooltip: Loc.t('New count', 'نئی گنتی'), icon: const Icon(Icons.restart_alt, color: Colors.white), onPressed: _reset),
        ]),
        if (_loaded)
          Container(
            margin: const EdgeInsets.fromLTRB(14, 12, 14, 4),
            padding: const EdgeInsets.all(12),
            decoration: instCard(p),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${Loc.t('Found', 'ملے')}: ${s.found} / ${s.total}',
                      style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold, fontSize: 16)),
                  Text(
                      '${Loc.t('Missing', 'گم')}: ${s.missing.length}'
                      '${Session.isAdminOrManager && s.missing.isNotEmpty ? ' (${instRs(s.missingCost)})' : ''}'
                      '${_extras.isEmpty ? '' : ' • ${Loc.t('Not in system', 'سسٹم میں نہیں')}: ${_extras.length}'}',
                      style: TextStyle(color: s.missing.isEmpty ? p.teal : p.red, fontSize: 13)),
                ]),
              ),
              if (instHasCamera)
                FilledButton.icon(onPressed: _camera, icon: const Icon(Icons.qr_code_scanner), label: Text(Loc.t('Scan', 'اسکین'))),
            ]),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 6, 14, 4),
          child: TextField(
            controller: _q,
            focusNode: _focus,
            autofocus: !instHasCamera,
            onChanged: (_) => setState(() {}),
            onSubmitted: _hit,
            decoration: InputDecoration(
              prefixIcon: const Icon(Icons.search),
              hintText: Loc.t('Scan with USB scanner / type IMEI, then Enter', 'USB اسکینر سے اسکین / IMEI لکھ کر Enter'),
              border: const OutlineInputBorder(),
              isDense: true,
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(children: [
            Checkbox(value: _onlyMissing, onChanged: (v) => setState(() => _onlyMissing = v ?? false)),
            Text(Loc.t('Show only missing', 'صرف گم والے'), style: TextStyle(color: p.textDark)),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 16), children: [
            for (final it in shown)
              CheckboxListTile(
                value: _found.contains(it.id),
                onChanged: (v) => _toggle(it, v == true),
                title: Text(it.title, style: TextStyle(color: p.textDark)),
                subtitle: Text(it.primaryId, style: TextStyle(color: p.textMuted, fontSize: 12)),
              ),
            if (_extras.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 12, 8, 4),
                child: Text(Loc.t('Scanned but not in stock (check / add purchase)', 'اسکین ہوا مگر اسٹاک میں نہیں (چیک کریں / خریداری ڈالیں)'),
                    style: TextStyle(color: p.orange, fontWeight: FontWeight.w600)),
              ),
              for (final e in _extras)
                ListTile(
                  dense: true,
                  leading: Icon(Icons.help_outline, color: p.orange),
                  title: Text(e, style: TextStyle(color: p.textDark)),
                  trailing: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () {
                      setState(() => _extras.remove(e));
                      _save();
                    },
                  ),
                ),
            ],
            if (_loaded && _items.isEmpty)
              Padding(padding: const EdgeInsets.all(16), child: Text(Loc.t('No stock.', 'اسٹاک نہیں۔'), style: TextStyle(color: p.textMuted))),
          ]),
        ),
      ]),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/session.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_period_lock.dart';
import 'inst_ui.dart';

/// Reports → Mahina Band. Admin pichhle mahine tak hisaab band karta hai; kholna wajah ke sath (audit).
class InstPeriodLockScreen extends StatefulWidget {
  const InstPeriodLockScreen({super.key});
  @override
  State<InstPeriodLockScreen> createState() => _InstPeriodLockScreenState();
}

class _InstPeriodLockScreenState extends State<InstPeriodLockScreen> {
  int _until = 0;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final u = await InstPeriodLock.lockedUntil();
    if (mounted) setState(() => _until = u);
  }

  Future<String?> _reason() async {
    final c = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Loc.t('Why open the closed period?', 'بند حساب کیوں کھول رہے ہیں؟')),
        content: TextField(controller: c, autofocus: true, decoration: InputDecoration(hintText: Loc.t('Reason', 'وجہ'))),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Cancel', 'منسوخ'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Open', 'کھولیں'))),
        ],
      ),
    );
    return ok == true ? c.text.trim() : null;
  }

  Future<void> _set(int until) async {
    var reason = '';
    if (until < _until) {
      final r = await _reason();
      if (r == null) return;
      reason = r;
    } else {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(Loc.t('Close accounts?', 'حساب بند کریں؟')),
          content: Text(Loc.t(
              'Nothing dated on or before ${InstPeriodLock.label(until)} can be added, changed or deleted on any phone.',
              '${InstPeriodLock.label(until)} تک کی کوئی وصولی، سیل، خرید یا ادائیگی کسی بھی فون پر نہ بنے گی، نہ بدلے گی، نہ ڈیلیٹ ہو گی۔')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Cancel', 'منسوخ'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Close', 'بند کریں'))),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _busy = true);
    try {
      await InstPeriodLock.setLock(until, reason: reason);
      await _load();
      if (mounted) instToast(context, Loc.t('Saved.', 'محفوظ۔'));
    } catch (e) {
      if (mounted) instToast(context, instErr(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final now = DateTime.now();
    final months = [for (var i = 1; i <= 12; i++) DateTime(now.year, now.month - i, 1)];
    final admin = Session.isAdmin;
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('Close Month', 'مہینہ بند'),
            Loc.t('Lock old months so reports cannot change', 'پرانے مہینے بند تاکہ رپورٹ نہ بدلے')),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: ListView(padding: const EdgeInsets.all(14), children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: instCard(p),
              child: Row(children: [
                Icon(_until > 0 ? Icons.lock : Icons.lock_open, color: _until > 0 ? p.teal : p.textMuted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                      _until > 0
                          ? Loc.t('Closed up to ${InstPeriodLock.label(_until)}', '${InstPeriodLock.label(_until)} تک بند')
                          : Loc.t('Nothing is closed yet', 'ابھی کچھ بند نہیں'),
                      style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold)),
                ),
                if (admin && _until > 0)
                  TextButton(onPressed: _busy ? null : () => _set(0), child: Text(Loc.t('Open all', 'سب کھولیں'))),
              ]),
            ),
            const SizedBox(height: 12),
            if (!admin)
              Text(Loc.t('Only Admin can close or open months.', 'صرف ایڈمن مہینہ بند / کھول سکتا ہے۔'),
                  style: TextStyle(color: p.textMuted)),
            if (admin)
              for (final m in months)
                Card(
                  child: ListTile(
                    leading: Icon(instIsLocked(m.millisecondsSinceEpoch, _until) ? Icons.lock : Icons.calendar_month,
                        color: instIsLocked(m.millisecondsSinceEpoch, _until) ? p.teal : p.textMuted),
                    title: Text(DateFormat('MMMM yyyy').format(m)),
                    trailing: Text(
                        instIsLocked(m.millisecondsSinceEpoch, _until)
                            ? Loc.t('Closed', 'بند')
                            : Loc.t('Close up to here', 'یہاں تک بند'),
                        style: TextStyle(color: p.navy, fontWeight: FontWeight.w600)),
                    onTap: _busy ? null : () => _set(instLockEndOfMonth(m)),
                  ),
                ),
          ]),
        ),
      ]),
    );
  }
}

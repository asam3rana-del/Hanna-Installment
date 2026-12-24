import 'package:flutter/material.dart';

import '../db/app_database.dart';
import '../db/user_repository.dart';
import '../models/misc_entities.dart';
import '../services/credit_guard.dart';
import '../services/demo_mode.dart';
import '../services/payment_info.dart';
import '../services/credit_override_policy.dart';
import '../services/staff_auth.dart';
import '../services/app_lock.dart';
import '../services/biometric.dart';
import '../services/printer_service.dart';
import '../services/usb_printer.dart';
import '../utils/escpos.dart';
import '../services/session.dart';
import '../theme/theme_manager.dart';
import '../utils/due_days.dart';
import '../utils/desktop_layout.dart';
import '../utils/loc.dart';
import '../utils/stock_policy.dart';
import '../utils/password_hasher.dart';
import '../widgets/menu_row.dart';
import '../widgets/premium_header.dart';
import '../widgets/role_guard.dart';
import '../widgets/sync_section.dart';
import '../sync/sync_repository.dart';
import '../license/license_screen.dart';
import 'about_screen.dart';
import 'backup_export_screen.dart';
import 'cash_screen.dart';
import 'expense_screen.dart';
import 'login_screen.dart';
import 'recycle_bin_screen.dart';
import 'shop_rent_screen.dart';
import 'user_management_screen.dart';
import 'utility_bills_screen.dart';
import 'workers_screen.dart';
import '../services/permissions.dart';
import '../widgets/permission_guard.dart';
import '../installment/shop_logo.dart';
import '../installment/inst_update.dart';
import '../license/license_core.dart';
import '../license/license_service.dart';
import '../app_info.dart';
import 'package:url_launcher/url_launcher.dart';
import '../installment/inst_report_screens.dart';
import 'dart:io' as io;

/// Receipt footer / address / currency / tax fields Kotlin mein user ke kehne par hata di gayi thin — yahan bhi nahi
/// (stored receipt_footer value print par ab bhi parha jata hai, jaisa Kotlin mein).
/// Mirrors SettingsActivity.kt (pehla hissa): Shop Info, Login method, Update Login,
/// Language, Manage Users, Logout.
/// Login method: password / fingerprint / both / none. Dark mode switch.
/// Printer (Phase 12) done — Bluetooth 58/80mm. Cloud Sync (Phase 10): `SyncSection` (Sync Now / Setup / History).
/// OTP login (Phase 10): login method 'otp'. Backup row: BackupExportScreen (admin/manager).

/// Hanna Installment: grocery POS ki settings (sale par stock, credit limit) chhupi hain. Wapas chahiye to true.
const bool _posFeatures = false;

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _repo = UserRepository.instance;
  final _shopName = TextEditingController();
  final _shopOwner = TextEditingController();
  final _shopPhone = TextEditingController();
  final _paymentInfo = TextEditingController(); // Raast / JazzCash / bank — reminders ke neeche
  final _dueDays = TextEditingController(); // default udhaar muddat (din)
  final _newUsername = TextEditingController();
  final _newPassword = TextEditingController();
  String _loginMethod = 'password';
  String _headerShop = 'My Shop'; // Kotlin loadHeaderShopName: saved shop_name, warna "My Shop"
  String _printerName = '';
  int _dots = EscPos.defaultDotsWidth;
  bool _safePrint = false;
  bool _allowShort = true;
  bool _compatPrint = false;
  bool _testing = false;
  String? _logoPath; // Step 31: dukaan ka logo (PDF / receipt)
  String? _payQrPath; // dukaan ka JazzCash / Easypaisa QR (receipt par "Scan to pay")
  LicenseStatus? _licStatus; // License card ke liye
  LicenseInfo? _licInfo;
  String _licDevice = '';

  @override
  void initState() {
    super.initState();
    _load();
    ShopLogo.path().then((v) {
      if (mounted) setState(() => _logoPath = v);
    });
    ShopPayQr.path().then((v) {
      if (mounted) setState(() => _payQrPath = v);
    });
    Permissions.refresh().then((_) {
      if (mounted) setState(() {});
    });
    _loadLicense();
  }

  Future<void> _loadLicense() async {
    try {
      final st = await LicenseService.instance.check();
      final dev = await LicenseService.instance.deviceCode();
      if (!mounted) return;
      setState(() {
        _licStatus = st;
        _licInfo = LicenseService.instance.info;
        _licDevice = formatDeviceCode(dev);
      });
    } catch (_) {}
  }

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String _date(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

  /// Settings ke neeche wale sections ki chhoti heading (sona rang patti + bare harf).
  Widget _section(String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 10, 4, 10),
        child: Row(children: [
          Container(width: 4, height: 18, decoration: BoxDecoration(color: ThemeManager.palette.gold, borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 10),
          Text(text.toUpperCase(),
              style: TextStyle(fontWeight: FontWeight.w700, letterSpacing: 1.6, fontSize: 13, color: ThemeManager.palette.textMuted)),
        ]),
      );

  /// Gol kinare wala safaid card, andar ListTile jaisi line (icon dabba + title + subtitle + >).
  Widget _tileCard({required IconData icon, required Color color, required String title, required List<String> lines, VoidCallback? onTap}) =>
      Card(
        margin: const EdgeInsets.only(bottom: 14),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(children: [
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                      begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [ThemeManager.palette.navyLight, ThemeManager.palette.navy]),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(color: ThemeManager.palette.gold.withOpacity(0.55)),
                ),
                child: Icon(icon, color: color == ThemeManager.palette.red || color == ThemeManager.palette.orange ? color : ThemeManager.palette.gold),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17)),
                  for (final l in lines)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(l, style: TextStyle(color: ThemeManager.palette.textMuted, fontSize: 13.5)),
                    ),
                ]),
              ),
              if (onTap != null) Icon(Icons.chevron_right, color: ThemeManager.palette.textMuted),
            ]),
          ),
        ),
      );

  Widget _licenseCard() {
    final st = _licStatus;
    final info = _licInfo;
    final ok = st == LicenseStatus.active || st == LicenseStatus.expiringSoon;
    final title = st == null
        ? Loc.t('License', 'لائسنس')
        : switch (st) {
            LicenseStatus.active => Loc.t('Licensed', 'لائسنس فعال'),
            LicenseStatus.expiringSoon => Loc.t('License ending soon', 'لائسنس جلد ختم'),
            LicenseStatus.expired => Loc.t('License expired', 'لائسنس ختم ہو گیا'),
            _ => Loc.t('Not licensed', 'لائسنس نہیں'),
          };
    final lines = <String>[
      if (info != null)
        '${info.isTrial ? Loc.t('Trial', 'ٹرائل') : Loc.t('Annual', 'سالانہ')} · '
            '${Loc.t('valid till', 'تک')} ${_date(info.expiry)}',
      if (_licDevice.isNotEmpty) '${Loc.t('Device ID', 'ڈیوائس آئی ڈی')}: $_licDevice',
    ];
    final p = ThemeManager.palette;
    return _tileCard(
      icon: ok ? Icons.verified : Icons.gpp_maybe_outlined,
      color: ok ? const Color(0xFF15803D) : (st == LicenseStatus.expiringSoon ? p.orange : p.red),
      title: title,
      lines: lines.isEmpty ? [Loc.t('Tap to enter license key', 'لائسنس کی ڈالنے کے لیے دبائیں')] : lines,
      onTap: () async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LicenseScreen()));
        _loadLicense();
      },
    );
  }

  Widget _aboutCard() {
    final build = InstUpdate.currentBuild > 0 ? ' · build ${InstUpdate.currentBuild}' : '';
    return Card(
      margin: const EdgeInsets.only(bottom: 14),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(children: [
          InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => _open(const AboutScreen()),
            child: Row(children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.asset('assets/images/logo.png', width: 64, height: 64, fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => const Icon(Icons.apps, size: 48)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(AppInfo.appName, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 19)),
                  const SizedBox(height: 3),
                  Text('${Loc.t('Installment shop management', 'قسط کی دکان کا انتظام')}$build',
                      style: TextStyle(color: ThemeManager.palette.textMuted, fontSize: 13.5)),
                  const SizedBox(height: 3),
                  Text('${AppInfo.business} · ${AppInfo.developer}',
                      style: const TextStyle(color: Color(0xFFB8901F), fontSize: 13.5, fontWeight: FontWeight.w500)),
                ]),
              ),
              Icon(Icons.chevron_right, color: ThemeManager.palette.textMuted),
            ]),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.support_agent, color: Color(0xFF15803D)),
              label: Text('${Loc.t('WhatsApp support', 'واٹس ایپ سپورٹ')} ${AppInfo.supportPhone}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              onPressed: () => launchUrl(Uri.parse('https://wa.me/${AppInfo.supportWhatsAppIntl}'),
                  mode: LaunchMode.externalApplication),
            ),
          ),
        ]),
      ),
    );
  }

  @override
  void dispose() {
    for (final c in [_shopName, _shopOwner, _shopPhone, _paymentInfo, _dueDays, _newUsername, _newPassword]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    final shopName = await _repo.getSetting('shop_name') ?? '';
    final shopOwner = await _repo.getSetting('shop_owner') ?? '';
    final shopPhone = await _repo.getSetting('shop_phone') ?? '';
    final paymentInfo = await PaymentInfo.load();
    final dueDays = parseShopDueDays(await _repo.getSetting(kDueDaysSetting));
    if (!mounted) return; // screen band ho chuki => disposed controller na chhedo
    _shopName.text = shopName;
    _shopOwner.text = shopOwner;
    _shopPhone.text = shopPhone;
    _paymentInfo.text = paymentInfo;
    _dueDays.text = dueDays.toString();
    if (_shopName.text.trim().isNotEmpty) _headerShop = _shopName.text.trim();
    final pr = await PrinterService.instance.selected();
    _printerName = pr?.name ?? '';
    _dots = await PrinterService.instance.dotsWidth();
    _allowShort = await StockPolicy.load();
    _safePrint = await PrinterService.instance.safeMode();
    _compatPrint = await PrinterService.instance.compatibleMode();
    final m = await _repo.getSetting('login_method') ?? 'password';
    if (m == 'otp') {
      // OTP login hata diya (staff server set nahi) — pehle se laga ho to password par wapas.
      await _setLoginMethod('password');
      return;
    }
    if (mounted) setState(() => _loginMethod = const ['none', 'fingerprint', 'both'].contains(m) ? m : 'password');
  }

  void _toast(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _saveShop() async {
    await _repo.setSetting('shop_name', _shopName.text.trim());
    await _repo.setSetting('shop_owner', _shopOwner.text.trim());
    await _repo.setSetting('shop_phone', _shopPhone.text.trim());
    await PaymentInfo.save(_paymentInfo.text);
    await _repo.setSetting(kDueDaysSetting, parseShopDueDays(_dueDays.text).toString());
    if (_shopName.text.trim().isNotEmpty && mounted) setState(() => _headerShop = _shopName.text.trim());
    _toast(Loc.t('Settings saved', 'سیٹنگز محفوظ ہو گئیں'));
  }


  // ------------------------------------------------------------------ Printer

  Future<void> _selectPrinter() async {
    final svc = PrinterService.instance;
    if (PrinterService.isDesktop) return _selectDesktopPrinter();
    if (!PrinterService.supported) return _toast(Loc.t('Printing needs Android, iOS or Windows', 'پرنٹنگ کے لیے اینڈرائیڈ، آئی او ایس یا ونڈوز چاہیے'));
    // Bluetooth (paired) + Android par jude hue USB printers — ek hi list.
    final bluetooth = <PrinterInfo>[];
    final btGranted = await svc.hasPermission();
    if (btGranted) bluetooth.addAll(await svc.pairedPrinters());
    final usb = await UsbPrinter.list();
    if (!mounted) return;
    if (bluetooth.isEmpty && usb.isEmpty) {
      if (!btGranted && !UsbPrinter.supported) {
        return _toast(Loc.t('Bluetooth permission dein, phir dobara SELECT PRINTER dabayein', 'بلوٹوتھ کی اجازت دیں، پھر دوبارہ دبائیں'));
      }
      return _toast(Loc.t(
          'Koi printer nahi mila. Bluetooth printer ko phone ki Bluetooth Settings se pair karein, ya USB printer cable se jodein.',
          'کوئی پرنٹر نہیں ملا۔ بلوٹوتھ پرنٹر جوڑیں یا یو ایس بی کیبل لگائیں۔'));
    }
    final picked = await showDialog<PrinterInfo>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(Loc.t('Select Printer', 'پرنٹر منتخب کریں')),
        children: [
          for (final d in bluetooth) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, d), child: Text('🔵  ${d.name}')),
          for (final u in usb)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, PrinterInfo('USB ${u.name}', u.address)),
              child: Text('🔌  USB: ${u.name}'),
            ),
        ],
      ),
    );
    if (picked == null) return;
    // USB: ijazat abhi le lein taake pehli print par dialog na aaye.
    final id = UsbPrinter.parse(picked.mac);
    if (id != null && !await UsbPrinter.requestPermission(id.vid, id.pid)) {
      return _toast(Loc.t('USB ki ijazat nahi mili — Allow dabayein', 'یو ایس بی کی اجازت نہیں ملی'));
    }
    await svc.savePrinter(picked.name, picked.mac);
    if (mounted) setState(() => _printerName = picked.name);
    _toast(Loc.t('Printer saved: ${picked.name}', 'پرنٹر محفوظ: ${picked.name}'));
  }

  /// Windows: installed printers ki list + "Network printer (IP)".
  Future<void> _selectDesktopPrinter() async {
    final svc = PrinterService.instance;
    List<PrinterInfo> installed = [];
    try {
      installed = await svc.systemPrinters();
    } catch (_) {}
    if (!mounted) return;
    const networkMarker = PrinterInfo('__network__', '');
    final picked = await showDialog<PrinterInfo>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(Loc.t('Select Printer', 'پرنٹر منتخب کریں')),
        children: [
          for (final d in installed)
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, d), child: Text('🖨  ${d.name}')),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, networkMarker),
            child: Text(Loc.t('🌐  Network printer (IP address)…', '🌐  نیٹ ورک پرنٹر (IP)…')),
          ),
        ],
      ),
    );
    if (picked == null) return;
    if (picked.name != networkMarker.name) {
      await svc.savePrinter(picked.name, picked.mac);
      if (mounted) setState(() => _printerName = picked.name);
      return _toast(Loc.t('Printer saved: ${picked.name}', 'پرنٹر محفوظ: ${picked.name}'));
    }
    final ctrl = TextEditingController();
    final input = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Loc.t('Network printer', 'نیٹ ورک پرنٹر')),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(hintText: '192.168.1.50  (ya 192.168.1.50:9100)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(Loc.t('Cancel', 'منسوخ'))),
          TextButton(onPressed: () => Navigator.pop(ctx, ctrl.text), child: Text(Loc.t('Save', 'محفوظ'))),
        ],
      ),
    );
    ctrl.dispose();
    if (input == null) return;
    final addr = PrinterService.tcpAddress(input);
    if (addr == null) {
      return _toast(Loc.t('IP address theek nahi (misaal: 192.168.1.50 ya 192.168.1.50:9100)', 'IP ایڈریس درست نہیں'));
    }
    final label = 'Network ${addr.substring(PrinterService.tcpPrefix.length)}';
    await svc.savePrinter(label, addr);
    if (mounted) setState(() => _printerName = label);
    _toast(Loc.t('Printer saved: $label', 'پرنٹر محفوظ: $label'));
  }

  Future<void> _testPrint() async {
    if (_testing) return;
    setState(() => _testing = true);
    final err = await PrinterService.instance.testPrint(shopName: _shopName.text.trim().isEmpty ? 'My Shop' : _shopName.text.trim());
    if (!mounted) return;
    setState(() => _testing = false);
    _toast(err ?? Loc.t('Test print sent', 'ٹیسٹ پرنٹ بھیج دیا'));
  }

  Future<void> _testPrintText() async {
    if (_testing) return;
    setState(() => _testing = true);
    final err = await PrinterService.instance.testPrintText(shopName: _shopName.text.trim());
    if (!mounted) return;
    setState(() => _testing = false);
    _toast(err ?? Loc.t('Plain text test sent', 'سادہ ٹیکسٹ ٹیسٹ بھیج دیا'));
  }

  Future<void> _pickWidth() async {
    final options = [384, 448, 512, 576];
    final labels = {
      384: '384 dots — standard 58mm (recommended)',
      448: '448 dots',
      512: '512 dots',
      576: '576 dots — 80mm printer',
    };
    final v = await showDialog<int>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: Text(Loc.t('Print Width', 'پرنٹ چوڑائی')),
        children: [
          for (final o in options)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, o),
              child: Text('${o == _dots ? '● ' : '○ '}${labels[o]}'),
            ),
        ],
      ),
    );
    if (v == null) return;
    await PrinterService.instance.saveDotsWidth(v);
    if (mounted) setState(() => _dots = v);
    _toast(Loc.t('Print width $v dots saved. TEST PRINT karke check karein.', 'چوڑائی $v محفوظ۔ ٹیسٹ پرنٹ کر کے دیکھیں۔'));
  }

  Future<void> _setLoginMethod(String m) async {
    // Lockout se bachao: fingerprint wale modes tabhi jab device par fingerprint enrolled ho.
    if ((m == 'fingerprint' || m == 'both') && !await Biometric.isAvailable()) {
      return _toast(Loc.t('No fingerprint set up on this device', 'اس ڈیوائس پر فنگر پرنٹ سیٹ نہیں'));
    }
    await _repo.setSetting('login_method', m);
    AppLock.instance.updateCachedLoginMethod(m);
    if (mounted) setState(() => _loginMethod = m);
  }

  Future<void> _updateLogin() async {
    final current = Session.username ?? '';
    if (current.isEmpty) return _toast(Loc.t('No session, please login again', 'لاگ اِن سیشن نہیں ملا، دوبارہ لاگ اِن کریں'));
    final user = await _repo.find(current);
    if (user == null) return _toast(Loc.t('User not found', 'یوزر نہیں ملا'));

    final newName = _newUsername.text.trim();
    final newPass = _newPassword.text;
    if (newName.contains(' ')) return _toast(Loc.t('Username must not contain spaces', 'یوزر نیم میں خالی جگہ نہیں ہونی چاہیے'));
    if (newPass.isNotEmpty && newPass.length < 6) return _toast(Loc.t('Password must be at least 6 characters', 'پاس ورڈ کم از کم 6 حروف کا ہو'));
    if (newName.isEmpty && newPass.isEmpty) {
      return _toast(Loc.t('Enter a new username or password', 'نیا یوزر نیم یا پاس ورڈ لکھیں'));
    }
    final finalName = newName.isNotEmpty ? newName : user.username;
    if (finalName != user.username && await _repo.find(finalName) != null) {
      return _toast(Loc.t('Username already exists', 'یہ یوزر نیم پہلے سے موجود ہے'));
    }
    final updated = User(
      username: finalName,
      displayName: user.displayName,
      role: user.role,
      passwordHash: newPass.isNotEmpty ? await PasswordHasher.hash(newPass) : user.passwordHash,
      active: true,
      phone: user.phone,
    );
    await _repo.rename(user, updated);
    await Session.start(updated);
    _newUsername.clear();
    _newPassword.clear();
    setState(() {});
    _toast(Loc.t('Login updated', 'لاگ اِن اپڈیٹ ہو گیا'));
    // Secure cloud login ON: cloud password alag hai — purana cloud password server par check hota hai.
    if (newPass.isNotEmpty && await StaffAuth.isEnabled()) {
      if (finalName != user.username) {
        _toast(Loc.t('Cloud username/password not changed (username changed). Ask your admin to update the cloud account.',
            'کلاؤڈ یوزر نیم/پاس ورڈ نہیں بدلا (یوزر نیم بدلا ہے)۔ ایڈمن سے کلاؤڈ اکاؤنٹ اپڈیٹ کروائیں۔'));
      } else {
        final old = await _askCloudPassword();
        if (old != null && old.isNotEmpty) {
          final ok = await StaffAuth.changeMyPassword(user.username, old, newPass);
          _toast(ok
              ? Loc.t('Cloud password changed', 'کلاؤڈ پاس ورڈ بدل گیا')
              : Loc.t('Cloud password NOT changed: ${StaffAuth.lastError}', 'کلاؤڈ پاس ورڈ نہیں بدلا: ${StaffAuth.lastError}'));
        } else {
          _toast(Loc.t('Cloud password not changed (still the old one)', 'کلاؤڈ پاس ورڈ نہیں بدلا (پرانا ہی ہے)'));
        }
      }
    }
  }

  Future<String?> _askCloudPassword() async {
    if (!mounted) return null;
    final field = TextEditingController();
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(Loc.t('Change cloud password', 'کلاؤڈ پاس ورڈ بدلیں')),
        content: TextField(
          controller: field,
          obscureText: true,
          decoration: InputDecoration(hintText: Loc.t('Current cloud password', 'موجودہ کلاؤڈ پاس ورڈ')),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(Loc.t('Skip', 'چھوڑیں'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, field.text), child: Text(Loc.t('Change', 'بدلیں'))),
        ],
      ),
    );
  }

  /// Demo dukaan on / off. Pehle chalti sync ruke, DB band ho, session saaf ho; phir flag badalte hi
  /// MaterialApp (key mein demo) naya banta hai aur login screen nayi file se khulti hai.
  Future<void> _switchDemo(bool on) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(on ? Loc.t('Open Demo shop?', 'ڈیمو دکان کھولیں؟') : Loc.t('Exit Demo?', 'ڈیمو بند کریں؟')),
        content: Text(on
            ? Loc.t(
                'The app will switch to a separate practice shop. First time, create a demo admin user. '
                    'Sync and backups stay off until you exit Demo. Your real shop is not changed.',
                'ایپ ایک الگ پریکٹس دکان پر چلی جائے گی۔ پہلی بار ڈیمو ایڈمن یوزر بنائیں۔ '
                    'ڈیمو بند کرنے تک سنک اور بیک اپ بند رہیں گے۔ اصل دکان میں کچھ نہیں بدلے گا۔')
            : Loc.t('Back to the real shop. Log in with your real password.',
                'اصل دکان پر واپس۔ اپنے اصل پاس ورڈ سے لاگ اِن کریں۔')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('Cancel', 'منسوخ کریں'))),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Continue', 'جاری رکھیں'))),
        ],
      ),
    );
    if (ok != true) return;
    await SyncRepository.waitIdle();
    await AppDatabase.instance.close();
    await Session.clear();
    // Is ke baad yeh screen dispose ho jati hai (MaterialApp ka key badalta hai) — context ab use nahi.
    await DemoMode.setEnabled(on);
  }

  Future<void> _logout() async {
    await Session.clear();
    if (!mounted) return;
    Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const LoginScreen()), (_) => false);
  }

  String _loginMethodLabel(String m) => switch (m) {
        'fingerprint' => Loc.t('Fingerprint Only', 'صرف فنگر پرنٹ'),
        'both' => Loc.t('Both (Password + Fingerprint)', 'دونوں (پاس ورڈ + فنگر پرنٹ)'),
        'none' => Loc.t('No Password', 'بغیر پاس ورڈ'),
        _ => Loc.t('Password Only', 'صرف پاس ورڈ'),
      };

  Widget _card(String title, IconData icon, List<Widget> children) => Card(
        margin: const EdgeInsets.only(bottom: 14),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [Icon(icon, color: ThemeManager.palette.navyInk), const SizedBox(width: 8), Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16))]),
            const SizedBox(height: 12),
            ...children,
          ]),
        ),
      );

  /// Band card (ExpansionTile): sirf heading dikhti hai, tap karne par khulta hai.
  Widget _foldCard(String title, IconData icon, List<Widget> children, {String? subtitle}) => Card(
        margin: const EdgeInsets.only(bottom: 14),
        clipBehavior: Clip.antiAlias,
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            leading: Icon(icon, color: ThemeManager.palette.navyInk),
            title: Text(title, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            subtitle: subtitle == null ? null : Text(subtitle, style: const TextStyle(fontSize: 12)),
            childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      );

  Widget _tf(TextEditingController c, String label, {bool obscure = false, bool enabled = true, bool number = false}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(
          controller: c, obscureText: obscure, enabled: enabled,
          keyboardType: number ? TextInputType.number : null,
          decoration: InputDecoration(labelText: label, filled: true, fillColor: ThemeManager.palette.fieldFill,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12))),
        ),
      );

  void _open(Widget screen) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));

  /// Settings ki link rows — role gates Dashboard ke barabar.
  /// Ek hi list: mobile par MenuRow (pehle jaisa), PC par barabar size ki tiles ka grid.
  List<_SettingsLink> _links() {
    final p = ThemeManager.palette;
    return [
      // Hanna Installment: Parties / Items / Sale / Purchase / Shell Ledger (grocery POS) hata diye.
      // Step 32: Reports dashboard se yahan (Admin / Manager).
      if (Session.isAdminOrManager)
        _SettingsLink(Icons.insights_outlined, Loc.t('Reports', 'رپورٹس'), const InstReportsHubScreen(), p.navyInk,
            sub: Loc.t('Profit, sale, purchase, returns, stock, dues', 'منافع، سیل، خریداری، واپسی، اسٹاک، قسطیں')),
      // License: neeche "App update" ke upar apna card (user ki darkhwast).
      if (Permissions.can('expense'))
        _SettingsLink(Icons.business_center_outlined, Loc.t('Expense', 'اخراجات'),
            const PermissionGuard(permission: 'expense', child: ExpenseScreen()), p.navyInk),
      if (Session.isAdminOrManager)
        _SettingsLink(Icons.storefront_outlined, Loc.t('Shop Rents', 'دکانوں کا کرایہ'),
            const RoleGuard(allowed: {'admin', 'manager'}, child: ShopRentScreen()), p.navyInk),
      if (Session.isAdminOrManager)
        _SettingsLink(Icons.badge_outlined, Loc.t('Workers', 'ورکرز'),
            const RoleGuard(allowed: {'admin', 'manager'}, child: WorkersScreen()), p.navyInk),
      if (Session.isAdminOrManager)
        _SettingsLink(Icons.receipt_long_outlined, Loc.t('Utility Bills', 'یوٹیلیٹی بلز'),
            const RoleGuard(allowed: {'admin', 'manager'}, child: UtilityBillsScreen()), p.navyInk),
      if (Permissions.can('cash_register'))
        _SettingsLink(Icons.account_balance_outlined, Loc.t('Cash & Bank', 'کیش اور بینک'),
            const PermissionGuard(permission: 'cash_register', child: CashScreen()), p.navyInk),
      // Hanna Installment: Zakat hata diya (user ki darkhwast, 2026-11-14). Table / sync wahi (purana data mehfooz).
    ];
  }

  /// Mobile: pehle wali shakal (Reports ListTile card, baqi MenuRow).
  Widget _mobileLink(_SettingsLink l) {
    if (l.sub != null) {
      return Card(
        margin: const EdgeInsets.only(bottom: 12),
        child: ListTile(
          leading: Icon(l.icon, color: l.color),
          title: Text(l.label, style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text(l.sub!),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => _open(l.screen),
        ),
      );
    }
    return MenuRow(
      icon: l.icon,
      label: l.label,
      iconColor: l.color,
      chevronIcon: Icons.chevron_right,
      showChevron: true,
      onTap: () => _open(l.screen),
    );
  }

  /// PC: barabar unchai (72 px) ki tile — grid mein seedhi lines banti hain.
  Widget _deskLinkTile(_SettingsLink l) {
    final p = ThemeManager.palette;
    return Material(
      color: p.cardWhite,
      elevation: 1,
      shadowColor: Colors.black26,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.border)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _open(l.screen),
        child: SizedBox(
          height: 72,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(children: [
              IconBadge(icon: l.icon, color: l.color, size: 42, iconSize: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(l.label,
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  if (l.sub != null)
                    Text(l.sub!,
                        maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: p.textMuted)),
                ]),
              ),
              Icon(Icons.chevron_right, color: p.textMuted),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _deskLinkGrid(List<_SettingsLink> links) => LayoutBuilder(builder: (context, c) {
        const gap = 12.0;
        final cols = c.maxWidth >= 960 ? 4 : 3;
        final w = ((c.maxWidth - gap * (cols - 1)) / cols).floorToDouble();
        return Wrap(spacing: gap, runSpacing: gap, children: [
          for (final l in links) SizedBox(width: w, child: _deskLinkTile(l)),
        ]);
      });

  Widget _deskSectionLabel(String text) => Padding(
        padding: const EdgeInsetsDirectional.only(start: 4, bottom: 10),
        child: Text(text.toUpperCase(),
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.8, color: ThemeManager.palette.textMuted)),
      );

  @override
  Widget build(BuildContext context) {
    final admin = Session.isAdmin;
    // PC (chauri window): shortcuts ka grid + do saaf columns. Mobile: pehle wali ek lambi list.
    final desk = isDesktopWide(context);
    final links = _links();
    // Dukaan, login aur printer.
    final shopCards = <Widget>[
        if (admin)
          _foldCard(Loc.t('Shop Information', 'دکان کی معلومات'), Icons.store,
              subtitle: Loc.t('Name, phone, logo, payment details — tap to open', 'نام، فون، لوگو، ادائیگی کی تفصیل — کھولنے کے لیے دبائیں'), [
            // Dukaan ka logo: receipt / plan PDF / reports ke upar (app ka naam / logo nahi).
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade400)),
                  clipBehavior: Clip.antiAlias,
                  child: _logoPath == null
                      ? const Icon(Icons.storefront_outlined, size: 32)
                      : Image.file(io.File(_logoPath!), fit: BoxFit.cover),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Wrap(spacing: 8, runSpacing: 6, children: [
                    OutlinedButton.icon(
                      onPressed: () async {
                        final v = await ShopLogo.pick();
                        if (v != null && mounted) setState(() => _logoPath = v);
                      },
                      icon: const Icon(Icons.image_outlined),
                      label: Text(_logoPath == null ? Loc.t('Add shop logo', 'دکان کا لوگو لگائیں') : Loc.t('Change logo', 'لوگو بدلیں')),
                    ),
                    if (_logoPath != null)
                      TextButton(
                        onPressed: () async {
                          await ShopLogo.remove();
                          if (mounted) setState(() => _logoPath = null);
                        },
                        child: Text(Loc.t('Remove', 'ہٹائیں')),
                      ),
                  ]),
                ),
              ]),
            ),
            _tf(_shopName, Loc.t('Shop Name', 'دکان کا نام')),
            _tf(_shopOwner, Loc.t('Owner Name', 'مالک کا نام')),
            _tf(_shopPhone, Loc.t('Phone', 'فون')),
            // Default credit period (POS udhaar) — qist app mein istemal nahi, chhupa diya; purani value save par wahi rehti hai.
            if (_posFeatures) _tf(_dueDays, Loc.t('Default credit period (days, 0 = off)', 'ڈیفالٹ ادھار مدت (دن، 0 = بند)'), number: true),
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TextField(
                controller: _paymentInfo,
                minLines: 2,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: Loc.t('Payment details (Raast / JazzCash / Bank)', 'ادائیگی کی تفصیل (راست / جاز کیش / بینک)'),
                  hintText: Loc.t('e.g. JazzCash: your number', 'مثلاً جاز کیش: اپنا نمبر'),
                  helperText: Loc.t('Printed on bills and added under WhatsApp reminders. Empty = nothing shown.',
                      'بل پر چھپے گا اور واٹس ایپ یاد دہانی میں لگے گا۔ خالی = کچھ نہیں دکھے گا۔'),
                  filled: true,
                  fillColor: ThemeManager.palette.fieldFill,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
            // Online payment QR (JazzCash / Easypaisa / bank app ka "Receive money" QR screenshot).
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(children: [
                Container(
                  width: 64,
                  height: 64,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(12), border: Border.all(color: Colors.grey.shade400)),
                  clipBehavior: Clip.antiAlias,
                  child: _payQrPath == null
                      ? const Icon(Icons.qr_code_2, size: 32)
                      : Image.file(io.File(_payQrPath!), fit: BoxFit.contain),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Wrap(spacing: 8, runSpacing: 6, children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          final v = await ShopPayQr.pick();
                          if (v != null && mounted) setState(() => _payQrPath = v);
                        },
                        icon: const Icon(Icons.qr_code_2),
                        label: Text(_payQrPath == null
                            ? Loc.t('Add payment QR', 'ادائیگی کا QR لگائیں')
                            : Loc.t('Change payment QR', 'ادائیگی کا QR بدلیں')),
                      ),
                      if (_payQrPath != null)
                        TextButton(
                          onPressed: () async {
                            await ShopPayQr.remove();
                            if (mounted) setState(() => _payQrPath = null);
                          },
                          child: Text(Loc.t('Remove', 'ہٹائیں')),
                        ),
                    ]),
                    Text(
                        Loc.t('JazzCash / Easypaisa / bank QR screenshot. Printed on receipts as "Scan to pay". Confirm money, then press Receive.',
                            'جاز کیش / ایزی پیسہ / بینک QR کا اسکرین شاٹ۔ رسید پر "اسکین کر کے ادائیگی" چھپے گا۔ پیسے ملنے کی تصدیق کر کے وصول دبائیں۔'),
                        style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600)),
                  ]),
                ),
              ]),
            ),
            FilledButton(onPressed: _saveShop, child: Text(Loc.t('SAVE SETTINGS', 'محفوظ کریں'))),
          ]),
        if (_posFeatures && admin)
          _card(Loc.t('Sale', 'سیل'), Icons.point_of_sale, [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              value: _allowShort,
              title: Text(Loc.t('Stock kam ho tab bhi sale karne den', 'اسٹاک کم ہو تب بھی سیل کرنے دیں')),
              subtitle: Text(Loc.t(
                  'ON: sale nahi rukegi, stock minus mein jayega aur warning aayegi. OFF: stock kam ho to sale block.',
                  'آن: سیل نہیں رکے گی، اسٹاک مائنس میں جائے گا۔ آف: اسٹاک کم ہو تو سیل بلاک۔')),
              onChanged: (v) async {
                await StockPolicy.save(v);
                if (mounted) setState(() => _allowShort = v);
              },
            ),
          ]),
        if (admin)
          // Tap par khulta hai; band ho to sirf mojooda tareeqa dikhta hai.
          Card(
            margin: const EdgeInsets.only(bottom: 14),
            clipBehavior: Clip.antiAlias,
            child: ExpansionTile(
              leading: Icon(Icons.security, color: ThemeManager.palette.navyInk),
              title: Text(Loc.t('Login Method', 'لاگ اِن کا طریقہ'), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
              subtitle: Text(_loginMethodLabel(_loginMethod)),
              childrenPadding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              children: [
            RadioListTile<String>(
              value: 'password', groupValue: _loginMethod, onChanged: (v) => _setLoginMethod(v!),
              title: Text(Loc.t('Password Only', 'صرف پاس ورڈ')),
            ),
            RadioListTile<String>(
              value: 'fingerprint', groupValue: _loginMethod, onChanged: (v) => _setLoginMethod(v!),
              title: Text(Loc.t('Fingerprint Only', 'صرف فنگر پرنٹ')),
            ),
            RadioListTile<String>(
              value: 'both', groupValue: _loginMethod, onChanged: (v) => _setLoginMethod(v!),
              title: Text(Loc.t('Both (Password + Fingerprint)', 'دونوں (پاس ورڈ + فنگر پرنٹ)')),
            ),
            RadioListTile<String>(
              value: 'none', groupValue: _loginMethod, onChanged: (v) => _setLoginMethod(v!),
              title: Text(Loc.t('No Password', 'بغیر پاس ورڈ')),
              subtitle: Text(Loc.t('App opens directly once signed in', 'ایک بار لاگ اِن کے بعد ایپ سیدھی کھلے گی')),
            ),
              ],
            ),
          ),
        if (_posFeatures)
        _card(Loc.t('Credit limit override', 'کریڈٹ لیمٹ اجازت'), Icons.lock, [
          FutureBuilder<bool>(
            future: CreditOverridePolicy.managersOnly(),
            builder: (context, snap) => SwitchListTile(
              value: snap.data ?? false,
              onChanged: Session.isAdmin
                  ? (v) async {
                      await CreditOverridePolicy.setManagersOnly(v);
                      if (mounted) setState(() {});
                    }
                  : null,
              title: Text(Loc.t('Only admin/manager can "Save Anyway"', 'صرف ایڈمن/منیجر "پھر بھی محفوظ کریں" کر سکتا ہے')),
              subtitle: Text(Loc.t(
                  'OFF = any user can save a bill over the credit limit after confirming (current behaviour). ON = cashier cannot. Only admin can change this.',
                  'آف = کوئی بھی صارف تصدیق کے بعد لیمٹ سے اوپر بل محفوظ کر سکتا ہے (موجودہ طریقہ)۔ آن = کیشیئر نہیں کر سکتا۔ صرف ایڈمن بدل سکتا ہے۔')),
            ),
          ),
        ]),
        if (_posFeatures)
        _card(Loc.t('Server credit-limit check', 'سرور کریڈٹ لیمٹ چیک'), Icons.shield, [
          FutureBuilder<bool>(
            future: const CreditGuard().isEnabled(),
            builder: (context, snap) => SwitchListTile(
              value: snap.data ?? false,
              onChanged: !Session.isAdmin
                  ? null
                  : (v) async {
                      await const CreditGuard().setEnabled(v);
                      if (mounted) setState(() {});
                    },
              title: Text(Loc.t('Check credit limit with the server (online)', 'کریڈٹ لیمٹ سرور سے چیک کریں (آن لائن)')),
              subtitle: Text(Loc.t(
                  'OFF = current behaviour. ON needs the reserveCredit function deployed (docs/SERVER_CREDIT_CHECK.md). Offline sales still go through and use only the local check.',
                  'آف = موجودہ طریقہ۔ آن کے لیے reserveCredit فنکشن ڈیپلائے ہونا ضروری ہے۔ آف لائن سیل پھر بھی ہوتی ہے اور صرف مقامی چیک چلتا ہے۔')),
            ),
          ),
        ]),
        // Admin: Users (Manage Users) mein har user ka password / naam. Staff: sirf apna password (username nahi).
        if (!admin)
          _card(Loc.t('Change my password', 'اپنا پاس ورڈ بدلیں'), Icons.person, [
            _tf(TextEditingController(text: Session.username ?? ''), Loc.t('Username', 'یوزر نیم'), enabled: false),
            _tf(_newPassword, Loc.t('New Password', 'نیا پاس ورڈ'), obscure: true),
            FilledButton(onPressed: _updateLogin, child: Text(Loc.t('CHANGE PASSWORD', 'پاس ورڈ بدلیں'))),
          ]),
        _card(
          PrinterService.isDesktop
              ? Loc.t('Printer Setup (Windows / Network)', 'پرنٹر سیٹ اپ (ونڈوز / نیٹ ورک)')
              : Loc.t('Printer Setup (58mm Bluetooth)', 'پرنٹر سیٹ اپ (58mm بلوٹوتھ)'),
          Icons.print,
          [
          Row(children: [
            Icon(Icons.circle, size: 12, color: _printerName.isEmpty ? ThemeManager.palette.red : ThemeManager.palette.teal),
            const SizedBox(width: 8),
            Expanded(
              child: Text(_printerName.isEmpty
                  ? Loc.t('No printer selected', 'کوئی پرنٹر منتخب نہیں')
                  : Loc.t('Selected: $_printerName', 'منتخب: $_printerName')),
            ),
          ]),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(child: OutlinedButton(onPressed: _selectPrinter, child: Text(Loc.t('SELECT PRINTER', 'پرنٹر منتخب کریں')))),
            const SizedBox(width: 10),
            Expanded(child: OutlinedButton(onPressed: _testing ? null : _testPrint, child: Text(Loc.t('TEST PRINT', 'ٹیسٹ پرنٹ')))),
          ]),
          const SizedBox(height: 4),
          // Sasti 58mm printers par print kharab aaye tab ke liye — aam tor par band rehta hai.
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            title: Text(Loc.t('Print not coming right? (Advanced)', 'پرنٹ ٹھیک نہیں آ رہا؟ (ایڈوانس)'),
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _safePrint,
            title: Text(Loc.t('Safe print (slower)', 'محفوظ پرنٹ (آہستہ)')),
            subtitle: Text(Loc.t('ON karein agar print mein Chinese / kachra aaye (aam tor par OFF theek hai)', 'اگر پرنٹ میں چینی جیسا کچرا آئے تو آن رکھیں')),
            onChanged: (v) async {
              await PrinterService.instance.saveSafeMode(v);
              if (mounted) setState(() => _safePrint = v);
            },
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            dense: true,
            value: _compatPrint,
            title: Text(Loc.t('Compatible print mode', 'کمپیٹیبل پرنٹ موڈ')),
            subtitle: Text(Loc.t('Chinese / kachra aaye to ON karke TEST PRINT karein', 'چینی کچرا آئے تو آن کر کے ٹیسٹ پرنٹ کریں')),
            onChanged: (v) async {
              await PrinterService.instance.saveCompatibleMode(v);
              if (mounted) setState(() => _compatPrint = v);
            },
          ),
          OutlinedButton(
            onPressed: _pickWidth,
            child: Text(Loc.t('PRINT WIDTH: $_dots (garbled print? try 384)', 'پرنٹ چوڑائی: $_dots')),
          ),
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _testing ? null : _testPrintText,
            child: Text(Loc.t('PLAIN TEXT TEST (English only)', 'سادہ ٹیکسٹ ٹیسٹ (صرف انگریزی)')),
          ),
          const SizedBox(height: 8),
            ],
          ),
        ]),
    ];
    // Backup, sync, theme, zabaan, users, license, update, about.
    final appCards = <Widget>[
        // Kotlin Settings mein Backup/Export row (BackupExportScreen ka apna RoleGuard admin/manager).
        if (Session.isAdminOrManager)
          _card(Loc.t('Backup & Export', 'بیک اپ اور ایکسپورٹ'), Icons.save_outlined, [
            Text(Loc.t('Encrypted backup, restore, CSV / PDF export', 'انکرپٹڈ بیک اپ، ریسٹور، CSV / PDF ایکسپورٹ')),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const BackupExportScreen())),
              child: Text(Loc.t('OPEN BACKUP & EXPORT', 'بیک اپ اور ایکسپورٹ کھولیں')),
            ),
          ]),
        const SyncSection(),
        _card(Loc.t('Appearance', 'ظاہری شکل'), Icons.dark_mode, [
          ValueListenableBuilder<bool>(
            valueListenable: ThemeManager.isDark,
            builder: (_, dark, __) => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: dark,
              onChanged: (v) => ThemeManager.setDarkMode(v),
              title: Text(Loc.t('Dark mode', 'ڈارک موڈ')),
            ),
          ),
        ]),
        _card(Loc.t('Language', 'زبان'), Icons.language, [
          SegmentedButton<String>(
            segments: const [ButtonSegment(value: 'en', label: Text('English')), ButtonSegment(value: 'ur', label: Text('اردو'))],
            selected: {Loc.language.value},
            onSelectionChanged: (s) => Loc.setLanguage(s.first),
          ),
        ]),
        if (admin)
          _card(Loc.t('Recycle Bin', 'ری سائیکل بِن'), Icons.restore_from_trash_outlined, [
            Text(Loc.t('Restore deleted bills, expenses, payments, parties, items and workers',
                'حذف کیے گئے بل، خرچے، ادائیگیاں، پارٹیاں، آئٹمز اور ورکرز واپس لائیں')),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () => _open(const RecycleBinScreen()),
              child: Text(Loc.t('OPEN RECYCLE BIN', 'ری سائیکل بن کھولیں')),
            ),
          ]),
        if (admin)
          _card(Loc.t('Users', 'یوزرز'), Icons.people, [
            OutlinedButton(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const UserManagementScreen())),
              child: Text(Loc.t('MANAGE USERS', 'یوزرز مینیج کریں')),
            ),
          ]),
        // License / App update / About — Hanna Fitness jaisa saaf andaaz (section heading + card).
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _section(Loc.t('License', 'لائسنس')),
          _licenseCard(),
        ]),
        // Play Store build: update Play Store khud deta hai (AppInfo.isPlayStoreBuild) — ye card nahi.
        if (!AppInfo.isPlayStoreBuild)
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _section(Loc.t('App update', 'ایپ اپڈیٹ')),
          _tileCard(
            icon: Icons.system_update,
            color: ThemeManager.palette.teal,
            title: Loc.t('Check for update', 'اپڈیٹ چیک کریں'),
            lines: [
              InstUpdate.currentBuild > 0
                  ? Loc.t('This app: build ${InstUpdate.currentBuild}', 'یہ ایپ: build ${InstUpdate.currentBuild}')
                  : Loc.t('Get the newest version', 'نیا ورژن حاصل کریں'),
            ],
            onTap: () => InstUpdate.checkNow(context),
          ),
        ]),
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          _section(Loc.t('About', 'ایپ کے بارے میں')),
          _aboutCard(),
        ]),
        if (admin || DemoMode.enabled)
          _card(Loc.t('Demo / Training shop', 'ڈیمو / ٹریننگ دکان'), Icons.school_outlined, [
            Text(DemoMode.enabled
                ? Loc.t('You are in the DEMO shop. Nothing here goes to the real shop, the cloud or other phones.',
                    'آپ ڈیمو دکان میں ہیں۔ یہاں کی کوئی انٹری اصل دکان، کلاؤڈ یا دوسرے فون پر نہیں جاتی۔')
                : Loc.t('A separate practice shop for staff training and testing. Real data, sync and backups are not touched.',
                    'اسٹاف کی ٹریننگ اور ٹیسٹنگ کے لیے الگ دکان۔ اصل ڈیٹا، سنک اور بیک اپ کو ہاتھ نہیں لگتا۔')),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _switchDemo(!DemoMode.enabled),
              icon: Icon(DemoMode.enabled ? Icons.storefront : Icons.school_outlined),
              label: Text(DemoMode.enabled
                  ? Loc.t('EXIT DEMO — back to real shop', 'ڈیمو بند کریں — اصل دکان')
                  : Loc.t('OPEN DEMO SHOP', 'ڈیمو دکان کھولیں')),
            ),
          ]),
    ];
    final logout = OutlinedButton.icon(
      onPressed: _logout,
      icon: Icon(Icons.logout, color: ThemeManager.palette.red),
      label: Text(Loc.t('Logout', 'لاگ آؤٹ'), style: TextStyle(color: ThemeManager.palette.red)),
    );
    return Scaffold(
      backgroundColor: ThemeManager.palette.bg,
      appBar: AppBar(backgroundColor: ThemeManager.palette.navy, foregroundColor: Colors.white, title: Text(Loc.t('Settings', 'سیٹنگز'))),
      body: ListView(
        // PC: scrollbar ke liye end side par thori jagah, taake cards ke upar na aaye.
        padding: desk ? const EdgeInsetsDirectional.fromSTEB(20, 16, 30, 28) : const EdgeInsets.all(16),
        children: [
          PremiumHeader(title: _headerShop, subtitle: Loc.t('INSTALLMENT SHOP', 'قسط کی دکان')),
          if (desk) ...[
            if (links.isNotEmpty) ...[
              _deskSectionLabel(Loc.t('Shortcuts', 'شارٹ کٹس')),
              _deskLinkGrid(links),
              const SizedBox(height: 24),
            ],
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _deskSectionLabel(Loc.t('Shop & Security', 'دکان اور سیکیورٹی')),
                  ...shopCards,
                ]),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  _deskSectionLabel(Loc.t('Data & App', 'ڈیٹا اور ایپ')),
                  ...appCards,
                ]),
              ),
            ]),
            const SizedBox(height: 6),
            Align(alignment: AlignmentDirectional.centerEnd, child: SizedBox(width: 220, child: logout)),
          ] else ...[
            for (final l in links) _mobileLink(l),
            const SizedBox(height: 6),
            ...shopCards,
            ...appCards,
            logout,
          ],
        ],
      ),
    );
  }
}

/// Settings ki ek link (Reports, Expense, Cash & Bank...).
class _SettingsLink {
  final IconData icon;
  final String label;
  final String? sub;
  final Widget screen;
  final Color color;
  const _SettingsLink(this.icon, this.label, this.screen, this.color, {this.sub});
}

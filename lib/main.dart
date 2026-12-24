import 'dart:async' show unawaited;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;

import 'backup/backup_scheduler.dart';
import 'backup/offsite_backup.dart';
import 'db/user_repository.dart';
import 'db/desktop_db_init.dart';
import 'installment/inst_due_alert.dart';
import 'installment/inst_photo_sync.dart';
import 'installment/installment_home_screen.dart';
import 'license/license_screen.dart';
import 'screens/login_screen.dart';
import 'services/app_lock.dart';
import 'services/crash_handler.dart';
import 'services/demo_mode.dart';
import 'services/bill_reminder_service.dart';
import 'services/due_alert_service.dart';
import 'services/session.dart';
import 'sync/branch_config_store.dart';
import 'sync/device_tag.dart';
import 'sync/network_monitor.dart';
import 'sync/settings_sync.dart';
import 'sync/sync_keepalive.dart';
import 'sync/sync_worker.dart';
import 'theme/theme_manager.dart';
import 'utils/desktop_layout.dart';
import 'utils/desktop_window.dart';
import 'utils/loc.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // MainActivity.onCreate: CrashHandler.install — sab se pehle, taake baad ki har crash pakri jaye.
  CrashHandler.install();
  // FIX: in mein se koi bhi fail ho (kharab prefs / DB nahi khulti) to pehle `runApp` kabhi nahi chalta tha —
  // dukaandar ko sirf safed screen. Ab saaf error screen + Retry + error copy (support ke liye).
  try {
    // Windows: DB factory sab se pehle (DeviceTag/BranchConfigStore ke liye nahi, lekin koi bhi DB call se pehle).
    await initDesktopDatabase();
    // Demo / training dukaan ka flag DB khulne se PEHLE (kaunsi DB file khulegi, is par munhasir).
    await DemoMode.init();
    // PosApplication.onCreate() ka pehla kaam: DeviceTag / BranchConfigStore (IDs mein zaroorat).
    await DeviceTag.init();
    await BranchConfigStore.init();
    await Loc.load();
    await ThemeManager.load();
    await Session.load();
    await _revalidateSession();
    // PosApplication.onCreate() mein AppLock.register(this) ke barabar.
    await AppLock.instance.register(loginBuilder: (_) => const LoginScreen());
  } catch (e, st) {
    CrashHandler.record('Startup', e, st);
    runApp(_StartupErrorApp(error: '$e', stack: '$st'));
    return;
  }
  // PosApplication.onCreate() mein BackupScheduler.register(this) ke barabar (12 PM / 9 PM / app-close backup).
  try {
    BackupScheduler.instance.register();
  } catch (_) {} // plugin fail ho to bhi app khule
  // NetworkMonitor.register(this): internet wapas aane par sync (SyncWorker aane par onOnline jurega).
  // NetworkMonitor.onAvailable -> SyncWorker.triggerNow (20 s debounce + KEEP: retry-storm FIX).
  // Phase 10 ka aakhri jor: SyncRepository.backend = SyncApi, afterApply = mergeOwnDuplicateExpenses,
  // SyncQueueHelper.onQueued = SyncWorker.triggerNow (Kotlin `SyncQueueHelper.trigger`).
  installSyncWiring();
  // Hanna Installment: customer / zamin ki tasveerein bhi sync (Firestore documents mein).
  InstPhotoSync.install();
  NetworkMonitor.onOnline = () => SyncWorker.instance.triggerNow();
  try {
    await NetworkMonitor.register();
  } catch (_) {} // internet-monitor fail ho to bhi app khule (periodic sync chalta rahega)
  // PosApplication.onCreate() mein SyncWorker.schedulePeriodic(this) (har 15 min, app zinda ho tab — screen par ya background mein).
  SyncWorker.instance.schedulePeriodic();
  // Android: minimize / back ke baad bhi sync na ruke (foreground service). Fail ho to app chalti rahe.
  unawaited(SyncKeepAlive.start());
  // Roz ki due-reminder notification: app khulte hi check; tap par Due Reminders screen.
  try {
    await DueAlertService.init(withTap: true);
    // Hanna Installment: POS udhaar / Amanat-Loan notifications band; qist + bills + backup chalti hain.
    unawaited(BillReminderService.checkAndNotify());
    unawaited(InstDueAlert.checkAndNotify());
    unawaited(OffsiteBackup.checkAndNotify());
  } catch (_) {}
  runApp(const AhDeveloperApp());
  DesktopWindow.init(); // PC: window ki jagah / size yaad (Windows par hi)
  unawaited(DueAlertService.handleLaunch());
}

/// FIX: Session (username/role) SharedPreferences se aata hai — Windows par wo saada JSON file hai jise cashier
/// khud badal kar `admin` likh sakta tha, aur jis user ko Admin ne deactivate kiya / role badla wo restart ke
/// baad bhi purane role ke saath andar rehta. Har launch par DB ke `users` se dobara milao.
/// DB khul hi na sake to kuch na chhero (lockout na ho).
Future<void> _revalidateSession() async {
  final name = Session.username;
  if (name == null) return;
  try {
    final u = await UserRepository.instance.find(name);
    if (u == null || !u.active) {
      await Session.clear();
      return;
    }
    if (u.role != Session.role || u.permissions != Session.permissions || u.displayName != Session.displayName) {
      await Session.start(u);
    }
  } catch (_) {}
}

class AhDeveloperApp extends StatelessWidget {
  const AhDeveloperApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([Loc.language, ThemeManager.isDark, DemoMode.notifier]),
      builder: (context, _) {
        final lang = Loc.language.value;
        final dark = ThemeManager.isDark.value;
        final p = ThemeManager.palette;
        final demo = DemoMode.enabled;
        return MaterialApp(
          navigatorKey: AppLock.navigatorKey,
          navigatorObservers: [desktopRouteObserver],
          // zabaan / theme badalne par saari screens dobara ban jayein
          // Demo on/off par bhi poora tree naya (kisi screen mein doosri dukaan ka purana data na reh jaye).
          key: ValueKey('$lang-$dark-$demo'),
          title: demo ? 'Hanna Installment (DEMO)' : 'Hanna Installment',
          debugShowCheckedModeBanner: false,
          theme: _buildTheme(p, dark),
          // Desktop: mouse se bhi drag-scroll (touch-screen POS jaisa).
          scrollBehavior: const _DesktopScrollBehavior(),
          builder: (context, child) => Directionality(
            textDirection: lang == 'ur' ? TextDirection.rtl : TextDirection.ltr,
            child: _BottomSystemBarGuard(
              background: p.bg,
              // PC: bayen menu (login ke baad), phir screen beech mein.
              child: DesktopShell(
                navy: p.navy,
                title: demo ? 'Hanna Installment (DEMO)' : 'Hanna Installment',
                child: _DesktopFrame(
                background: p.bg,
                // Demo dukaan har screen par saaf nazar aaye, taake asal hisaab samajh kar entry na ho.
                child: demo
                    ? Banner(
                        message: 'DEMO',
                        location: BannerLocation.topEnd,
                        color: const Color(0xFFD97706),
                        child: child!,
                      )
                    : child!,
              ),
              ),
            ),
          ),
          // Session hai to seedha dashboard, warna login/setup.
          // License: pehle sahi key, phir login (license_screen.dart LicenseGate).
          home: LicenseGate(child: Session.isLoggedIn ? const InstallmentHomeScreen() : const LoginScreen()),
        );
      },
    );
  }
}

/// Poori app ka ThemeData ThemeManager ke palette se: dialog, bottom sheet, popup menu, card, text-field
/// aur unstyled Text bhi dark/light mein palette ke rang lete hain (pehle Material ke apne seeded rang the).
/// Sirf stable ColorScheme/ThemeData fields — component themes (DialogTheme wagaira) jaan boojh kar nahi,
/// kyunke naye Flutter versions mein unke class naam badal gaye hain.
ThemeData _buildTheme(AppPalette p, bool dark) {
  final brightness = dark ? Brightness.dark : Brightness.light;
  final scheme = ColorScheme.fromSeed(seedColor: p.navy, brightness: brightness).copyWith(
    surface: p.cardWhite,
    onSurface: p.textDark,
    onSurfaceVariant: p.textMuted,
    surfaceContainerLowest: p.cardWhite,
    surfaceContainerLow: p.cardWhite,
    surfaceContainer: p.cardWhite,
    surfaceContainerHigh: p.cardWhite,
    surfaceContainerHighest: p.fieldFill,
    outline: p.textMuted,
    outlineVariant: p.border,
    error: p.red,
  );
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: p.bg,
    canvasColor: p.cardWhite,
    dividerColor: p.border,
    // Executive design: har Card, AppBar, ListTile aur button ek hi andaz mein (jamuni + sunehra).
    cardTheme: CardThemeData(
      color: p.cardWhite,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shadowColor: p.navy.withOpacity(0.08),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: p.border, width: 0.8)),
    ),
    appBarTheme: AppBarTheme(
      backgroundColor: p.navy,
      foregroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: Border(bottom: BorderSide(color: p.gold.withOpacity(0.85), width: 1.6)),
      titleTextStyle: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w700, letterSpacing: 0.2),
    ),
    listTileTheme: ListTileThemeData(iconColor: p.navyInk),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: p.navy,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: p.navy,
        foregroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.navy,
      foregroundColor: p.goldLight,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16), side: BorderSide(color: p.gold.withOpacity(0.6))),
    ),
    fontFamily: 'Roboto',
  );
  return base.copyWith(textTheme: base.textTheme.apply(bodyColor: p.textDark, displayColor: p.textDark));
}

bool get _isDesktop => !kIsWeb && (Platform.isWindows || Platform.isLinux || Platform.isMacOS);

/// Screens mobile ke liye bani hain. Bari (desktop) window mein unhein khinchne ke bajaye beech mein
/// aik hadd (900 px) tak chaura rakhte hain; phone / tablet par kuch nahi badalta.
class _DesktopFrame extends StatelessWidget {
  const _DesktopFrame({required this.child, required this.background});
  final Widget child;
  final Color background;

  static const double maxWidth = 1100;
  static const double wideMaxWidth = 1600; // dashboard (desktopWideScreen) ke liye

  @override
  Widget build(BuildContext context) {
    if (!_isDesktop) return child;
    return ColoredBox(
      color: background,
      child: ValueListenableBuilder<bool>(
        valueListenable: desktopWideScreen,
        child: child,
        builder: (context, wide, c) => Center(
          child: ConstrainedBox(constraints: BoxConstraints(maxWidth: wide ? wideMaxWidth : maxWidth), child: c),
        ),
      ),
    );
  }
}

/// Android 15+ (targetSdk 35/36) edge-to-edge zabardasti karta hai: neeche wali system bar (back/home)
/// screen ke upar aa jaati hai, aur jin ListView par apni padding di hui hai unka aakhri button
/// (maslan Settings ka Logout) us ke neeche chhup jata hai. Poori app ko bar ke upar khatam karo,
/// bar ke peeche app ka background rang. Keyboard khula ho to Flutter `padding.bottom` khud 0 kar
/// deta hai, is liye keyboard ke saath faltu khali jagah nahi banti.
class _BottomSystemBarGuard extends StatelessWidget {
  const _BottomSystemBarGuard({required this.child, required this.background});
  final Widget child;
  final Color background;

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    if (bottom <= 0) return child;
    return ColoredBox(
      color: background,
      child: Padding(
        padding: EdgeInsets.only(bottom: bottom),
        child: MediaQuery.removePadding(context: context, removeBottom: true, child: child),
      ),
    );
  }
}

class _DesktopScrollBehavior extends MaterialScrollBehavior {
  const _DesktopScrollBehavior();

  /// PC: mouse se khench kar scroll band — text select karte / button dabate waqt page khisak jata tha.
  /// Scroll ab mouse wheel, touchpad aur scrollbar (pakar kar khenchein) se. Touch-screen PC par ungli se drag chalta hai.
  /// Phone / tablet par mouse drag pehle ki tarah chalu.
  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.unknown,
        if (!_isDesktop) PointerDeviceKind.mouse,
      };

  /// PC: lambi screens par scrollbar hamesha nazar aaye (pehle sirf mouse upar lane par patla sa aata tha),
  /// chaura ho aur mouse se pakar kar khencha ja sake. Sirf upar-neeche wali lists; horizontal pehle jaisi.
  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) {
    if (!_isDesktop || axisDirectionToAxis(details.direction) != Axis.vertical) {
      return super.buildScrollbar(context, child, details);
    }
    return Scrollbar(
      controller: details.controller,
      thumbVisibility: true,
      interactive: true,
      thickness: 10,
      radius: const Radius.circular(8),
      child: child,
    );
  }
}


/// App start na ho sake to ye screen (theme / zabaan / DB par bharosa nahi — sab saada).
class _StartupErrorApp extends StatelessWidget {
  const _StartupErrorApp({required this.error, required this.stack});
  final String error;
  final String stack;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Builder(
        builder: (context) => Scaffold(
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Icon(Icons.error_outline, size: 56, color: Colors.red),
                const SizedBox(height: 12),
                const Text('App start nahi ho saki',
                    textAlign: TextAlign.center, style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                const Text(
                  'Aap ka data phone mein mehfooz hai. Pehle "Dobara koshish" dabayein. Phir bhi na chale to '
                  '"Error copy" kar ke support ko bhejein — app uninstall NA karein.',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: SingleChildScrollView(
                    child: SelectableText(error, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: main,
                  icon: const Icon(Icons.refresh),
                  label: const Text('Dobara koshish (Retry)'),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: 'Startup error\n$error\n\n$stack'));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context)
                          .showSnackBar(const SnackBar(content: Text('Error copy ho gaya')));
                    }
                  },
                  icon: const Icon(Icons.copy),
                  label: const Text('Error copy'),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

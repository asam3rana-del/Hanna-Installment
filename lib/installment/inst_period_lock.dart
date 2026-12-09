import 'package:intl/intl.dart';
import 'package:sqflite/sqflite.dart' show DatabaseExecutor;

import '../db/app_database.dart';
import '../db/user_repository.dart';
import '../services/session.dart';

// Mahina band (period lock). Maalik kisi tareekh tak hisaab band kar de => us se pehle ki tareekh wali koi
// wasooli, sale, khareed, adaigi na nayi ban sake, na badle, na delete ho. Purani report baad mein chupke se
// nahi badalti. Kholna (lock peeche karna) sirf admin, wajah ke sath, audit mein.
// `app_settings['inst_lock_until']` = ms (us din se pehle sab band); sync hota hai (syncedAppSettingKeys).

/// Pure: [at] band hai? (0 = koi lock nahi)
bool instIsLocked(int at, int lockUntil) => lockUntil > 0 && at < lockUntil;

/// Mahine [m] ke baad wala din 00:00 (us mahine tak band).
int instLockEndOfMonth(DateTime m) => DateTime(m.year, m.month + 1, 1).millisecondsSinceEpoch;

class InstPeriodLock {
  InstPeriodLock._();
  static const settingKey = 'inst_lock_until';

  static Future<int> lockedUntil() async {
    final v = await UserRepository.instance.getSetting(settingKey);
    return int.tryParse(v ?? '') ?? 0;
  }

  static String label(int until) =>
      until <= 0 ? '' : DateFormat('dd MMM yyyy').format(DateTime.fromMillisecondsSinceEpoch(until).subtract(const Duration(days: 1)));

  /// Har likhne wale kaam se pehle: [at] = us entry ki tareekh (purani entry badalne / mitane par us ki apni tareekh).
  static Future<void> check(int at) async {
    final l = await lockedUntil();
    if (instIsLocked(at, l)) {
      throw ArgumentError('Hisaab ${label(l)} tak band (lock) hai. Is tareekh ki entry na ban sakti hai, na badal sakti hai. '
          'Zaroori ho to Admin: Reports → Mahina Band se kholein.');
    }
  }

  /// Transaction ke andar wala check (db ke bajaye usi [ex] se parhta hai — sqflite mein transaction ke andar
  /// bahar ka db istemal karna atak jata hai).
  static Future<void> checkIn(DatabaseExecutor ex, int at) async {
    final rows = await ex.query('app_settings', columns: ['value'], where: 'key = ?', whereArgs: [settingKey], limit: 1);
    final l = rows.isEmpty ? 0 : (int.tryParse('${rows.first['value'] ?? ''}') ?? 0);
    if (instIsLocked(at, l)) {
      throw ArgumentError('Hisaab ${label(l)} tak band (lock) hai. Is tareekh ka kharcha / entry nahi ban sakti.');
    }
  }

  /// Sirf admin. [until] = is din 00:00 se pehle sab band; 0 = lock hatao. Peeche karna (kholna) wajah maangta hai.
  static Future<void> setLock(int until, {String reason = ''}) async {
    if (!Session.isAdmin) throw ArgumentError('Sirf Admin hisaab band / khol sakta hai.');
    final old = await lockedUntil();
    if (until < old && reason.trim().isEmpty) throw ArgumentError('Band hisaab kholne ki wajah likhein.');
    await UserRepository.instance.setSetting(settingKey, '$until');
    final db = await AppDatabase.instance.database;
    await db.insert('audit', {
      'username': Session.username ?? 'unknown',
      'action': until < old ? 'inst_period_unlock' : 'inst_period_lock',
      'reference': settingKey,
      'details': '${label(old).isEmpty ? '-' : label(old)} -> ${label(until).isEmpty ? '-' : label(until)}'
          '${reason.trim().isEmpty ? '' : ' | ${reason.trim()}'}',
      'createdAt': DateTime.now().millisecondsSinceEpoch,
    });
  }
}

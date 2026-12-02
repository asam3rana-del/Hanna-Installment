import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

/// Backup mein tasveerein (KYC: CNIC / chehra, zamin, dastakhat, anguthe ka nishan — `kyc_photos/` folder).
///
/// Backup ek hi encrypted DB file hai; tasveerein usi snapshot ke andar ek alag table [table] mein BLOB ban kar jati
/// hain (sirf snapshot mein — live DB mein kabhi nahi). Restore par DB badalne ke baad yahi table se files wapas
/// folder mein likhi jati hain aur table mita diya jata hai. Purana backup (bina tasveer) restore ho to device ki
/// tasveerein waisi hi rehti hain.
class BackupPhotos {
  BackupPhotos._();

  static const table = '_hanna_backup_files';

  /// Backup bohat bara na ho: is se zyada tasveerein (naye pehle) shamil nahi; [lastSkipped] mein ginti.
  /// (Backup poori file memory mein encrypt hoti hai — is liye had mobile ki RAM ke hisaab se.)
  static const maxTotalBytes = 60 * 1024 * 1024;

  static int lastSkipped = 0;

  static final _nameRe = RegExp(r'^([cgp])_(\d+)_([A-Za-z]+)_(\d+)\.jpg$');

  static Future<Directory> kycDir() async {
    final base = await getApplicationDocumentsDirectory();
    return Directory(p.join(base.path, 'kyc_photos'));
  }

  /// PURE (test): har (owner, id, kind) ki sirf sab se nayi file; naye pehle.
  static List<File> latestFiles(Directory dir) {
    if (!dir.existsSync()) return const [];
    final best = <String, (int, File)>{};
    for (final e in dir.listSync()) {
      if (e is! File) continue;
      final m = _nameRe.firstMatch(p.basename(e.path));
      if (m == null) continue;
      final k = '${m.group(1)}_${m.group(2)}_${m.group(3)}';
      final ts = int.parse(m.group(4)!);
      if (!best.containsKey(k) || ts > best[k]!.$1) best[k] = (ts, e);
    }
    final list = best.values.toList()..sort((a, b) => b.$1.compareTo(a.$1));
    return [for (final x in list) x.$2];
  }

  /// Snapshot DB ([dbPath], live DB nahi!) mein tasveerein daalo. Kitni daali.
  static Future<int> embed(String dbPath, {Directory? dir}) async {
    lastSkipped = 0;
    final files = latestFiles(dir ?? await kycDir());
    final db = await openDatabase(dbPath, singleInstance: false);
    var n = 0;
    try {
      await db.execute('CREATE TABLE IF NOT EXISTS $table (name TEXT PRIMARY KEY, data BLOB NOT NULL)');
      await db.delete(table);
      var total = 0;
      for (final f in files) {
        final bytes = await f.readAsBytes();
        if (total + bytes.length > maxTotalBytes) {
          lastSkipped++;
          continue;
        }
        total += bytes.length;
        await db.insert(table, {'name': p.basename(f.path), 'data': bytes}, conflictAlgorithm: ConflictAlgorithm.replace);
        n++;
      }
    } finally {
      await db.close();
    }
    return n;
  }

  /// Restore ke baad (live DB band ho, [dbPath] = naya restore hua DB): backup mein tasveerein hon to folder unhi se
  /// bharo (purani ids ki tasveerein naye data par ghalat lag sakti thin — is liye pehle saaf; safety backup mein
  /// woh mehfooz hain), phir table mita do. -1 = backup mein tasveerein thi hi nahi (purana backup, folder waisa hi).
  static Future<int> extract(String dbPath, {Directory? dir}) async {
    final db = await openDatabase(dbPath, singleInstance: false);
    try {
      final has = await db.rawQuery("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", [table]);
      if (has.isEmpty) return -1;
      final d = dir ?? await kycDir();
      if (!await d.exists()) await d.create(recursive: true);
      for (final e in d.listSync()) {
        if (e is File && _nameRe.hasMatch(p.basename(e.path))) {
          try {
            e.deleteSync();
          } catch (_) {}
        }
      }
      var n = 0;
      // Ek ek kar ke (bari tasveerein memory mein ek saath nahi).
      final names = [for (final r in await db.query(table, columns: ['name'])) '${r['name']}'];
      for (final name in names) {
        if (!_nameRe.hasMatch(name)) continue; // sirf apne naam — path ke khel nahi
        final r = await db.query(table, columns: ['data'], where: 'name = ?', whereArgs: [name], limit: 1);
        final data = r.isEmpty ? null : r.first['data'];
        if (data is List<int>) {
          await File(p.join(d.path, name)).writeAsBytes(data, flush: true);
          n++;
        }
      }
      await db.execute('DROP TABLE IF EXISTS $table');
      return n;
    } finally {
      await db.close();
    }
  }
}

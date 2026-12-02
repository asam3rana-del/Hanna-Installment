import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:hanna_installment/backup/backup_photos.dart';

/// Backup mein tasveerein: snapshot DB ke andar jati hain, restore par folder mein wapas, table mit jata hai.
void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  late Directory tmp;
  late Directory photos;
  late String dbPath;

  setUp(() async {
    tmp = await Directory.systemTemp.createTemp('ah_bphotos_');
    photos = Directory(p.join(tmp.path, 'kyc_photos'))..createSync();
    dbPath = p.join(tmp.path, 'snap.db');
    final db = await openDatabase(dbPath, singleInstance: false);
    await db.execute('CREATE TABLE customers (id INTEGER PRIMARY KEY, name TEXT)');
    await db.close();
    File(p.join(photos.path, 'c_5_cnicF_100.jpg')).writeAsBytesSync([1, 2, 3]);
    File(p.join(photos.path, 'c_5_cnicF_200.jpg')).writeAsBytesSync([4, 5, 6]); // nayi wali
    File(p.join(photos.path, 'p_9_thumbC_150.jpg')).writeAsBytesSync([7, 8]);
    File(p.join(photos.path, 'notes.txt')).writeAsStringSync('ignore');
  });

  tearDown(() async => tmp.delete(recursive: true));

  test('sirf har tasveer ki nayi file, naye pehle', () {
    final l = BackupPhotos.latestFiles(photos).map((f) => p.basename(f.path)).toList();
    expect(l, ['c_5_cnicF_200.jpg', 'p_9_thumbC_150.jpg']);
  });

  test('embed => restore: folder backup jaisa, ghalat (purani) tasveer hat jati, table mit jata', () async {
    expect(await BackupPhotos.embed(dbPath, dir: photos), 2);
    // Doosra phone: purane data ki tasveer jo restore ke baad ghalat customer par lagti
    for (final f in photos.listSync()) {
      f.deleteSync();
    }
    File(p.join(photos.path, 'c_5_photo_999.jpg')).writeAsBytesSync([9]);
    expect(await BackupPhotos.extract(dbPath, dir: photos), 2);
    final names = photos.listSync().map((f) => p.basename(f.path)).toSet();
    expect(names, {'c_5_cnicF_200.jpg', 'p_9_thumbC_150.jpg'});
    expect(File(p.join(photos.path, 'c_5_cnicF_200.jpg')).readAsBytesSync(), [4, 5, 6]);
    final db = await openDatabase(dbPath, singleInstance: false);
    final t = await db.rawQuery("SELECT 1 FROM sqlite_master WHERE name = ?", [BackupPhotos.table]);
    await db.close();
    expect(t, isEmpty);
  });

  test('purana backup (tasveerein nahi) => device ki tasveerein waisi hi', () async {
    expect(await BackupPhotos.extract(dbPath, dir: photos), -1);
    expect(File(p.join(photos.path, 'c_5_cnicF_100.jpg')).existsSync(), isTrue);
  });
}

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:hanna_installment/backup/backup_helper.dart';

/// Phone ke backups ki safai: naye rakho, purane mitao (naam ki tareekh se).
void main() {
  File f(String stamp, {bool photos = false}) => File('/x/HannaInst_AB12_backup_$stamp${photos ? '_photos' : ''}.ibbackup');

  test('sab se naye [keep] rakhe, baqi purane mitane layaq', () {
    final files = [f('2026-11-01_10-00'), f('2026-12-01_09-00'), f('2026-11-15_08-30'), f('2026-12-02_07-00')];
    final drop = BackupHelper.pickOldBackups(files, 2).map((e) => e.path).toList();
    expect(drop, ['/x/HannaInst_AB12_backup_2026-11-15_08-30.ibbackup', '/x/HannaInst_AB12_backup_2026-11-01_10-00.ibbackup']);
  });

  test('alag device tag ho to bhi tareekh se; bina tareekh wali file kabhi nahi mitti', () {
    final files = [
      File('/x/HannaInst_ZZ99_backup_2026-11-01_10-00.ibbackup'),
      File('/x/HannaInst_AA11_backup_2026-12-01_09-00.ibbackup'),
      File('/x/meri-file.ibbackup'),
    ];
    final drop = BackupHelper.pickOldBackups(files, 1).map((e) => e.path).toList();
    expect(drop, ['/x/HannaInst_ZZ99_backup_2026-11-01_10-00.ibbackup']);
  });

  test('kam files => kuch nahi mitta', () {
    expect(BackupHelper.pickOldBackups([f('2026-12-01_09-00')], 3), isEmpty);
  });
}

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:shared_preferences/shared_preferences.dart';

import '../app_info.dart';
import '../db/app_database.dart';
import '../sync/branch_config_store.dart';
import '../sync/sync_queue_dao.dart';
import '../sync/sync_repository.dart';
import 'crash_handler.dart';
import 'session.dart';

/// "Masla bhejein": support ko ek hi message mein wo sab jo pehle screenshots se poochna parta tha —
/// version, phone / PC, branch, aakhri sync, kitni entries cloud par jani baqi, aur aakhri crash (chhota).
/// Koi customer data (naam, raqam) shamil nahi.
class SupportReport {
  SupportReport._();

  /// Pure (test): lambi crash ko kaat kar.
  static String compose({
    required String app,
    required String build,
    required String platform,
    required String branch,
    required String user,
    required int lastSyncMs,
    required int pending,
    String crash = '',
    int crashMax = 600,
  }) {
    String when(int ms) {
      if (ms <= 0) return 'kabhi nahi';
      final d = DateTime.fromMillisecondsSinceEpoch(ms);
      String two(int v) => v.toString().padLeft(2, '0');
      return '${two(d.day)}/${two(d.month)}/${d.year} ${two(d.hour)}:${two(d.minute)}';
    }

    final c = crash.trim();
    final b = StringBuffer()
      ..writeln('Masla / Support — $app')
      ..writeln('Build: ${build.isEmpty ? '-' : build} · $platform')
      ..writeln('Branch: ${branch.isEmpty ? '-' : branch} · User: ${user.isEmpty ? '-' : user}')
      ..writeln('Aakhri poori sync: ${when(lastSyncMs)} · Cloud par jana baqi: $pending')
      ..writeln()
      ..writeln('Masla (yahan likhein): ');
    if (c.isNotEmpty) {
      b
        ..writeln()
        ..writeln('Aakhri crash:')
        ..writeln(c.length > crashMax ? '${c.substring(0, crashMax)}…' : c);
    }
    return b.toString().trimRight();
  }

  static Future<String> build() async {
    var pending = 0;
    try {
      pending = await SyncQueueDao(await AppDatabase.instance.database).pendingCount();
    } catch (_) {}
    var last = 0;
    var crash = '';
    try {
      final p = await SharedPreferences.getInstance();
      last = p.getInt(SyncRepository.prefsLastFullPull) ?? 0;
      crash = await CrashHandler.getLastCrash() ?? '';
    } catch (_) {}
    final platform = kIsWeb ? 'web' : (Platform.isWindows ? 'Windows PC' : (Platform.isAndroid ? 'Android' : Platform.operatingSystem));
    return compose(
      app: AppInfo.appName,
      build: AppInfo.build,
      platform: platform,
      branch: BranchConfigStore.current,
      user: Session.username ?? '',
      lastSyncMs: last,
      pending: pending,
      crash: crash,
    );
  }
}

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:hanna_installment/sync/clock_check.dart';
import 'package:hanna_installment/models/misc_entities.dart';
import 'package:hanna_installment/sync/sync_pull_plan.dart' show changedCollectionsFor;
import 'package:hanna_installment/sync/sync_queue_dao.dart';
import 'package:hanna_installment/sync/sync_repository.dart';
import 'package:hanna_installment/sync/sync_types.dart';

/// Phase 10: SyncQueueDao + SyncRepository.syncNow (push -> pull -> apply), Kotlin SyncRepository jaisa.
/// Pull ko tab tak rokta hai jab tak [gate] complete na ho (restore beech mein shuru karne ke liye).
class SlowPullFake extends FakeBackend {
  SlowPullFake({super.result});
  final gate = Completer<void>();
  final started = Completer<void>();
  @override
  Future<PullResult> pull(int since) async {
    if (!started.isCompleted) started.complete();
    await gate.future;
    return super.pull(since);
  }
}

class FakeBackend implements SyncBackend {
  final Set<String> failIds;

  /// entityId -> push par phenka jane wala error.
  final Map<String, Object> throwIds;
  Object? pullError;
  PullResult result;
  final pushed = <String>[];
  int? pulledSince;
  int applied = 0;

  FakeBackend({this.failIds = const {}, this.throwIds = const {}, PullResult? result})
      : result = result ?? PullResult(serverTime: 5000);

  @override
  Future<bool> push(SyncQueueEntry entry) async {
    final err = throwIds[entry.entityId];
    if (err != null) throw err;
    if (failIds.contains(entry.entityId)) return false;
    pushed.add(entry.entityId);
    return true;
  }

  @override
  Future<PullResult> pull(int since) async {
    pulledSince = since;
    if (pullError != null) throw pullError!;
    return result;
  }

  @override
  Future<void> applyServerChanges(Database db, PullResult changes) async => applied++;

  @override
  bool isPermissionDenied(Object e) => e is StateError;

  @override
  String permissionDeniedMessage() => 'denied!';
}

/// Heartbeat wala fake: `hb` cloud ka marker; push par badalta hai.
class HeartbeatFake extends FakeBackend implements SyncHeartbeat {
  String hb = 'h1';
  int pulls = 0;
  bool readFails = false;
  HeartbeatFake({super.result});

  @override
  Future<PullResult> pull(int since) {
    pulls++;
    return super.pull(since);
  }

  @override
  Future<String> readHeartbeat() async {
    if (readFails) throw StateError('rules');
    return hb;
  }

  @override
  Future<void> bumpHeartbeat() async => hb = '${hb}x';
}

/// Per-collection heartbeat wala fake: `epoch` + `stamps` cloud ke; `oldFormat` = purani build ne doc overwrite kiya.
class StampFake extends HeartbeatFake implements SyncCollectionHeartbeat, ChunkedPull {
  String epoch = 'e1';
  Map<String, String> stamps = {};
  bool oldFormat = false;
  bool failPart = false;
  HeartbeatStamps? _seen;
  final asked = <List<String>>[];
  final bumped = <Set<String>>[];
  StampFake({super.result});

  @override
  Future<String> readHeartbeat() async {
    _seen = null;
    final h = await super.readHeartbeat();
    _seen = oldFormat ? null : (epoch: epoch, stamps: Map<String, String>.from(stamps));
    return h;
  }

  @override
  HeartbeatStamps? get lastStamps => _seen;

  @override
  Future<void> bumpCollections(Set<String> collections) async {
    bumped.add(collections);
    hb = '${hb}x';
    for (final c in collections) {
      stamps[c] = '${(int.tryParse(stamps[c] ?? '0') ?? 0) + 1}';
    }
  }

  @override
  Future<Map<String, List<SyncDoc>>> pullPart(int since, List<String> collections) async {
    if (failPart) throw Exception('SocketException: connection reset');
    asked.add(collections);
    return {};
  }
}

/// Firebase ki roz ki hadd khatam: heartbeat parhte hi resource-exhausted.
class QuotaHeartbeatFake extends HeartbeatFake {
  @override
  Future<String> readHeartbeat() async => throw Exception('[cloud_firestore/resource-exhausted] Quota exceeded.');
}

/// Hisson wali pull: [failOnce] wala hissa pehli dafa net error.
class ChunkedFake extends FakeBackend implements ChunkedPull {
  final Map<String, List<SyncDoc>> cloud;
  int? failOnce;
  final asked = <List<String>>[];
  ChunkedFake(this.cloud, {this.failOnce});

  @override
  Future<Map<String, List<SyncDoc>>> pullPart(int since, List<String> collections) async {
    final i = asked.length;
    asked.add(collections);
    if (failOnce != null && i == failOnce) {
      failOnce = null;
      throw Exception('SocketException: connection reset');
    }
    return {for (final c in collections) if (cloud[c] != null) c: cloud[c]!};
  }
}

Future<Database> _memDb() async {
  final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath);
  await db.execute('''
    CREATE TABLE sync_queue (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      entityType TEXT NOT NULL, entityId TEXT NOT NULL, operation TEXT NOT NULL,
      payloadJson TEXT NOT NULL, createdAt INTEGER NOT NULL, syncedAt INTEGER,
      retryCount INTEGER NOT NULL DEFAULT 0, lastError TEXT)
  ''');
  return db;
}

SyncQueueEntry _e(String id, {int at = 1, String type = 'customer', String op = 'upsert', int? synced, int retry = 0}) =>
    SyncQueueEntry(
        entityType: type, entityId: id, operation: op, payloadJson: '{}', createdAt: at, syncedAt: synced, retryCount: retry);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  group('SyncQueueDao', () {
    late Database db;
    late SyncQueueDao q;
    setUp(() async {
    ClockCheck.serverNow = () async => null; // network nahi (ghadi check band)
    ClockCheck.resetForTest();
      db = await _memDb();
      q = SyncQueueDao(db);
    });
    tearDown(() => db.close());

    test('pending: purani pehle, synced aur retry>=10 bahar, limit', () async {
      await q.enqueue(_e('b', at: 20));
      await q.enqueue(_e('a', at: 10));
      await q.enqueue(_e('done', at: 5, synced: 99));
      await q.enqueue(_e('stuck', at: 6, retry: 10));
      expect((await q.pending()).map((e) => e.entityId), ['a', 'b']);
      expect((await q.pending(limit: 1)).single.entityId, 'a');
      expect((await q.stuck()).single.entityId, 'stuck');
    });

    test('markFailed retry badhata hai; 10 ke baad pending se nikal kar stuck; resetRetry wapas', () async {
      final id = await q.enqueue(_e('x'));
      for (var i = 0; i < 10; i++) {
        await q.markFailed(id, 'boom');
      }
      expect(await q.pending(), isEmpty);
      final st = (await q.stuck()).single;
      expect(st.retryCount, 10);
      expect(st.lastError, 'boom');
      await q.resetRetry(id);
      final back = (await q.pending()).single;
      expect(back.retryCount, 0);
      expect(back.lastError, isNull);
      await q.markFailed(id, 'e');
      for (var i = 0; i < 9; i++) {
        await q.markFailed(id, 'e');
      }
      await q.resetAllStuck();
      expect((await q.pending()).single.retryCount, 0);
    });

    test('pendingForEntity vs AnyRetry vs pendingCountForEntity', () async {
      await q.enqueue(_e('p1', type: 'supplier', op: 'delta', at: 1));
      await q.enqueue(_e('p1', type: 'supplier', op: 'delta', at: 2, retry: 10));
      await q.enqueue(_e('p1', type: 'supplier', op: 'upsert', at: 3));
      await q.enqueue(_e('p1', type: 'supplier', op: 'delta', at: 4, synced: 50));
      expect((await q.pendingForEntity('supplier', 'p1', 'delta')).length, 1);
      expect((await q.pendingForEntityAnyRetry('supplier', 'p1', 'delta')).length, 2);
      expect(await q.pendingCountForEntity('supplier', 'p1'), 3);
      expect(await q.pendingCount(), 3);
    });

    test('pruneSynced sirf purani synced rows hatata hai', () async {
      await q.enqueue(_e('old', synced: 100));
      await q.enqueue(_e('new', synced: 900));
      await q.enqueue(_e('unsynced'));
      await q.pruneSynced(500);
      final rows = await db.query('sync_queue', orderBy: 'entityId');
      expect(rows.map((r) => r['entityId']), ['new', 'unsynced']);
    });
  });

  group('SyncRepository.syncNow', () {
    late Database db;
    late SyncQueueDao q;
    setUp(() async {
    ClockCheck.serverNow = () async => null; // network nahi (ghadi check band)
    ClockCheck.resetForTest();
      SharedPreferences.setMockInitialValues({});
      db = await _memDb();
      q = SyncQueueDao(db);
      SyncRepository.openDb = () async => db;
      SyncRepository.isCloudReady = () async => true;
      SyncRepository.afterApply = null;
      SyncRepository.nowMs = () => 10 * 24 * 60 * 60 * 1000;
    });
    tearDown(() async {
      SyncRepository.backend = null;
      SyncRepository.forceNextPull = false;
      await db.close();
    });

    test('restore + sync: chalti sync restore ke baad checkpoint nahi likhti; restore ke dauran nayi sync band', () async {
      final fake = SlowPullFake(result: PullResult(customers: [{}], serverTime: 9999));
      SyncRepository.backend = fake;
      final running = SyncRepository.syncNow();
      await fake.started.future; // pull beech mein
      // Restore shuru: chalti sync ka intezar (thora), phir checkpoint 0.
      await SyncRepository.holdForRestore(wait: const Duration(milliseconds: 50));
      await SyncRepository.resetSyncCheckpoint(0);
      final during = await SyncRepository.syncNow();
      expect(during.error, contains('restore'));
      fake.gate.complete(); // purani pull ab poori hui
      final r = await running;
      expect(r.pulledOk, isFalse);
      expect(fake.applied, 0, reason: 'restore ke baad purani pull apply nahi');
      expect(await SyncRepository.lastSyncTime(), 0, reason: 'restore ka reset bacha rahe (dobara poori pull)');
      SyncRepository.releaseAfterRestore();
      expect(SyncRepository.forceNextPull, isTrue);
      final after = await SyncRepository.syncNow();
      expect(after.pulledOk, isTrue);
      expect(fake.pulledSince, 0);
      expect(await SyncRepository.lastSyncTime(), greaterThan(0));
    });

    test('cloud set up nahi => saaf paighaam, kuch push/pull nahi', () async {
      SyncRepository.isCloudReady = () async => false;
      final fake = FakeBackend();
      SyncRepository.backend = fake;
      final r = await SyncRepository.syncNow();
      expect(r.pulledOk, isFalse);
      expect(r.error, startsWith('Cloud sync not set up'));
      expect(fake.pulledSince, isNull);
    });

    test('push: kamyab markSynced, nakaam markFailed("push failed"); phir pull + apply + checkpoint', () async {
      await q.enqueue(_e('ok1', at: 1));
      await q.enqueue(_e('bad', at: 2));
      await q.enqueue(_e('ok2', at: 3));
      final fake = FakeBackend(failIds: {'bad'}, result: PullResult(customers: [{}, {}], sales: [{}], serverTime: 7777));
      SyncRepository.backend = fake;
      final r = await SyncRepository.syncNow();
      expect(fake.pushed, ['ok1', 'ok2']);
      expect(r.pushedCount, 2);
      expect(r.failedCount, 1);
      expect(r.pulledOk, isTrue);
      expect(r.customersReceived, 2);
      expect(r.salesReceived, 1);
      expect(fake.applied, 1);
      expect(fake.pulledSince, 0);
      expect(await SyncRepository.lastSyncTime(), 7777);
      final left = await q.pending();
      expect(left.single.entityId, 'bad');
      expect(left.single.retryCount, 1);
      expect(left.single.lastError, 'push failed');
      expect(r.summary(), 'Sent 2, received 3, 1 failed');
    });

    test('agli sync pichla checkpoint istemal karti hai; resetSyncCheckpoint pull ko pichhe karta hai', () async {
      final fake = FakeBackend(result: PullResult(serverTime: 9000));
      SyncRepository.backend = fake;
      await SyncRepository.syncNow();
      await SyncRepository.syncNow();
      expect(fake.pulledSince, 9000);
      await SyncRepository.resetSyncCheckpoint(1234);
      await SyncRepository.syncNow();
      expect(fake.pulledSince, 1234);
    });

    test('heartbeat: cloud par kuch naya nahi => poori pull nahi; badla / push / Sync Now => pull', () async {
      final fake = HeartbeatFake(result: PullResult(serverTime: 9000));
      SyncRepository.backend = fake;
      await SyncRepository.syncNow(); // pehli dafa: poori pull
      expect(fake.pulls, 1);
      final r = await SyncRepository.syncNow(); // kuch nahi badla: skip
      expect(fake.pulls, 1);
      expect(r.pulledOk, isTrue);
      expect(r.summary(), 'Already up to date');
      fake.hb = 'h2'; // doosre device ne push kiya
      await SyncRepository.syncNow();
      expect(fake.pulls, 2);
      await q.enqueue(_e('mine'));
      await SyncRepository.syncNow(); // apna push => heartbeat sirf humne badla => apne data ki poori pull NAHI (reads)
      expect(fake.pushed, ['mine']);
      expect(fake.pulls, 2);
      fake.hb = '${fake.hb}-other'; // ab doosre device ne push kiya => pull
      await SyncRepository.syncNow();
      expect(fake.pulls, 3);
      SyncRepository.forceNextPull = true;
      await SyncRepository.syncNow();
      expect(fake.pulls, 4);
      fake.readFails = true; // rules mein branch_sync nahi => hamesha pull
      await SyncRepository.syncNow();
      expect(fake.pulls, 5);
    });

    test('quota khatam (pre-flight) => push ki koshish hi nahi, saaf paighaam', () async {
      await q.enqueue(_e('a'));
      final fake = QuotaHeartbeatFake();
      SyncRepository.backend = fake;
      final r = await SyncRepository.syncNow();
      expect(fake.pushed, isEmpty);
      expect(r.pulledOk, isFalse);
      expect(r.error, quotaExhaustedMessage);
    });

    test('heartbeat: ghanta guzar jaye to wahi heartbeat hone par bhi poori pull', () async {
      final fake = HeartbeatFake(result: PullResult(serverTime: 9000));
      SyncRepository.backend = fake;
      await SyncRepository.syncNow();
      final t0 = SyncRepository.nowMs();
      SyncRepository.nowMs = () => t0 + SyncRepository.fullPullEveryMs + 1;
      await SyncRepository.syncNow();
      expect(fake.pulls, 2);
    });

    // Pehli sync (checkpoint 0) hisson wali catch-up pull hoti hai (`pullPart`, `pull()` nahi) — usay yahan se aage
    // ginte nahi: `fake.pulls` sirf poori `pull()` ginta hai, `fake.asked` sirf partial pull ke baad ka.
    Future<StampFake> firstSyncDone() async {
      final fake = StampFake(result: PullResult(serverTime: 9000));
      SyncRepository.backend = fake;
      await SyncRepository.syncNow();
      fake.asked.clear();
      expect(fake.pulls, 0);
      return fake;
    }

    test('per-collection heartbeat: sirf badli hui collections pull (pull order mein), poori pull nahi', () async {
      final fake = await firstSyncDone();
      fake.hb = 'h2';
      fake.stamps = {'inst_payments': '5'};
      final r = await SyncRepository.syncNow();
      expect(r.pulledOk, isTrue);
      expect(fake.pulls, 0);
      expect(fake.asked, [
        ['inst_payments']
      ]);
      fake.hb = 'h3';
      fake.stamps = {'inst_payments': '5', 'inst_plans': '3', 'customers': '7'};
      await SyncRepository.syncNow();
      expect(fake.pulls, 0);
      expect(fake.asked.last, ['customers', 'inst_plans']); // inst_payments nahi badla; pull order (customers pehle)
      await SyncRepository.syncNow(); // kuch nahi badla
      expect(fake.asked.length, 2);
    });

    test('per-collection heartbeat: epoch badle / purani build ka doc / resync => poori pull', () async {
      final fake = await firstSyncDone();
      fake.hb = 'h2';
      fake.epoch = 'e2';
      await SyncRepository.syncNow();
      expect(fake.pulls, 1);
      fake.hb = 'h3';
      fake.oldFormat = true;
      await SyncRepository.syncNow();
      expect(fake.pulls, 2);
      fake.oldFormat = false;
      fake.hb = 'h4';
      await SyncRepository.syncNow(); // purani (oldFormat) pull par stamps nahi bache => poori pull, phir stamps yaad
      expect(fake.pulls, 3);
      fake.hb = 'h5';
      fake.stamps = {'customers': '1'};
      await SyncRepository.syncNow();
      expect(fake.pulls, 3);
      expect(fake.asked.last, ['customers']);
      await SyncRepository.resetSyncCheckpoint(1234);
      fake.hb = 'h6';
      await SyncRepository.syncNow();
      expect(fake.pulls, 4);
      expect(fake.pulledSince, 1234);
    });

    test('per-collection heartbeat: apna push sirf apni collection ka stamp badle, apne data ki pull nahi', () async {
      final fake = await firstSyncDone();
      await q.enqueue(_e('mine')); // entityType 'customer' => collection 'customers'
      await SyncRepository.syncNow();
      expect(fake.bumped, [
        {'customers'}
      ]);
      expect(fake.pulls, 0);
      expect(fake.asked, isEmpty);
      fake.hb = '${fake.hb}-other';
      fake.stamps = {...fake.stamps, 'inst_items': '1'};
      await SyncRepository.syncNow();
      expect(fake.asked, [
        ['inst_items'] // humari 'customers' wali tabdeeli "dekhi hui" thi
      ]);
    });

    test('per-collection heartbeat: apne push ke dauran doosre device ne aur collection badli => wo bhi foran pull', () async {
      final fake = await firstSyncDone();
      await q.enqueue(_e('mine')); // customers
      // Pre-flight ke baad, humare bump se pehle doosre device ne inst_items likha:
      final orig = fake.stamps;
      fake.stamps = {...orig, 'inst_items': '1'};
      await SyncRepository.syncNow();
      expect(fake.bumped, [
        {'customers'}
      ]);
      expect(fake.asked, [
        ['customers', 'inst_items'] // "dekha hua" nahi maana — dono foran
      ]);
    });

    test('per-collection heartbeat: partial pull fail => stamps yaad nahi, agli sync wahi collections dobara', () async {
      final fake = await firstSyncDone();
      fake.hb = 'h2';
      fake.stamps = {'inst_plans': '1'};
      fake.failPart = true;
      final bad = await SyncRepository.syncNow();
      expect(bad.pulledOk, isFalse);
      fake.failPart = false;
      await SyncRepository.syncNow();
      expect(fake.asked, [
        ['inst_plans']
      ]);
    });

    test('per-collection heartbeat: ghante ki poori pull phir bhi hoti hai', () async {
      final fake = await firstSyncDone();
      final t0 = SyncRepository.nowMs();
      SyncRepository.nowMs = () => t0 + SyncRepository.fullPullEveryMs + 1;
      fake.hb = 'h2';
      fake.stamps = {'inst_plans': '1'};
      await SyncRepository.syncNow();
      expect(fake.pulls, 1);
      expect(fake.asked, isEmpty);
    });

    test('changedCollectionsFor: epoch / stamps na hon => null; badli hui collections pull order mein', () {
      const a = (epoch: 'e', stamps: {'inst_plans': '1', 'customers': '1'});
      expect(changedCollectionsFor(null, a), isNull);
      expect(changedCollectionsFor(a, null), isNull);
      expect(changedCollectionsFor(a, (epoch: 'x', stamps: const {'customers': '1'})), isNull);
      expect(changedCollectionsFor(a, a), isEmpty);
      // 'zzz' pullCollections mein nahi => ignore; pull order: customers pehle, inst_plans baad mein
      expect(changedCollectionsFor(a, (epoch: 'e', stamps: const {'inst_plans': '2', 'customers': '2', 'zzz': '1'})),
          ['customers', 'inst_plans']);
    });

    test('branch code nahi => pulledOk false, checkpoint/apply nahi, push phir bhi hua', () async {
      await q.enqueue(_e('a'));
      final fake = FakeBackend()..pullError = const BranchNotConfiguredException('no branch');
      SyncRepository.backend = fake;
      final r = await SyncRepository.syncNow();
      expect(r.pulledOk, isFalse);
      expect(r.error, 'no branch');
      expect(r.pushedCount, 1);
      expect(fake.applied, 0);
      expect(await SyncRepository.lastSyncTime(), 0);
      expect(r.summary(), 'Sync failed: no branch');
    });

    test('permission denied => backend ka insaani paighaam; doosri ghalti => uska text', () async {
      final fake = FakeBackend()..pullError = StateError('x');
      SyncRepository.backend = fake;
      expect((await SyncRepository.syncNow()).error, 'denied!');
      fake.pullError = Exception('no internet');
      expect((await SyncRepository.syncNow()).error, 'no internet');
    });

    test('purani (7 din+) synced rows saaf, taaza rahin; afterApply ka crash sync nahi rokta', () async {
      final now = 10 * 24 * 60 * 60 * 1000;
      await q.enqueue(_e('old', synced: now - 8 * 24 * 60 * 60 * 1000));
      await q.enqueue(_e('fresh', synced: now - 60 * 1000));
      SyncRepository.afterApply = (_) async => throw StateError('repair failed');
      SyncRepository.backend = FakeBackend();
      final r = await SyncRepository.syncNow();
      expect(r.pulledOk, isTrue);
      final ids = (await db.query('sync_queue')).map((e) => e['entityId']).toList();
      expect(ids, ['fresh']);
    });

    test('push ki asli ghalti lastError mein likhi jati hai ("push failed" nahi)', () async {
      await q.enqueue(_e('boom'));
      final fake = FakeBackend(throwIds: {'boom': Exception('Missing field: name')});
      SyncRepository.backend = fake;
      final r = await SyncRepository.syncNow();
      expect(r.failedCount, 1);
      final left = await q.pending();
      expect(left.single.retryCount, 1);
      expect(left.single.lastError, 'Missing field: name');
    });

    test('permission denied: retryCount nahi barhta, baqi push ruk jata hai, pull phir bhi chalta hai', () async {
      await q.enqueue(_e('a', at: 1));
      await q.enqueue(_e('b', at: 2));
      final fake = FakeBackend(throwIds: {'a': const SyncPermissionDeniedException('rules say no')});
      SyncRepository.backend = fake;
      final r = await SyncRepository.syncNow();
      expect(r.pushedCount, 0);
      expect(r.failedCount, 0);
      expect(fake.pushed, isEmpty); // 'b' bhi nahi bheji gayi
      expect(r.pulledOk, isTrue);
      expect(r.pushError, 'rules say no');
      expect(r.summary(), contains('Push blocked: rules say no'));
      final left = await q.pending();
      expect(left.map((e) => e.retryCount), [0, 0]);
    });

    test('offline (SocketException jaisi ghalti): retryCount nahi barhta', () async {
      await q.enqueue(_e('a'));
      final fake = FakeBackend(throwIds: {'a': const SyncOfflineException('no net')});
      SyncRepository.backend = fake;
      await SyncRepository.syncNow();
      expect((await q.pending()).single.retryCount, 0);
    });

    test('catch-up: pehli pull hisson mein; beech mein net gaya to agli sync wahin se (shuru se nahi)', () async {
      const day = 24 * 60 * 60 * 1000;
      final fake = ChunkedFake({
        'customers': [
          {'updatedAt': 9 * day},
        ],
        'inst_payments': [
          {'updatedAt': 9 * day + 5},
          {'updatedAt': 8 * day},
        ],
      }, failOnce: 2);
      SyncRepository.backend = fake;
      final groups = SyncRepository.catchUpGroups();
      expect(groups.expand((g) => g).first, 'customers');

      final r1 = await SyncRepository.syncNow();
      expect(r1.pulledOk, isFalse); // hissa 3 par net gaya
      expect(fake.applied, 2); // pehle 2 hisse apply + yaad
      final p = await SharedPreferences.getInstance();
      expect(p.getInt(SyncRepository.prefsLastSync), isNull);

      fake.asked.clear();
      final r2 = await SyncRepository.syncNow();
      expect(r2.pulledOk, isTrue);
      expect(r2.catchUpPending, isFalse);
      expect(fake.asked.first, groups[2]); // shuru se nahi
      expect(fake.asked, hasLength(groups.length - 2));
      expect(fake.applied, groups.length);
      expect(p.getInt(SyncRepository.prefsLastSync), 9 * day + 5);
      expect(p.getString(SyncRepository.prefsCatchUp), isNull);
    });

    test('catch-up: waqt ki had par ruk kar "baqi" batata hai (worker foran agla hissa)', () async {
      final old = SyncRepository.catchUpBudgetMs;
      SyncRepository.catchUpBudgetMs = -1;
      addTearDown(() => SyncRepository.catchUpBudgetMs = old);
      final fake = ChunkedFake({});
      SyncRepository.backend = fake;
      final r = await SyncRepository.syncNow();
      expect(r.pulledOk, isTrue);
      expect(r.catchUpPending, isTrue);
      expect(r.catchUpDone, 1);
      expect(r.summary(), contains('continuing automatically'));
    });

    test('summary: kuch nahi => Already up to date', () {
      expect(const SyncResult(pushedCount: 0, failedCount: 0, pulledOk: true).summary(), 'Already up to date');
    });
  });
}

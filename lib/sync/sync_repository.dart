import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' show max;
import '../utils/loc.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../db/app_database.dart';
import '../services/demo_mode.dart';
import 'clock_check.dart';
import 'cloud_config_store.dart';
import 'sync_queue_dao.dart';
import 'sync_pull_plan.dart' show assemblePullResult, changedCollectionsFor, pullCollections, syncPullFullOverlap;
import 'sync_push_plan.dart' show collectionFor;
import 'sync_types.dart';

/// Kotlin `SyncRepository.kt` — SyncApi (Firestore) ko local DB se jorta hai.
/// `SyncRepository.syncNow()` ek poora cycle chalata hai:
///   1. sync_queue ki har pending row Firestore par PUSH
///   2. pichli kamyab sync ke baad server par jo badla, PULL
///   3. pulled changes local tables mein APPLY
class SyncRepository {
  SyncRepository._();

  static const String prefsLastSync = 'sync_prefs.last_sync_time';

  /// Aakhri kamyab pull ke waqt ka heartbeat ([SyncHeartbeat]).
  static const String prefsLastHeartbeat = 'sync_prefs.last_heartbeat';

  /// Aakhri poori pull kab hui (ms).
  static const String prefsLastFullPull = 'sync_prefs.last_full_pull';

  /// Aakhri dekhe hue per-collection heartbeat stamps (JSON `{e: epoch, s: {collection: stamp}}`, [SyncCollectionHeartbeat]).
  static const String prefsLastStamps = 'sync_prefs.last_stamps';

  /// Sirf-badli-hui-collections wali pull ka apna checkpoint (ms). Global [prefsLastSync] sirf poori pull badalti hai,
  /// taake ghante wali poori pull ka overlap pehle jaisa rahe. Poori pull par hat jata hai.
  static const String prefsPartialSince = 'sync_prefs.partial_since';

  /// Heartbeat wahi ho tab bhi itni der baad ek poori pull (koi purana build heartbeat na badle to bhi data aaye).
  /// READS: 1 ghante se 3 ghante (poori pull = 43 collections x 2 queries har device par). Beech ke badlao per-collection
  /// heartbeat se aate hain; ye sirf safety net hai.
  static const int fullPullEveryMs = 3 * 60 * 60 * 1000;

  /// Bari pull (pehli dafa, ya [catchUpAfterMs] se koi kamyab poori pull nahi) hisson mein — progress yahan.
  static const String prefsCatchUp = 'sync_prefs.catch_up_v1';
  static const int catchUpAfterMs = 2 * 24 * 60 * 60 * 1000;
  static const int catchUpGroupSize = 3;

  /// Ek sync mein itni der ke baad naya hissa shuru nahi (baqi agli sync — worker foran dobara chalata hai).
  static int catchUpBudgetMs = 45 * 1000;

  /// [pullCollections] ko tarteeb se hisson mein (pehle customers / items, phir plans / payments).
  static List<List<String>> catchUpGroups() => [
        for (var i = 0; i < pullCollections.length; i += catchUpGroupSize)
          pullCollections.sublist(i, i + catchUpGroupSize > pullCollections.length ? pullCollections.length : i + catchUpGroupSize),
      ];

  /// Agli sync heartbeat dekhe baghair poori pull kare (Settings > Sync Now).
  static bool forceNextPull = false;

  /// Push ki had per cycle (Kotlin `pending(limit = 200)`).
  static const int pushBatchLimit = 200;

  /// Synced rows itne purani hon to hata di jati hain (7 din).
  static const int pruneAfterMs = 7 * 24 * 60 * 60 * 1000;

  /// Asli backend (SyncApi) — main() mein set hota hai. Tests fake dete hain.
  static SyncBackend? backend;

  /// "Cloud set up hai?" — default: custom config ya build ka default Firebase app. Tests badalte hain.
  static Future<bool> Function() isCloudReady =
      CloudConfigStore.cloudReady;

  /// Pull ke baad ka safai kaam (Kotlin `SyncQueueHelper.mergeOwnDuplicateExpenses(db)`); SyncQueueHelper
  /// port hone par yahan jurega. Kabhi sync nahi rokta — throw bhi kare to nazar-andaz.
  static Future<void> Function(Database db)? afterApply;

  /// Kamyab sync ke baad (pull theek) — maslan branch ka khulasa cloud par. Intezar nahi hota, ghalti chup.
  static Future<void> Function()? afterSync;

  static void _runAfterSync() {
    final f = afterSync;
    if (f == null) return;
    // ignore: discarded_futures
    f().catchError((Object _) {});
  }

  /// Local DB kholne ka tareeqa — tests in-memory DB dete hain.
  static Future<Database> Function() openDb = () => AppDatabase.instance.database;

  /// Test ke liye clock.
  static int Function() nowMs = () => DateTime.now().millisecondsSinceEpoch;

  /// Pull ka checkpoint `timestampMillis` par wapas — agli syncNow() us waqt ke baad ka sab dobara pull
  /// karegi (Settings "Sync Now" long-press > "Resync from a specific time"). Push queue ko nahi chhoota.
  static Future<void> resetSyncCheckpoint(int timestampMillis) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt(prefsLastSync, timestampMillis);
    await p.remove(prefsLastHeartbeat); // agli sync zaroor poori pull kare
    await p.remove(prefsLastStamps);
    await p.remove(prefsPartialSince);
  }

  static Future<void> _saveStamps(SharedPreferences p, HeartbeatStamps? s) async {
    if (s == null) {
      await p.remove(prefsLastStamps);
    } else {
      await p.setString(prefsLastStamps, jsonEncode({'e': s.epoch, 's': s.stamps}));
    }
  }

  static HeartbeatStamps? _loadStamps(SharedPreferences p) {
    try {
      final raw = p.getString(prefsLastStamps);
      if (raw == null) return null;
      final m = jsonDecode(raw) as Map;
      final e = m['e'];
      final st = m['s'];
      if (e is! String || st is! Map) return null;
      return (epoch: e, stamps: {for (final x in st.entries) '${x.key}': '${x.value}'});
    } catch (_) {
      return null;
    }
  }

  static Future<int> lastSyncTime() async {
    final p = await SharedPreferences.getInstance();
    return p.getInt(prefsLastSync) ?? 0;
  }

  static Future<SyncResult>? _running;

  // ---- Restore + sync ----
  // Masla: restore DB file badal kar pull checkpoint 0 karta hai (taake server ka naya data dobara aaye). Agar
  // usi waqt sync chal rahi ho (pull 90-240 sec), to wo restore ke BAAD apna checkpoint likh deti — reset mit
  // jata, restore wala device server ka naya data kabhi dobara na kheenchta aur devices hamesha mukhtalif rehte.
  // Ab: restore se pehle sync rukti hai ([holdForRestore]), chalti sync ka intezar; aur [_restoreGen] badalne
  // par chalti sync na apply karti na checkpoint likhti.
  static bool _heldForRestore = false;
  static int _restoreGen = 0;

  /// Restore shuru: nayi sync band, chalti ka intezar (zyada se zyada [wait]; phir bhi chal rahi ho to gen guard).
  static Future<void> holdForRestore({Duration wait = const Duration(seconds: 30)}) async {
    _heldForRestore = true;
    _restoreGen++;
    final running = _running;
    if (running == null) return;
    try {
      await running.timeout(wait);
    } catch (_) {/* atki sync: gen guard us ka checkpoint nahi likhne dega */}
  }

  /// Restore khatam (kamyab ya nakaam): sync wapas; agli sync poori pull kare.
  static void releaseAfterRestore() {
    _heldForRestore = false;
    forceNextPull = true;
  }

  /// FIX (do sync ek saath): SyncWorker 5 minute baad intezar chhor deta hai magar Dart mein chalti sync
  /// rukti nahi — agli sync usi waqt doosri copy chala deti thi (wahi queue rows do baar push, do transactions
  /// ek saath apply, checkpoint ki race). Ab pichli abhi chal rahi ho to nayi foran laut aati hai.
  static Future<SyncResult> syncNow() {
    if (_heldForRestore) {
      return Future.value(const SyncResult(
          pushedCount: 0, failedCount: 0, pulledOk: false, error: 'Backup restore is running — sync will resume after it.'));
    }
    final running = _running;
    if (running != null) {
      return Future.value(const SyncResult(
        pushedCount: 0,
        failedCount: 0,
        pulledOk: false,
        error: 'Previous sync is still running (slow internet) — it will finish on its own; try again in a minute.',
      ));
    }
    final f = _syncNowImpl();
    _running = f;
    return f.whenComplete(() {
      if (identical(_running, f)) _running = null;
    });
  }

  /// Chalti sync (agar hai) khatam hone tak ruko — Demo mode badalne se pehle DB band karne ke liye.
  static Future<void> waitIdle() async {
    final running = _running;
    if (running != null) {
      try {
        await running;
      } catch (_) {}
    }
  }

  static Future<SyncResult> _syncNowImpl() async {
    // Demo / training dukaan: kabhi cloud par kuch na jaye, na aaye.
    if (DemoMode.enabled) {
      return const SyncResult(pushedCount: 0, failedCount: 0, pulledOk: false, error: DemoMode.syncBlockedMessage);
    }
    // Kotlin FIX (multi-tenant): koi Firebase project hi nahi => saaf batao, chupke na chalo.
    if (!await isCloudReady()) {
      return SyncResult(
        pushedCount: 0,
        failedCount: 0,
        pulledOk: false,
        error: 'Cloud sync not set up — add your project in Settings > Cloud Sync Setup',
      );
    }
    final api = backend;
    if (api == null) {
      return SyncResult(
          pushedCount: 0, failedCount: 0, pulledOk: false, error: 'Sync backend not initialised');
    }
    // Ghadi bahut ghalat => na push na pull (ghalat waqt wale records doosre devices ka hisaab bigaad dete).
    final clock = await ClockCheck.problem();
    if (clock != null) {
      return SyncResult(pushedCount: 0, failedCount: 0, pulledOk: false, error: clock);
    }

    final gen = _restoreGen;
    final db = await openDb();
    final queue = SyncQueueDao(db);

    var pushed = 0;
    var failed = 0;
    final pushedCollections = <String>{}; // per-collection heartbeat: jin collections mein is sync ne likha
    String? pushBlocked; // server ne push rad kiya (permission denied) — retryCount nahi barhta

    // ---- 0. PRE-FLIGHT (1 read) ----
    // Firebase ki roz ki muft hadd (50K reads) khatam ho to push ki transactions shuru hi na karo: Android par quota
    // ki ghalti transaction ke andar app gira deti thi. Saath heartbeat yaad (apne push ke baad bekar poori pull na ho).
    final hbApi = api is SyncHeartbeat ? api as SyncHeartbeat : null;
    String? hbBefore;
    if (hbApi != null) {
      try {
        hbBefore = await hbApi.readHeartbeat().timeout(const Duration(seconds: 20));
      } catch (e) {
        if (looksLikeQuotaMessage('$e')) {
          return SyncResult(pushedCount: 0, failedCount: 0, pulledOk: false, error: quotaExhaustedMessage);
        }
      }
    }

    // ---- 1. PUSH ----
    // Pehle quota ki wajah se stuck hui entries wapas pending (quota reset ho chuka ho sakta hai).
    await queue.resetQuotaStuck();
    final pending = await queue.pending(limit: pushBatchLimit);
    for (final entry in pending) {
      var ok = false;
      var offline = false;
      String error = 'push failed';
      try {
        // Timeout: koi push (Firestore transaction / sign-in) atak jaye to poori sync hamesha ke liye na ruke.
        ok = await api.push(entry).timeout(const Duration(seconds: 45));
      } catch (e) {
        ok = false; // ek entry ka crash poori sync na roke
        if (e is SyncPermissionDeniedException || api.isPermissionDenied(e)) {
          // Security rules ka masla poori queue ka hai: retryCount na barhao (warna rules theek hone se
          // pehle sab entries 10 baar fail ho kar stuck ho jati hain), baqi bhi abhi na bhejo.
          pushBlocked = e is SyncPermissionDeniedException ? e.message : api.permissionDeniedMessage();
          break;
        }
        offline = isNetworkError(e);
        // FIX: asli wajah PEHLE nikalo — pehle neeche wali line `error` ki default 'push failed' dikhati thi.
        error = _messageOf(e);
        if (error.length > 300) error = error.substring(0, 300);
        // Quota khatam: user ko Sync Now ke natije mein saaf dikhao (chup chap "Already up to date" nahi).
        if (e is SyncOfflineException && looksLikeQuotaMessage(e.message)) pushBlocked = e.message;
        // Push kisi bhi wajah se ruka (sign-in / network / server): asli wajah Sync Now ke natije mein dikhao.
        if (offline) pushBlocked ??= error.length > 200 ? error.substring(0, 200) : error;
      }
      if (offline) {
        // Internet nahi: retryCount na barhao, baqi entries bhi abhi na bhejo (agli sync par chalengi).
        break;
      }
      if (ok) {
        await queue.markSynced(entry.id!);
        pushed++;
        final pc = collectionFor(entry.entityType);
        if (pc != null) pushedCollections.add(pc);
      } else {
        // Asli wajah lastError mein (Sync History / stuck list mein dikhti hai).
        await queue.markFailed(entry.id!, error);
        failed++;
      }
    }

    // Pull step dobara na parhe: kuch push nahi hua to pre-flight wala heartbeat hi taaza hai (1 read bachao).
    String? hbKnown = pushed == 0 ? hbBefore : null;
    if (pushed > 0 && hbApi != null) {
      // Doosre devices ko batao ke naya data aaya (na ho saka to wo ghante wali poori pull mein le lenge).
      try {
        final cb = hbApi is SyncCollectionHeartbeat ? hbApi as SyncCollectionHeartbeat : null;
        if (cb != null && pushedCollections.isNotEmpty) {
          try {
            await cb.bumpCollections(pushedCollections).timeout(const Duration(seconds: 15));
          } catch (_) {
            // Naye fields (`e`, `col`) rules ne rad kiye (firestore.rules abhi deploy nahi hui) / net: purana tareeqa,
            // taake doosre devices ko heartbeat phir bhi badle (wo poori pull karenge, data kabhi nahi chhootta).
            await hbApi.bumpHeartbeat().timeout(const Duration(seconds: 15));
          }
        } else {
          await hbApi.bumpHeartbeat().timeout(const Duration(seconds: 15)); // purana tareeqa: sab devices poori pull
        }
        // READS FIX: push se pehle heartbeat wahi tha jo humne aakhri pull par dekha (kisi aur ne kuch nahi badla)
        // => naya heartbeat sirf humara apna hai; use "dekha hua" maan lo, taake apne hi data ki poori pull
        // (43 collections) na ho. Beech mein kisi aur ka badlao ghante wali poori pull (overlap ke saath) le aati hai.
        final p0 = await SharedPreferences.getInstance();
        final stored = p0.getString(prefsLastHeartbeat);
        if (hbBefore != null && hbBefore.isNotEmpty && stored != null && hbBefore == stored) {
          final mine = await hbApi.readHeartbeat().timeout(const Duration(seconds: 15));
          // FIX (review): pre-flight aur humare bump ke beech kisi aur device ne doosri collection badli ho to us ka
          // stamp bhi badla hoga. Tab "dekha hua" mat maano — warna wo badlao 3 ghante wali poori pull tak na aata.
          // Pull step heartbeat dobara parhega aur sirf badli hui collections (humari + unki) layega.
          final post = hbApi is SyncCollectionHeartbeat ? (hbApi as SyncCollectionHeartbeat).lastStamps : null;
          final pre = _loadStamps(p0);
          final othersChanged = post != null &&
              pre != null &&
              post.epoch == pre.epoch &&
              post.stamps.entries.any((e) => !pushedCollections.contains(e.key) && pre.stamps[e.key] != e.value);
          if (mine.isNotEmpty && !othersChanged) {
            await p0.setString(prefsLastHeartbeat, mine);
            // Beech mein kisi aur ne kuch nahi badla => ab ke stamps = purane + humare apne. Wohi "dekhe hue".
            await _saveStamps(p0, post);
            hbKnown = mine;
          }
        }
      } catch (_) {}
    }

    // ---- 2. PULL ----
    final p = await SharedPreferences.getInstance();
    final since = p.getInt(prefsLastSync) ?? 0;

    // Sasta check: cloud par kisi ne kuch nahi badla to poori pull (har collection ki query) chhor do.
    final force = forceNextPull;
    forceNextPull = false;
    String? heartbeat;
    if (hbKnown != null && hbKnown.isNotEmpty) {
      heartbeat = hbKnown;
    } else if (hbApi != null) {
      try {
        heartbeat = await hbApi.readHeartbeat().timeout(const Duration(seconds: 20));
      } catch (_) {
        heartbeat = null; // rules mein branch_sync nahi / net: pehle jaisi poori pull
      }
    }
    final lastFull = p.getInt(prefsLastFullPull) ?? 0;
    final sinceFull = nowMs() - lastFull;
    // Is heartbeat ke saath parhe hue per-collection stamps (jis heartbeat par ye pull chal rahi hai wahi).
    final stampsAtRead = hbApi is SyncCollectionHeartbeat ? (hbApi as SyncCollectionHeartbeat).lastStamps : null;
    if (!force &&
        heartbeat != null &&
        heartbeat.isNotEmpty &&
        since > 0 &&
        heartbeat == p.getString(prefsLastHeartbeat) &&
        sinceFull >= 0 &&
        sinceFull < fullPullEveryMs) {
      await queue.pruneSynced(nowMs() - pruneAfterMs);
      _runAfterSync();
      return SyncResult(pushedCount: pushed, failedCount: failed, pulledOk: true, pushError: pushBlocked);
    }

    // ---- 2a. SIRF BADLI HUI COLLECTIONS (per-collection heartbeat) ----
    // Heartbeat badla magar epoch wahi hai: kaun si collections ke stamps badle wahi query karo (43 x 2 = 86 reads ki
    // jagah aam taur par 2-4). Stamps / epoch na mile (purani build ne doc overwrite kiya, pehli dafa, resync) ya ghante
    // wali poori pull ka waqt ho => neeche wali poori pull. Poori pull ghante mein ek dafa hamesha hoti hai (safety net).
    if (!force &&
        api is ChunkedPull &&
        stampsAtRead != null &&
        heartbeat != null &&
        heartbeat.isNotEmpty &&
        since > 0 &&
        sinceFull >= 0 &&
        sinceFull < fullPullEveryMs &&
        p.getString(prefsCatchUp) == null) {
      final changed = changedCollectionsFor(_loadStamps(p), stampsAtRead);
      if (changed != null) {
        final partialSince = max(since, p.getInt(prefsPartialSince) ?? 0);
        final partStartedAt = nowMs();
        var receivedPart = 0;
        if (changed.isNotEmpty) {
          syncPullFullOverlap = false; // 10 min overlap (bara 1 ghante wala sirf poori pull par)
          final Map<String, List<SyncDoc>> part;
          try {
            part = await (api as ChunkedPull)
                .pullPart(partialSince, changed)
                .timeout(Duration(seconds: Platform.isWindows ? 200 : 90));
          } on BranchNotConfiguredException catch (e) {
            return SyncResult(pushedCount: pushed, failedCount: failed, pulledOk: false, error: pushBlocked ?? e.message);
          } catch (e) {
            return SyncResult(pushedCount: pushed, failedCount: failed, pulledOk: false, error: _pullError(api, e));
          }
          final res = assemblePullResult(part, partialSince);
          await api.applyServerChanges(db, res);
          final repair = afterApply;
          if (repair != null) {
            try {
              await repair(db);
            } catch (_) {/* sync kabhi nahi rukti */}
          }
          for (final l in part.values) {
            receivedPart += l.length;
          }
          await p.setInt(prefsPartialSince, res.serverTime < partStartedAt ? res.serverTime : partStartedAt);
        }
        // Yahan tak koi ghalti nahi: ab ke stamps "dekhe hue" (ghalti par purane rehte hain => agli sync dobara).
        await p.setString(prefsLastHeartbeat, heartbeat);
        await _saveStamps(p, stampsAtRead);
        await queue.pruneSynced(nowMs() - pruneAfterMs);
        _runAfterSync();
        return SyncResult(
            pushedCount: pushed, failedCount: failed, pulledOk: true, pushError: pushBlocked, otherReceived: receivedPart);
      }
    }

    // ---- 2b. CATCH-UP (bari pull hisson mein) ----
    // FIX (PC "sync chalti hai, data nahi aata, quota khatam"): purane / naye device par poori branch ek hi pull mein
    // aati thi; timeout ya ghalti par checkpoint save nahi hota tha aur har agli sync (10 min mein 12 tak) phir
    // SHURU se sab parhti thi. Ab har hissa apply ho kar yaad — agli sync wahin se.
    if (api is ChunkedPull && (since <= 0 || sinceFull < 0 || sinceFull >= catchUpAfterMs)) {
      final cu = await _catchUp(api as ChunkedPull, api, db, p, since);
      if (cu.error != null) {
        return SyncResult(pushedCount: pushed, failedCount: failed, pulledOk: false, error: pushBlocked ?? cu.error);
      }
      if (!cu.done) {
        return SyncResult(
            pushedCount: pushed, failedCount: failed, pulledOk: true, pushError: pushBlocked,
            otherReceived: cu.received, catchUpPending: true, catchUpDone: cu.parts, catchUpTotal: cu.total);
      }
      await p.setInt(prefsLastSync, cu.checkpoint);
      await p.setInt(prefsLastFullPull, nowMs());
      // Catch-up kai syncs mein hua ho to aakhri heartbeat "dekha hua" na maano: pehle hisson ke baad un
      // collections mein jo badla wo is heartbeat mein shamil hai lekin parha nahi gaya. Agli sync khud dekh legi.
      if (heartbeat != null && heartbeat.isNotEmpty && !cu.resumed) {
        await p.setString(prefsLastHeartbeat, heartbeat);
        await _saveStamps(p, stampsAtRead);
      } else {
        await p.remove(prefsLastHeartbeat);
        await p.remove(prefsLastStamps);
      }
      await p.remove(prefsPartialSince);
      await queue.pruneSynced(nowMs() - pruneAfterMs);
      _runAfterSync();
      return SyncResult(pushedCount: pushed, failedCount: failed, pulledOk: true, pushError: pushBlocked, otherReceived: cu.received);
    }

    final pullStartedAt = nowMs();
    // READS FIX: paise / stock wali collections ka 1 ghante ka overlap har sync par woh ghante bhar ke sab docs
    // dobara parhta tha (bar bar sync = hazaron reads). Ab bara overlap sirf ghante wali poori pull / pehli pull par.
    syncPullFullOverlap = since <= 0 || sinceFull < 0 || sinceFull >= fullPullEveryMs;
    final PullResult changes;
    try {
      // PC (REST) mein har collection ki alag HTTP query — kamzor internet par zyada waqt; mobile 90 sec.
      changes = await api.pull(since).timeout(Duration(seconds: Platform.isWindows ? 240 : 90));
    } on BranchNotConfiguredException catch (e) {
      return SyncResult(
          pushedCount: pushed, failedCount: failed, pulledOk: false, error: pushBlocked ?? e.message);
    } catch (e) {
      return SyncResult(pushedCount: pushed, failedCount: failed, pulledOk: false, error: _pullError(api, e));
    }

    // Beech mein restore shuru ho gaya: purane data par apply / checkpoint nahi (restore ka reset bacha rahe).
    if (gen != _restoreGen) {
      return SyncResult(pushedCount: pushed, failedCount: failed, pulledOk: false, error: 'Sync stopped because of restore');
    }
    // ---- 3. APPLY ----
    await api.applyServerChanges(db, changes);
    final repair = afterApply;
    if (repair != null) {
      try {
        await repair(db);
      } catch (_) {/* sync kabhi nahi rukti */}
    }

    // CLOCK-SKEW FIX: kisi device ki clock aage ho to uska updatedAt checkpoint ko future mein le jata tha aur
    // baqi devices ke docs skip hote the. Checkpoint kabhi is pull ke start se aage nahi.
    final checkpoint = changes.serverTime < pullStartedAt ? changes.serverTime : pullStartedAt;
    if (gen != _restoreGen) {
      return SyncResult(pushedCount: pushed, failedCount: failed, pulledOk: false, error: 'Sync stopped because of restore');
    }
    await p.setInt(prefsLastSync, checkpoint);
    await p.setInt(prefsLastFullPull, nowMs());
    if (heartbeat != null && heartbeat.isNotEmpty) {
      await p.setString(prefsLastHeartbeat, heartbeat);
      await _saveStamps(p, stampsAtRead);
    } else {
      await p.remove(prefsLastHeartbeat);
      await p.remove(prefsLastStamps);
    }
    await p.remove(prefsPartialSince);

    // Safai: 7 din se purani synced queue rows.
    await queue.pruneSynced(nowMs() - pruneAfterMs);
    _runAfterSync();

    return SyncResult(
      pushedCount: pushed,
      failedCount: failed,
      pulledOk: true,
      pushError: pushBlocked,
      customersReceived: changes.customers.length,
      suppliersReceived: changes.suppliers.length,
      productsReceived: changes.products.length,
      salesReceived: changes.sales.length,
      purchasesReceived: changes.purchases.length,
      expensesReceived: changes.expenses.length,
      cashTxReceived: changes.cashTransactions.length,
      unitsReceived: changes.units.length,
      categoriesReceived: changes.categories.length,
      zakatReceived: changes.zakatYears.length + changes.zakatPayments.length,
      returnsReceived: changes.returns.length,
      appSettingsReceived: changes.appSettings.length,
      cashRegistersReceived: changes.cashRegisters.length,
      workersReceived: changes.workers.length +
          changes.workerAttendance.length +
          changes.workerAdvances.length +
          changes.workerSalaryPayments.length +
          changes.shopRents.length +
          changes.shopRentEntries.length +
          changes.utilityBills.length +
          changes.utilityBillPayments.length +
          changes.dueFollowups.length,
    );
  }

  static String _messageOf(Object e) {
    final s = e.toString();
    return s.startsWith('Exception: ') ? s.substring(11) : s;
  }
  static String _pullError(SyncBackend api, Object e) => api.isPermissionDenied(e)
      ? api.permissionDeniedMessage()
      : isNetworkError(e)
          ? Loc.t(
              'Cloud is not reachable right now (no/slow internet or Firebase temporarily down). Your data is safe on this device and will sync automatically — try Sync again in a minute. If it keeps happening: try mobile data instead of Wi-Fi, and check Firebase status.',
              'کلاؤڈ ابھی دستیاب نہیں (انٹرنیٹ نہیں/سست یا Firebase عارضی بند)۔ آپ کا ڈیٹا اس ڈیوائس پر محفوظ ہے اور خود سنک ہو جائے گا — ایک منٹ بعد دوبارہ Sync کریں۔ بار بار ہو تو Wi-Fi کی جگہ موبائل ڈیٹا آزمائیں۔',
            )
          : _messageOf(e);

  /// Hissa war pull. Progress (prefs): kis `since` ke liye, pehle hisse ka start, ab tak ka sab se naya updatedAt,
  /// mukammal hisse. Aakhri checkpoint = min(sab se naya doc, pehle hisse ka start) — beech mein badle docs agli
  /// pull (overlap ke sath) mein aa jate hain.
  static Future<({bool done, int checkpoint, int received, int parts, int total, String? error, bool resumed})> _catchUp(
      ChunkedPull chunked, SyncBackend api, Database db, SharedPreferences p, int since) async {
    final groups = catchUpGroups();
    Map<String, Object?> prog = {};
    try {
      final raw = p.getString(prefsCatchUp);
      if (raw != null) prog = Map<String, Object?>.from(jsonDecode(raw) as Map);
    } catch (_) {}
    if (prog['since'] != since || prog['n'] != groups.length) {
      prog = {'since': since, 'n': groups.length, 'start': 0, 'maxT': since, 'done': <int>[]};
    }
    final done = <int>{for (final x in (prog['done'] as List? ?? const [])) if (x is num) x.toInt()};
    final resumed = done.isNotEmpty; // pichhli sync(s) mein kuch hisse aa chuke
    var start = (prog['start'] as num?)?.toInt() ?? 0;
    var maxT = (prog['maxT'] as num?)?.toInt() ?? since;
    final began = nowMs();
    var received = 0;
    var ranNow = 0;
    for (var g = 0; g < groups.length; g++) {
      if (done.contains(g)) continue;
      if (ranNow > 0 && nowMs() - began > catchUpBudgetMs) {
        return (done: false, checkpoint: 0, received: received, parts: done.length, total: groups.length, error: null, resumed: resumed);
      }
      final startedAt = nowMs();
      if (start == 0) start = startedAt;
      syncPullFullOverlap = true;
      final Map<String, List<SyncDoc>> part;
      try {
        part = await chunked.pullPart(since, groups[g]).timeout(Duration(seconds: Platform.isWindows ? 200 : 90));
      } catch (e) {
        return (done: false, checkpoint: 0, received: received, parts: done.length, total: groups.length, error: _pullError(api, e), resumed: resumed);
      }
      final res = assemblePullResult(part, since);
      await api.applyServerChanges(db, res);
      for (final l in part.values) {
        received += l.length;
      }
      if (res.serverTime > maxT) maxT = res.serverTime;
      done.add(g);
      ranNow++;
      await p.setString(prefsCatchUp, jsonEncode({'since': since, 'n': groups.length, 'start': start, 'maxT': maxT, 'done': done.toList()}));
    }
    await p.remove(prefsCatchUp);
    // Koi doc hi nahi (khali branch): pehle hisse ka start.
    final cp = maxT > since ? (maxT < start ? maxT : start) : start;
    return (done: true, checkpoint: cp, received: received, parts: groups.length, total: groups.length, error: null, resumed: resumed);
  }

}

/// Kotlin `SyncRepository.SyncResult`.
class SyncResult {
  final int pushedCount;
  final int failedCount;
  final bool pulledOk;
  final int customersReceived;
  final int suppliersReceived;
  final int productsReceived;
  final int salesReceived;
  final int purchasesReceived;
  final int expensesReceived;
  final int cashTxReceived;
  final int unitsReceived;
  final int categoriesReceived;
  final int zakatReceived;
  final int returnsReceived;
  final int appSettingsReceived;
  final int cashRegistersReceived;
  final int workersReceived;
  final String? error;

  /// Push server ne rad kiya (permission denied) lekin pull chal gaya — user ko batana zaroori hai.
  final String? pushError;

  /// Hisson wali (catch-up) pull mein aaye docs (har qism milake).
  final int otherReceived;

  /// Purana data hisson mein aa raha hai, abhi baqi — worker foran agli sync chalata hai.
  final bool catchUpPending;
  final int catchUpDone;
  final int catchUpTotal;

  const SyncResult({
    required this.pushedCount,
    required this.failedCount,
    required this.pulledOk,
    this.customersReceived = 0,
    this.suppliersReceived = 0,
    this.productsReceived = 0,
    this.salesReceived = 0,
    this.purchasesReceived = 0,
    this.expensesReceived = 0,
    this.cashTxReceived = 0,
    this.unitsReceived = 0,
    this.categoriesReceived = 0,
    this.zakatReceived = 0,
    this.returnsReceived = 0,
    this.appSettingsReceived = 0,
    this.cashRegistersReceived = 0,
    this.workersReceived = 0,
    this.error,
    this.pushError,
    this.otherReceived = 0,
    this.catchUpPending = false,
    this.catchUpDone = 0,
    this.catchUpTotal = 0,
  });

  int get totalReceived =>
      customersReceived +
      suppliersReceived +
      productsReceived +
      salesReceived +
      purchasesReceived +
      expensesReceived +
      cashTxReceived +
      unitsReceived +
      categoriesReceived +
      zakatReceived +
      returnsReceived +
      appSettingsReceived +
      cashRegistersReceived +
      workersReceived +
      otherReceived;

  /// Settings "Sync Now" ke liye ek line — Kotlin `summary()` jaisi (English).
  String summary() {
    if (!pulledOk) return 'Sync failed: ${error ?? 'unknown error'}';
    final parts = <String>[];
    if (pushedCount > 0) parts.add('sent $pushedCount');
    if (totalReceived > 0) parts.add('received $totalReceived');
    if (failedCount > 0) parts.add('$failedCount failed');
    if (catchUpPending) parts.add('old data coming in parts ($catchUpDone/$catchUpTotal) — continuing automatically');
    if (pushError != null) parts.add('push blocked: $pushError');
    if (PullDiagnostics.lateQueryIssue.isNotEmpty) parts.add('warning: ${PullDiagnostics.lateQueryIssue}');
    if (parts.isEmpty) return 'Already up to date';
    final s = parts.join(', ');
    return s[0].toUpperCase() + s.substring(1);
  }
}

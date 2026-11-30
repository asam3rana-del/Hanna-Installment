import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/app_database.dart';
import '../db/user_repository.dart';
import '../license/license_service.dart';
import '../services/demo_mode.dart';
import '../services/session.dart';
import '../sync/branch_config_store.dart';
import '../sync/settings_sync.dart';
import '../sync/sync_repository.dart';
import '../sync/sync_types.dart';
import '../theme/theme_manager.dart';
import '../utils/loc.dart';
import 'inst_branch_records.dart';
import 'inst_models.dart';
import 'inst_plan_repository.dart';
import 'inst_purchase_repository.dart';
import 'inst_repository.dart';
import 'inst_sync.dart';
import 'inst_ui.dart';

// Branches ke darmiyan (v53):
//  1. Maalik ka dashboard — har branch apna chhota KHULASA (`branch_summary/{branch}`) sync ke baad likhti hai
//     (har 10 min mein zyada se zyada ek dafa). Jis device ke branch_members mein `owner: true` ho, woh sab branches
//     ke khulase ek screen par dekhta hai. Doosri branch ka asal data (customers, qisten) kisi ko nahi milta.
//  2. Stock transfer — bhejne wali branch `stock_transfers/{id}` banati hai (saman ki poori tafseel) aur apne pieces
//     "transferred" kar deti hai; lene wali branch "Receive" kar ke wahi pieces apne stock mein daalti hai. Pending
//     transfer bhejne wali cancel kar sakti hai (pieces wapas stock mein). Rules: firebase/firestore.rules.

// ================================================================== pure (test/branches_test.dart)

/// Item note mein transfer ka nishan (dobara import na ho, cancel par wahi pieces wapas).
String transferMarker(String id) => '[TR:$id]';

/// Note mein nishan + kahan gaya / kahan se aaya.
String noteWithTransfer(String note, String id, String text) {
  final base = note.trim();
  final add = '${transferMarker(id)} $text';
  return base.isEmpty ? add : '$base $add';
}

/// Bhejne se pehle branch code ki jaanch. null = theek.
String? checkTransferTarget(String own, String target) {
  final t = target.trim();
  if (!BranchConfigStore.isValid(t)) {
    return Loc.t('Branch code: only letters, numbers, - and _ (2-50).', 'برانچ کوڈ: صرف حروف، نمبر، - اور _ (2 سے 50)۔');
  }
  if (t == own.trim()) return Loc.t('This is your own branch.', 'یہ آپ کی اپنی برانچ ہے۔');
  return null;
}

/// Transfer mein jane wala ek piece (saari tafseel — lene wali branch mein naya piece isi se banta hai).
Map<String, Object?> transferItemOf(InstItem it, {required String categoryName, required List<String> idFields}) => {
      'categoryName': categoryName,
      'idFields': idFields,
      'brand': it.brand,
      'model': it.model,
      'color': it.color,
      'idValues': it.idValues,
      'costPrice': it.costPrice,
      'cashPrice': it.cashPrice,
      'instPrice': it.instPrice,
      'warrantyMonths': it.warrantyMonths,
      'supplier': it.supplier,
    };

double _d(Object? v) => v is num ? v.toDouble() : (double.tryParse('$v') ?? 0);
int _i(Object? v) => v is num ? v.toInt() : (int.tryParse('$v') ?? 0);
String _s(Object? v) => v == null ? '' : '$v';

/// Transfer ka piece wapas InstItem (lene wali branch mein; categoryId baad mein).
InstItem itemFromTransfer(Map<String, Object?> m, {required int categoryId, required String note, required int now}) {
  final raw = m['idValues'];
  final ids = <String, String>{
    if (raw is Map)
      for (final e in raw.entries)
        if ('${e.value}'.trim().isNotEmpty) '${e.key}': '${e.value}'.trim(),
  };
  return InstItem(
    categoryId: categoryId,
    brand: _s(m['brand']).trim(),
    model: _s(m['model']).trim().isEmpty ? 'Item' : _s(m['model']).trim(),
    color: _s(m['color']).trim(),
    idValues: ids,
    costPrice: _d(m['costPrice']),
    cashPrice: _d(m['cashPrice']),
    instPrice: _d(m['instPrice']),
    warrantyMonths: _i(m['warrantyMonths']),
    supplier: _s(m['supplier']).trim(),
    note: note,
    status: itemInStock,
    purchaseDate: now,
    createdAt: now,
    updatedAt: now,
  );
}

/// Ek transfer (cloud document).
class BranchTransfer {
  final String id;
  final String fromBranch;
  final String toBranch;
  final String status; // sent | received | cancelled
  final List<Map<String, Object?>> items;
  final String note;
  final int sentAt;
  final String sentBy;
  final int doneAt;
  final String doneBy;
  const BranchTransfer({
    required this.id,
    required this.fromBranch,
    required this.toBranch,
    required this.status,
    required this.items,
    this.note = '',
    this.sentAt = 0,
    this.sentBy = '',
    this.doneAt = 0,
    this.doneBy = '',
  });

  bool get pending => status == 'sent';
  double get costTotal => items.fold(0.0, (a, m) => a + _d(m['costPrice']));

  factory BranchTransfer.fromMap(Map<String, Object?> m) {
    final raw = m['items'];
    return BranchTransfer(
      id: _s(m['id']),
      fromBranch: _s(m['fromBranch']),
      toBranch: _s(m['toBranch']),
      status: _s(m['status']),
      items: [
        if (raw is List)
          for (final e in raw)
            if (e is Map) {for (final x in e.entries) '${x.key}': x.value}
      ],
      note: _s(m['note']),
      sentAt: _i(m['sentAt']),
      sentBy: _s(m['sentBy']),
      doneAt: _i(m['doneAt']),
      doneBy: _s(m['doneBy']),
    );
  }
}

/// Ek branch ka khulasa (cloud document).
class BranchSummary {
  final String branchId;
  final String shopName;
  final int at;
  final double receivable;
  final double overdue;
  final int overdueCount;
  final int activePlans;
  final double collectedToday;
  final double collectedMonth;
  final double profitMonth;
  final double cashSalesMonth;
  final int itemsInStock;
  final double stockCostValue;
  final double payable;
  final int customers;
  const BranchSummary({
    required this.branchId,
    this.shopName = '',
    this.at = 0,
    this.receivable = 0,
    this.overdue = 0,
    this.overdueCount = 0,
    this.activePlans = 0,
    this.collectedToday = 0,
    this.collectedMonth = 0,
    this.profitMonth = 0,
    this.cashSalesMonth = 0,
    this.itemsInStock = 0,
    this.stockCostValue = 0,
    this.payable = 0,
    this.customers = 0,
  });

  factory BranchSummary.fromMap(Map<String, Object?> m) => BranchSummary(
        branchId: _s(m['branchId']).isEmpty ? _s(m['id']) : _s(m['branchId']),
        shopName: _s(m['shopName']),
        at: _i(m['at']),
        receivable: _d(m['receivable']),
        overdue: _d(m['overdue']),
        overdueCount: _i(m['overdueCount']),
        activePlans: _i(m['activePlans']),
        collectedToday: _d(m['collectedToday']),
        collectedMonth: _d(m['collectedMonth']),
        profitMonth: _d(m['profitMonth']),
        cashSalesMonth: _d(m['cashSalesMonth']),
        itemsInStock: _i(m['itemsInStock']),
        stockCostValue: _d(m['stockCostValue']),
        payable: _d(m['payable']),
        customers: _i(m['customers']),
      );

  Map<String, Object?> toMap() => {
        'branchId': branchId,
        'shopName': shopName,
        'at': at,
        'receivable': receivable,
        'overdue': overdue,
        'overdueCount': overdueCount,
        'activePlans': activePlans,
        'collectedToday': collectedToday,
        'collectedMonth': collectedMonth,
        'profitMonth': profitMonth,
        'cashSalesMonth': cashSalesMonth,
        'itemsInStock': itemsInStock,
        'stockCostValue': stockCostValue,
        'payable': payable,
        'customers': customers,
      };
}

/// Sab branches ka jor (maalik ke dashboard ka upar wala card). "Aaj ki wasooli" sirf aaj ke khulason ki.
BranchSummary combineSummaries(List<BranchSummary> all, {required int todayStart}) {
  double sum(double Function(BranchSummary) f, [bool Function(BranchSummary)? only]) =>
      all.where(only ?? (_) => true).fold(0.0, (a, b) => a + f(b));
  int isum(int Function(BranchSummary) f) => all.fold(0, (a, b) => a + f(b));
  return BranchSummary(
    branchId: Loc.t('All branches', 'سب برانچیں'),
    at: all.isEmpty ? 0 : all.map((b) => b.at).reduce(math.min),
    receivable: sum((b) => b.receivable),
    overdue: sum((b) => b.overdue),
    overdueCount: isum((b) => b.overdueCount),
    activePlans: isum((b) => b.activePlans),
    collectedToday: sum((b) => b.collectedToday, (b) => b.at >= todayStart),
    collectedMonth: sum((b) => b.collectedMonth),
    profitMonth: sum((b) => b.profitMonth),
    cashSalesMonth: sum((b) => b.cashSalesMonth),
    itemsInStock: isum((b) => b.itemsInStock),
    stockCostValue: sum((b) => b.stockCostValue),
    payable: sum((b) => b.payable),
    customers: isum((b) => b.customers),
  );
}

/// "5 min pehle" — khulasa kitna purana.
String agoText(int at, int now) {
  if (at <= 0) return Loc.t('never', 'کبھی نہیں');
  final m = ((now - at) / 60000).floor();
  if (m < 1) return Loc.t('just now', 'ابھی');
  if (m < 60) return Loc.t('$m min ago', '$m منٹ پہلے');
  final h = (m / 60).floor();
  if (h < 48) return Loc.t('$h hours ago', '$h گھنٹے پہلے');
  return Loc.t('${(h / 24).floor()} days ago', '${(h / 24).floor()} دن پہلے');
}

// ================================================================== repository

class InstBranchRepository {
  InstBranchRepository._();
  static final InstBranchRepository instance = InstBranchRepository._();

  static const _prefLastSummary = 'branch_summary_last_ms';
  static const _prefTargets = 'branch_transfer_targets';
  static const summaryEveryMs = 10 * 60 * 1000;

  int _now() => DateTime.now().millisecondsSinceEpoch;

  /// Cloud tayyar? Na ho to saaf paighaam ke saath ArgumentError.
  Future<BranchSharing> _api() async {
    if (DemoMode.enabled) throw ArgumentError(Loc.t('Not available in Demo mode.', 'ڈیمو موڈ میں نہیں۔'));
    if (!BranchConfigStore.isConfigured() || !await SettingsSync.cloudConfigured()) {
      throw ArgumentError(Loc.t('Set up Cloud Sync and Branch Code first (Settings > Cloud Sync Setup).',
          'پہلے کلاؤڈ سنک اور برانچ کوڈ لگائیں (Settings > Cloud Sync Setup)۔'));
    }
    // BranchSharing SyncBackend ka subtype nahi — promotion nahi hoti, is liye pattern se.
    final b = SyncRepository.backend;
    if (b case final BranchSharing api) return api;
    throw ArgumentError(Loc.t('Cloud sync is not ready.', 'کلاؤڈ سنک تیار نہیں۔'));
  }

  /// Branch record screen (inst_branch_records.dart) ke liye.
  Future<BranchSharing> api() => _api();

  /// Permission denied ka saaf paighaam (owner / rules).
  String explain(Object e) {
    final t = '$e'.toLowerCase();
    if (t.contains('permission') || t.contains('denied')) {
      return Loc.t(
          'Firebase did not allow this. For the all-branches dashboard, add field owner = true (boolean) to this device\'s branch_members document; and publish the latest Firebase rules.',
          'Firebase نے اجازت نہیں دی۔ سب برانچوں کے ڈیش بورڈ کے لیے اس ڈیوائس کے branch_members ڈاکیومنٹ میں owner = true (boolean) لگائیں، اور نئے Firebase رولز پبلش کریں۔');
    }
    return instErr(e);
  }

  // ------------------------------------------------------------ khulasa

  /// Is branch ka khulasa (is device ke DB se).
  Future<BranchSummary> buildSummary() async {
    final now = DateTime.now();
    final monthStart = DateTime(now.year, now.month, 1).millisecondsSinceEpoch;
    final home = await InstRepository.instance.homeStats();
    final col = await InstPlanRepository.instance.collectionStats();
    double collectedMonth = 0, profitMonth = 0, cashSales = 0;
    try {
      final r = await InstPlanRepository.instance.profit(from: monthStart, to: _now() + 1);
      collectedMonth = r.collectedWithCost + r.collectedWithoutCost;
      profitMonth = r.realizedProfit;
      cashSales = r.cashSales;
    } catch (_) {}
    var payable = 0.0;
    try {
      payable = (await InstPurchaseRepository.instance.summary(from: 0, to: _now() + 1)).payable;
    } catch (_) {}
    var name = '';
    try {
      name = (await UserRepository.instance.getSetting('shop_name')) ?? '';
    } catch (_) {}
    return BranchSummary(
      branchId: BranchConfigStore.current,
      shopName: name.trim(),
      at: _now(),
      receivable: col.receivable,
      overdue: col.overdue,
      overdueCount: col.overdueCount,
      activePlans: col.activePlans,
      collectedToday: col.collectedToday,
      collectedMonth: collectedMonth,
      profitMonth: profitMonth,
      cashSalesMonth: cashSales,
      itemsInStock: home.itemsInStock,
      stockCostValue: home.stockCostValue,
      payable: payable,
      customers: home.customers,
    );
  }

  /// Sync ke baad: khulasa cloud par (har [summaryEveryMs] mein ek dafa; [force] = abhi). Ghalti chup (sync na ruke).
  Future<void> publishSummary({bool force = false}) async {
    try {
      final p = await SharedPreferences.getInstance();
      final last = p.getInt(_prefLastSummary) ?? 0;
      final now = _now();
      if (!force && now - last >= 0 && now - last < summaryEveryMs) return;
      final api = await _api();
      await api.writeBranchSummary((await buildSummary()).toMap());
      await p.setInt(_prefLastSummary, now);
    } catch (e) {
      if (force) rethrow;
    }
  }

  /// Sab branches ke khulase (sirf maalik).
  Future<List<BranchSummary>> summaries() async {
    final api = await _api();
    final list = [for (final m in await api.readBranchSummaries()) BranchSummary.fromMap(m)];
    list.sort((a, b) => a.branchId.toLowerCase().compareTo(b.branchId.toLowerCase()));
    return list;
  }

  // ------------------------------------------------------------ transfer

  Future<List<String>> recentTargets() async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList(_prefTargets) ?? const [];
  }

  Future<void> _rememberTarget(String t) async {
    final p = await SharedPreferences.getInstance();
    final l = [t, ...(p.getStringList(_prefTargets) ?? const []).where((x) => x != t)].take(8).toList();
    await p.setStringList(_prefTargets, l);
  }

  String _newId() {
    final r = math.Random.secure();
    final rnd = List.generate(6, (_) => r.nextInt(36).toRadixString(36)).join();
    return '${BranchConfigStore.current}-${_now().toRadixString(36)}-$rnd';
  }

  /// Stock ke pieces doosri branch ko. Pehle cloud par transfer banta hai, phir yahan pieces "transferred".
  Future<String> send({required List<InstItem> items, required String toBranch, String note = ''}) async {
    await LicenseService.instance.requireWritable();
    if (!Session.isAdminOrManager) throw ArgumentError(Loc.t('Only Admin / Manager can transfer stock.', 'اسٹاک ٹرانسفر صرف ایڈمن / مینیجر۔'));
    final own = BranchConfigStore.current;
    final err = checkTransferTarget(own, toBranch);
    if (err != null) throw ArgumentError(err);
    if (items.isEmpty) throw ArgumentError(Loc.t('Select at least one piece.', 'کم از کم ایک پیس چنیں۔'));
    if (items.length > 50) throw ArgumentError(Loc.t('At most 50 pieces in one transfer.', 'ایک ٹرانسفر میں زیادہ سے زیادہ 50 پیس۔'));
    final api = await _api();
    final db = await AppDatabase.instance.database;
    // Taaza haalat: sirf abhi tak stock wale pieces.
    final ids = [for (final it in items) it.id!];
    final rows = await db.query('inst_items', where: 'id IN (${List.filled(ids.length, '?').join(',')})', whereArgs: ids);
    final fresh = rows.map(InstItem.fromMap).toList();
    if (fresh.length != ids.length || fresh.any((it) => !it.inStock)) {
      throw ArgumentError(Loc.t('Some pieces are no longer in stock. Refresh and try again.', 'کچھ پیس اب اسٹاک میں نہیں۔ دوبارہ کھول کر کوشش کریں۔'));
    }
    final cats = {for (final c in await InstRepository.instance.categories()) c.id: c};
    final to = toBranch.trim();
    final id = _newId();
    final now = _now();
    await api.createTransfer(id, {
      'id': id,
      'fromBranch': own,
      'toBranch': to,
      'status': 'sent',
      'items': [
        for (final it in fresh)
          transferItemOf(it, categoryName: cats[it.categoryId]?.name ?? 'Other', idFields: cats[it.categoryId]?.idFields ?? const []),
      ],
      'note': note.trim(),
      'sentAt': now,
      'sentBy': Session.username ?? '',
      'updatedAt': now,
    });
    try {
      await db.transaction((txn) async {
        for (final it in fresh) {
          await txn.update(
              'inst_items',
              {
                'status': itemTransferred,
                'note': noteWithTransfer(it.note, id, '→ $to'),
                'updatedAt': now,
              },
              where: 'id = ? AND status = ?',
              whereArgs: [it.id, itemInStock]);
          await InstSync.enqueueItem(txn, it.id!);
        }
      });
    } catch (e) {
      // Yahan pieces na badle: cloud wala transfer wapas (lene wali branch ko na mile).
      try {
        await api.setTransferStatus(id, 'cancelled', {'doneAt': _now(), 'doneBy': 'auto', 'updatedAt': _now()});
      } catch (_) {}
      rethrow;
    }
    await _rememberTarget(to);
    InstRepository.instance.changes.value++;
    return id;
  }

  Future<List<BranchTransfer>> _list(String field) async {
    final api = await _api();
    final l = [for (final m in await api.transfersWhere(field, BranchConfigStore.current)) BranchTransfer.fromMap(m)];
    l.sort((a, b) => b.sentAt.compareTo(a.sentAt));
    return l;
  }

  Future<List<BranchTransfer>> incoming() => _list('toBranch');
  Future<List<BranchTransfer>> outgoing() => _list('fromBranch');

  /// Is transfer ke pieces yahan pehle se hain (is device par)?
  Future<bool> imported(String id) async {
    final db = await AppDatabase.instance.database;
    final r = await db.rawQuery('SELECT 1 FROM inst_items WHERE instr(note, ?) > 0 LIMIT 1', [transferMarker(id)]);
    return r.isNotEmpty;
  }

  /// Aane wala transfer qabool: cloud par "received" (ek hi dafa), phir pieces is branch ke stock mein.
  Future<int> receive(BranchTransfer t) async {
    await LicenseService.instance.requireWritable();
    if (!Session.isAdminOrManager) throw ArgumentError(Loc.t('Only Admin / Manager can receive stock.', 'اسٹاک وصول صرف ایڈمن / مینیجر۔'));
    if (t.toBranch != BranchConfigStore.current) throw ArgumentError(Loc.t('This transfer is not for this branch.', 'یہ ٹرانسفر اس برانچ کا نہیں۔'));
    await _checkDuplicates(t);
    final api = await _api();
    final ok = await api.setTransferStatus(t.id, 'received', {'doneAt': _now(), 'doneBy': Session.username ?? '', 'updatedAt': _now()});
    if (!ok) throw ArgumentError(Loc.t('This transfer was already received or cancelled.', 'یہ ٹرانسفر پہلے ہی وصول یا منسوخ ہو چکا۔'));
    return importItems(t);
  }

  /// IMEI / serial pehle se kisi aur piece par (jo transfer ho kar gaya hua nahi)? To pehle hi bata do.
  Future<void> _checkDuplicates(BranchTransfer t) async {
    final local = (await InstRepository.instance.items()).where((i) => i.status != itemTransferred).toList();
    for (final m in t.items) {
      final cand = itemFromTransfer(m, categoryId: 0, note: '', now: 0);
      final dup = findDuplicateId(cand, local);
      if (dup != null) {
        throw ArgumentError(Loc.t('$dup is already on a piece in this branch. Fix that piece first.',
            '$dup اس برانچ میں پہلے سے کسی پیس پر ہے۔ پہلے وہ پیس ٹھیک کریں۔'));
      }
    }
  }

  /// Received transfer ke pieces stock mein (dobara nahi). Wapas aaya piece (yahan "transferred" tha) dobara stock mein.
  Future<int> importItems(BranchTransfer t) async {
    if (await imported(t.id)) return 0;
    final db = await AppDatabase.instance.database;
    final now = _now();
    var n = 0;
    await db.transaction((txn) async {
      final transferred = (await txn.query('inst_items', where: 'status = ?', whereArgs: [itemTransferred])).map(InstItem.fromMap).toList();
      for (final m in t.items) {
        // Category: naam se, warna nayi (wahi pehchan fields).
        final cname = _s(m['categoryName']).trim().isEmpty ? 'Other' : _s(m['categoryName']).trim();
        final c = await txn.rawQuery('SELECT id FROM inst_categories WHERE LOWER(TRIM(name)) = ? LIMIT 1', [cname.toLowerCase()]);
        int catId;
        if (c.isNotEmpty) {
          catId = (c.first['id'] as num).toInt();
        } else {
          final f = m['idFields'];
          final order = ((await txn.rawQuery('SELECT COALESCE(MAX(sortOrder), 0) AS m FROM inst_categories')).first['m'] as num).toInt();
          catId = await txn.insert(
              'inst_categories',
              InstCategory(name: cname, idFields: [if (f is List) for (final x in f) '$x'], sortOrder: order + 1, createdAt: now, updatedAt: now)
                  .toMap()
                ..remove('id'));
          await InstSync.enqueueCategory(txn, catId);
        }
        final note = noteWithTransfer('', t.id, '← ${t.fromBranch}');
        final item = itemFromTransfer(m, categoryId: catId, note: note, now: now);
        // Pehle yahin se gaya hua piece wapas aaya: wahi row dobara stock mein (naya duplicate nahi).
        final back = item.idValues.isEmpty
            ? null
            : transferred.where((o) => findDuplicateId(item, [o]) != null).cast<InstItem?>().firstWhere((_) => true, orElse: () => null);
        int id;
        if (back != null) {
          id = back.id!;
          await txn.update('inst_items', {'status': itemInStock, 'note': noteWithTransfer(back.note, t.id, '← ${t.fromBranch}'), 'updatedAt': now},
              where: 'id = ?', whereArgs: [id]);
          transferred.removeWhere((o) => o.id == id);
        } else {
          id = await txn.insert('inst_items', item.toMap()..remove('id'));
        }
        await InstSync.enqueueItem(txn, id);
        n++;
      }
    });
    InstRepository.instance.changes.value++;
    return n;
  }

  /// Bheja hua (abhi pending) transfer wapas: cloud par "cancelled", pieces dobara stock mein.
  Future<int> cancel(BranchTransfer t) async {
    await LicenseService.instance.requireWritable();
    if (!Session.isAdminOrManager) throw ArgumentError(Loc.t('Only Admin / Manager.', 'صرف ایڈمن / مینیجر۔'));
    if (t.fromBranch != BranchConfigStore.current) throw ArgumentError(Loc.t('Only the sending branch can cancel.', 'صرف بھیجنے والی برانچ منسوخ کر سکتی ہے۔'));
    final api = await _api();
    final ok = await api.setTransferStatus(t.id, 'cancelled', {'doneAt': _now(), 'doneBy': Session.username ?? '', 'updatedAt': _now()});
    if (!ok) throw ArgumentError(Loc.t('Already received by the other branch — cannot cancel.', 'دوسری برانچ وصول کر چکی — منسوخ نہیں ہو سکتا۔'));
    return restoreCancelled(t);
  }

  /// Cancel hue transfer ke pieces (yahan "transferred") dobara stock mein.
  Future<int> restoreCancelled(BranchTransfer t) async {
    final db = await AppDatabase.instance.database;
    final now = _now();
    var n = 0;
    await db.transaction((txn) async {
      final rows = await txn.rawQuery('SELECT id, note FROM inst_items WHERE status = ? AND instr(note, ?) > 0', [itemTransferred, transferMarker(t.id)]);
      for (final r in rows) {
        final id = (r['id'] as num).toInt();
        await txn.update('inst_items', {'status': itemInStock, 'note': '${r['note'] ?? ''} ✕', 'updatedAt': now}, where: 'id = ?', whereArgs: [id]);
        await InstSync.enqueueItem(txn, id);
        n++;
      }
    });
    InstRepository.instance.changes.value++;
    return n;
  }
}

// ================================================================== chhote helpers

String _dateText(int ms) => ms <= 0 ? '—' : DateFormat('dd MMM yyyy, h:mm a').format(DateTime.fromMillisecondsSinceEpoch(ms));

Future<bool> _confirm(BuildContext context, String text) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      content: Text(text),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(Loc.t('No', 'نہیں'))),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(Loc.t('Yes', 'ہاں'))),
      ],
    ),
  );
  return r == true;
}

// ================================================================== maalik ka dashboard

class InstBranchesScreen extends StatefulWidget {
  const InstBranchesScreen({super.key});
  @override
  State<InstBranchesScreen> createState() => _InstBranchesScreenState();
}

class _InstBranchesScreenState extends State<InstBranchesScreen> {
  final repo = InstBranchRepository.instance;
  List<BranchSummary>? _list;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load(publish: true);
  }

  Future<void> _load({bool publish = false}) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (publish) await repo.publishSummary(force: true);
      final l = await repo.summaries();
      if (mounted) setState(() => _list = l);
    } catch (e) {
      if (mounted) setState(() => _error = repo.explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _row(AppPalette p, String label, String value, {Color? color}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(label, style: TextStyle(color: p.textMuted, fontSize: 13))),
          Text(value, style: TextStyle(color: color ?? p.textDark, fontWeight: FontWeight.w600)),
        ]),
      );

  Widget _card(AppPalette p, BranchSummary b, {bool total = false}) {
    if (total) return _cardBody(p, b, total: true);
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => InstBranchRecordsScreen(branch: b.branchId))),
      child: _cardBody(p, b),
    );
  }

  Widget _cardBody(AppPalette p, BranchSummary b, {bool total = false}) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final stale = !total && now - b.at > 24 * 3600 * 1000;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: instCard(p).copyWith(border: total ? Border.all(color: p.teal, width: 1.5) : null),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(total ? Icons.hub_outlined : Icons.store_mall_directory_outlined, color: p.teal),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(b.branchId, style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold, fontSize: 16)),
              if (b.shopName.isNotEmpty) Text(b.shopName, style: TextStyle(color: p.textMuted, fontSize: 12)),
            ]),
          ),
          if (!total)
            Text(agoText(b.at, now), style: TextStyle(color: stale ? p.red : p.textMuted, fontSize: 12)),
        ]),
        const Divider(),
        _row(p, Loc.t('Receivable (to get)', 'لینا ہے'), instRs(b.receivable), color: p.teal),
        _row(p, Loc.t('Late', 'لیٹ'), '${instRs(b.overdue)} (${b.overdueCount})', color: b.overdue > 0 ? p.red : null),
        _row(p, Loc.t('Active plans', 'جاری پلان'), '${b.activePlans}'),
        _row(p, Loc.t('Collected today', 'آج کی وصولی'), instRs(b.collectedToday)),
        _row(p, Loc.t('Collected this month', 'اس مہینے کی وصولی'), instRs(b.collectedMonth)),
        _row(p, Loc.t('Profit this month', 'اس مہینے کا منافع'), instRs(b.profitMonth), color: p.blue),
        _row(p, Loc.t('Cash sales this month', 'اس مہینے نقد سیل'), instRs(b.cashSalesMonth)),
        _row(p, Loc.t('Stock', 'اسٹاک'), '${b.itemsInStock} • ${instRs(b.stockCostValue)}'),
        _row(p, Loc.t('Supplier payable', 'سپلائر کو دینا'), instRs(b.payable), color: b.payable > 0 ? p.orange : null),
        _row(p, Loc.t('Customers', 'کسٹمرز'), '${b.customers}'),
        if (!total)
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Text('${Loc.t('Open records', 'ریکارڈ کھولیں')} ›', style: TextStyle(color: p.teal, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        if (stale)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(Loc.t('Not updated for over a day — that branch has not synced.', 'ایک دن سے زیادہ پرانا — اس برانچ نے سنک نہیں کیا۔'),
                style: TextStyle(color: p.red, fontSize: 12)),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final today = DateTime.now();
    final todayStart = DateTime(today.year, today.month, today.day).millisecondsSinceEpoch;
    final l = _list;
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('All Branches', 'سب برانچیں'), Loc.t('Owner dashboard', 'مالک کا ڈیش بورڈ'), actions: [
          IconButton(
              tooltip: Loc.t('Refresh', 'تازہ کریں'),
              icon: const Icon(Icons.refresh, color: Colors.white),
              onPressed: _busy ? null : () => _load(publish: true)),
        ]),
        if (_busy) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _error != null
              ? ListView(padding: const EdgeInsets.all(16), children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: instCard(p),
                    child: Text(_error!, style: TextStyle(color: p.textDark)),
                  ),
                ])
              : l == null
                  ? const SizedBox()
                  : RefreshIndicator(
                      onRefresh: () => _load(publish: true),
                      child: ListView(padding: const EdgeInsets.all(14), children: [
                        if (l.length > 1) _card(p, combineSummaries(l, todayStart: todayStart), total: true),
                        for (final b in l) _card(p, b),
                        if (l.isEmpty)
                          Text(Loc.t('No branch has sent a summary yet. Each branch sends it after syncing.',
                              'ابھی کسی برانچ نے خلاصہ نہیں بھیجا۔ ہر برانچ سنک کے بعد بھیجتی ہے۔')),
                        const SizedBox(height: 8),
                        Text(
                            Loc.t('Each branch updates its summary after syncing (at most every 10 minutes). Only totals are shared — not customers or plans.',
                                'ہر برانچ سنک کے بعد اپنا خلاصہ بھیجتی ہے (زیادہ سے زیادہ ہر 10 منٹ)۔ صرف ٹوٹل شیئر ہوتے ہیں، کسٹمر یا پلان نہیں۔'),
                            style: TextStyle(color: p.textMuted, fontSize: 12)),
                      ]),
                    ),
        ),
      ]),
    );
  }
}

// ================================================================== stock transfer

class InstTransfersScreen extends StatefulWidget {
  const InstTransfersScreen({super.key});
  @override
  State<InstTransfersScreen> createState() => _InstTransfersScreenState();
}

class _InstTransfersScreenState extends State<InstTransfersScreen> {
  final repo = InstBranchRepository.instance;
  List<BranchTransfer> _in = const [], _out = const [];
  final Set<String> _imported = {};
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final i = await repo.incoming();
      final o = await repo.outgoing();
      final imp = <String>{};
      for (final t in i) {
        if (t.status == 'received' && await repo.imported(t.id)) imp.add(t.id);
      }
      // Bheja hua cancel hua (kisi aur device se) aur yahan pieces abhi bhi "transferred": wapas stock mein.
      for (final t in o) {
        if (t.status == 'cancelled') await repo.restoreCancelled(t);
      }
      if (mounted) {
        setState(() {
          _in = i;
          _out = o;
          _imported
            ..clear()
            ..addAll(imp);
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = repo.explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _act(Future<int> Function() f, String done) async {
    setState(() => _busy = true);
    try {
      final n = await f();
      if (mounted) instToast(context, '$done ($n)');
    } catch (e) {
      if (mounted) instToast(context, repo.explain(e));
    }
    if (mounted) await _load();
  }

  String _statusLabel(String s) => switch (s) {
        'sent' => Loc.t('Pending', 'زیر التوا'),
        'received' => Loc.t('Received', 'وصول'),
        'cancelled' => Loc.t('Cancelled', 'منسوخ'),
        _ => s,
      };

  Widget _tile(AppPalette p, BranchTransfer t, {required bool incoming}) {
    final color = t.status == 'received' ? p.teal : (t.status == 'cancelled' ? p.textMuted : p.orange);
    final needsImport = incoming && t.status == 'received' && !_imported.contains(t.id);
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: instCard(p),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(incoming ? Icons.call_received : Icons.call_made, color: color, size: 20),
          const SizedBox(width: 6),
          Expanded(
            child: Text(incoming ? '${Loc.t('From', 'سے')}: ${t.fromBranch}' : '${Loc.t('To', 'کو')}: ${t.toBranch}',
                style: TextStyle(color: p.textDark, fontWeight: FontWeight.bold)),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
            child: Text(_statusLabel(t.status), style: TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
        ]),
        const SizedBox(height: 4),
        Text('${_dateText(t.sentAt)} • ${t.items.length} ${Loc.t('pieces', 'پیس')}${t.sentBy.isEmpty ? '' : ' • ${t.sentBy}'}',
            style: TextStyle(color: p.textMuted, fontSize: 12)),
        const SizedBox(height: 4),
        for (final m in t.items.take(6))
          Text('• ${[_s(m['brand']), _s(m['model'])].where((x) => x.trim().isNotEmpty).join(' ')}'
              '${m['idValues'] is Map && (m['idValues'] as Map).isNotEmpty ? ' — ${(m['idValues'] as Map).values.first}' : ''}',
              style: TextStyle(color: p.textDark, fontSize: 13)),
        if (t.items.length > 6) Text('+ ${t.items.length - 6}', style: TextStyle(color: p.textMuted, fontSize: 12)),
        if (t.note.isNotEmpty) Text(t.note, style: TextStyle(color: p.textMuted, fontSize: 12, fontStyle: FontStyle.italic)),
        if (Session.isAdminOrManager && (t.pending || needsImport))
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: incoming
                  ? FilledButton.icon(
                      onPressed: _busy
                          ? null
                          : () => _act(() => needsImport ? repo.importItems(t) : repo.receive(t),
                              Loc.t('Added to stock', 'اسٹاک میں آ گئے')),
                      icon: const Icon(Icons.move_to_inbox_outlined),
                      label: Text(needsImport ? Loc.t('Add to stock', 'اسٹاک میں ڈالیں') : Loc.t('Receive', 'وصول کریں')),
                    )
                  : OutlinedButton.icon(
                      onPressed: _busy
                          ? null
                          : () async {
                              final ok = await _confirm(context, Loc.t('Cancel this transfer? The pieces come back to your stock.',
                                  'یہ ٹرانسفر منسوخ کریں؟ پیس واپس آپ کے اسٹاک میں آ جائیں گے۔'));
                              if (ok) await _act(() => repo.cancel(t), Loc.t('Back in stock', 'واپس اسٹاک میں'));
                            },
                      icon: const Icon(Icons.undo),
                      label: Text(Loc.t('Cancel', 'منسوخ کریں')),
                    ),
            ),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final pendingIn = _in.where((t) => t.pending).length;
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: p.bg,
        floatingActionButton: Session.isAdminOrManager
            ? FloatingActionButton.extended(
                onPressed: () async {
                  final sent = await Navigator.of(context).push<bool>(MaterialPageRoute(builder: (_) => const InstTransferSendScreen()));
                  if (sent == true) await _load();
                },
                icon: const Icon(Icons.send_outlined),
                label: Text(Loc.t('Send stock', 'اسٹاک بھیجیں')),
              )
            : null,
        body: Column(children: [
          instHeader(context, p, Loc.t('Stock Transfer', 'اسٹاک ٹرانسفر'),
              '${Loc.t('This branch', 'یہ برانچ')}: ${BranchConfigStore.current}', actions: [
            IconButton(
                tooltip: Loc.t('Refresh', 'تازہ کریں'),
                icon: const Icon(Icons.refresh, color: Colors.white),
                onPressed: _busy ? null : _load),
          ]),
          if (_busy) const LinearProgressIndicator(minHeight: 2),
          Material(
            color: p.cardWhite,
            child: TabBar(labelColor: p.teal, unselectedLabelColor: p.textMuted, indicatorColor: p.teal, tabs: [
              Tab(text: '${Loc.t('Incoming', 'آنے والے')}${pendingIn > 0 ? ' ($pendingIn)' : ''}'),
              Tab(text: Loc.t('Sent', 'بھیجے گئے')),
            ]),
          ),
          Expanded(
            child: _error != null
                ? ListView(padding: const EdgeInsets.all(16), children: [
                    Container(padding: const EdgeInsets.all(14), decoration: instCard(p), child: Text(_error!, style: TextStyle(color: p.textDark))),
                  ])
                : TabBarView(children: [
                    RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 90), children: [
                        for (final t in _in) _tile(p, t, incoming: true),
                        if (_in.isEmpty) Text(Loc.t('Nothing incoming.', 'کچھ نہیں آیا۔'), style: TextStyle(color: p.textMuted)),
                      ]),
                    ),
                    RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(padding: const EdgeInsets.fromLTRB(14, 14, 14, 90), children: [
                        for (final t in _out) _tile(p, t, incoming: false),
                        if (_out.isEmpty) Text(Loc.t('Nothing sent yet.', 'ابھی کچھ نہیں بھیجا۔'), style: TextStyle(color: p.textMuted)),
                      ]),
                    ),
                  ]),
          ),
        ]),
      ),
    );
  }
}

/// Stock ke pieces chun kar doosri branch ko bhejna.
class InstTransferSendScreen extends StatefulWidget {
  const InstTransferSendScreen({super.key});
  @override
  State<InstTransferSendScreen> createState() => _InstTransferSendScreenState();
}

class _InstTransferSendScreenState extends State<InstTransferSendScreen> {
  final repo = InstBranchRepository.instance;
  final _to = TextEditingController();
  final _note = TextEditingController();
  final _q = TextEditingController();
  List<InstItem> _items = const [];
  List<String> _recent = const [];
  final Set<int> _sel = {};
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final items = (await InstRepository.instance.items()).where((i) => i.inStock).toList();
    final r = await repo.recentTargets();
    if (mounted) {
      setState(() {
        _items = items;
        _recent = r;
      });
    }
  }

  @override
  void dispose() {
    _to.dispose();
    _note.dispose();
    _q.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final err = checkTransferTarget(BranchConfigStore.current, _to.text);
    if (err != null) {
      instToast(context, err);
      return;
    }
    if (_sel.isEmpty) {
      instToast(context, Loc.t('Select at least one piece.', 'کم از کم ایک پیس چنیں۔'));
      return;
    }
    final chosen = _items.where((i) => _sel.contains(i.id)).toList();
    final ok = await _confirm(
        context,
        Loc.t('Send ${chosen.length} pieces to branch "${_to.text.trim()}"? They leave your stock now and that branch receives them.',
            '${chosen.length} پیس برانچ "${_to.text.trim()}" کو بھیجیں؟ یہ ابھی آپ کے اسٹاک سے نکل جائیں گے اور وہ برانچ وصول کرے گی۔'));
    if (!ok) return;
    setState(() => _busy = true);
    try {
      await repo.send(items: chosen, toBranch: _to.text, note: _note.text);
      if (mounted) {
        instToast(context, Loc.t('Sent. The other branch will see it under Incoming.', 'بھیج دیا۔ دوسری برانچ کو "آنے والے" میں نظر آئے گا۔'));
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) instToast(context, repo.explain(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = ThemeManager.palette;
    final shown = _items.where((i) => i.matches(_q.text)).toList();
    return Scaffold(
      backgroundColor: p.bg,
      body: Column(children: [
        instHeader(context, p, Loc.t('Send Stock', 'اسٹاک بھیجیں'), '${Loc.t('From', 'سے')}: ${BranchConfigStore.current}'),
        Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 4),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TextField(
              controller: _to,
              decoration: InputDecoration(
                labelText: Loc.t('To branch code', 'کس برانچ کو (کوڈ)'),
                hintText: 'dusri-branch',
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
            if (_recent.isNotEmpty)
              Wrap(spacing: 6, children: [
                for (final r in _recent) ActionChip(label: Text(r), onPressed: () => setState(() => _to.text = r)),
              ]),
            const SizedBox(height: 8),
            TextField(
              controller: _note,
              decoration: InputDecoration(labelText: Loc.t('Note (optional)', 'نوٹ (اختیاری)'), border: const OutlineInputBorder(), isDense: true),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _q,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: Loc.t('Search model / IMEI', 'ماڈل / IMEI تلاش'),
                border: const OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ]),
        ),
        Expanded(
          child: ListView(padding: const EdgeInsets.fromLTRB(8, 0, 8, 8), children: [
            for (final it in shown)
              CheckboxListTile(
                value: _sel.contains(it.id),
                onChanged: (v) => setState(() => v == true ? _sel.add(it.id!) : _sel.remove(it.id)),
                title: Text(it.title, style: TextStyle(color: p.textDark)),
                subtitle: Text([it.primaryId, if (Session.isAdminOrManager) instRs(it.costPrice)].where((s) => s.isNotEmpty).join(' • '),
                    style: TextStyle(color: p.textMuted, fontSize: 12)),
              ),
            if (shown.isEmpty)
              Padding(padding: const EdgeInsets.all(16), child: Text(Loc.t('No stock.', 'اسٹاک نہیں۔'), style: TextStyle(color: p.textMuted))),
          ]),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 4, 14, 12),
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _busy ? null : _send,
                icon: const Icon(Icons.send_outlined),
                label: Text('${Loc.t('Send', 'بھیجیں')} (${_sel.length})'),
              ),
            ),
          ),
        ),
      ]),
    );
  }
}

/// JSON mein dekhne ke liye (debug / test).
String debugTransferJson(BranchTransfer t) => jsonEncode({'id': t.id, 'from': t.fromBranch, 'to': t.toBranch, 'n': t.items.length});

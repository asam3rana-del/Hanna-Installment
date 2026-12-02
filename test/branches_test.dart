import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:hanna_installment/db/app_database.dart';
import 'package:hanna_installment/installment/inst_branch_records.dart';
import 'package:hanna_installment/installment/inst_branches.dart';
import 'package:hanna_installment/installment/inst_models.dart';
import 'package:hanna_installment/installment/inst_repository.dart';
import 'package:hanna_installment/license/license_core.dart';
import 'package:hanna_installment/license/license_service.dart';
import 'package:hanna_installment/models/misc_entities.dart';
import 'package:hanna_installment/services/session.dart';
import 'package:hanna_installment/sync/branch_config_store.dart';
import 'package:hanna_installment/sync/cloud_config_store.dart';
import 'package:hanna_installment/sync/settings_sync.dart';
import 'package:hanna_installment/sync/sync_repository.dart';
import 'package:hanna_installment/sync/sync_types.dart';

/// Cloud ki jagah: transfers / khulase yaad mein (Firestore rules ki tarah 'sent' sirf ek dafa badalta).
class FakeCloud implements SyncBackend, BranchSharing {
  final transfers = <String, Map<String, Object?>>{};
  final summaries = <String, Map<String, Object?>>{};

  @override
  Future<bool> push(SyncQueueEntry entry) async => true;
  @override
  Future<PullResult> pull(int since) async => PullResult(serverTime: 1);
  @override
  Future<void> applyServerChanges(Database db, PullResult changes) async {}
  @override
  bool isPermissionDenied(Object e) => false;
  @override
  String permissionDeniedMessage() => 'denied';

  @override
  Future<void> writeBranchSummary(Map<String, Object?> data) async {
    summaries[BranchConfigStore.current] = {...data, 'branchId': BranchConfigStore.current};
  }
  @override
  Future<List<Map<String, Object?>>> readBranchSummaries() async => summaries.values.toList();
  @override
  Future<void> createTransfer(String id, Map<String, Object?> data) async {
    transfers[id] = data;
  }
  @override
  Future<List<Map<String, Object?>>> transfersWhere(String field, String branch) async =>
      [for (final e in transfers.entries) if (e.value[field] == branch) {...e.value, 'id': e.key}];
  final docs = <String, List<Map<String, Object?>>>{};
  @override
  Future<List<Map<String, Object?>>> branchDocs(String collection, String branch,
          {Map<String, Object?> where = const {}, int limit = 300}) async =>
      [
        for (final d in docs[collection] ?? const <Map<String, Object?>>[])
          if (d['branchId'] == branch &&
              where.entries.every((e) => e.key.endsWith('[]')
                  ? ((d[e.key.substring(0, e.key.length - 2)] as List?) ?? const []).contains(e.value)
                  : d[e.key] == e.value))
            d
      ].take(limit).toList();

  @override
  Future<List<Map<String, Object?>>> branchPrefix(String collection, String branch, String field, String prefix, {int limit = 20}) async => [
        for (final d in docs[collection] ?? const <Map<String, Object?>>[])
          if (d['branchId'] == branch && '${d[field] ?? ''}'.startsWith(prefix)) d
      ].take(limit).toList();

  @override
  Future<bool> setTransferStatus(String id, String to, Map<String, Object?> extra) async {
    final t = transfers[id];
    if (t == null || t['status'] != 'sent') return false;
    transfers[id] = {...t, ...extra, 'status': to};
    return true;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  // ------------------------------------------------------------------ pure

  group('pure', () {
    test('branch code ki jaanch', () {
      expect(checkTransferTarget('b1', 'b2'), isNull);
      expect(checkTransferTarget('b1', ' b2 '), isNull);
      expect(checkTransferTarget('b1', 'b1'), isNotNull);
      expect(checkTransferTarget('b1', 'a b'), isNotNull);
      expect(checkTransferTarget('b1', ''), isNotNull);
    });

    test('piece transfer mein jaa kar wapas wahi (IMEI, qeemat)', () {
      const it = InstItem(
          categoryId: 3,
          brand: 'Samsung',
          model: 'A15',
          color: 'Black',
          idValues: {'IMEI 1': '356789012345678'},
          costPrice: 30000,
          cashPrice: 36000,
          instPrice: 42000,
          warrantyMonths: 12,
          note: 'purana note');
      final m = transferItemOf(it, categoryName: 'Mobile', idFields: const ['IMEI 1', 'IMEI 2']);
      final back = itemFromTransfer(m, categoryId: 9, note: noteWithTransfer('', 't1', '← b1'), now: 5);
      expect(back.categoryId, 9);
      expect(back.title, 'Samsung A15');
      expect(back.idValues, {'IMEI 1': '356789012345678'});
      expect(back.costPrice, 30000);
      expect(back.instPrice, 42000);
      expect(back.status, itemInStock);
      expect(back.note, contains(transferMarker('t1')));
      expect(m.containsKey('note'), isFalse, reason: 'bhejne wali branch ka andarooni note nahi jata');
    });

    test('BranchTransfer.fromMap + khulason ka jor', () {
      final t = BranchTransfer.fromMap({
        'id': 'x',
        'fromBranch': 'b1',
        'toBranch': 'b2',
        'status': 'sent',
        'items': [
          {'model': 'A', 'costPrice': 100},
          {'model': 'B', 'costPrice': 50.5},
        ],
      });
      expect(t.pending, isTrue);
      expect(t.costTotal, 150.5);
      final all = combineSummaries([
        const BranchSummary(branchId: 'b1', at: 100, receivable: 1000, collectedToday: 50, activePlans: 2),
        const BranchSummary(branchId: 'b2', at: 10, receivable: 500, collectedToday: 70, activePlans: 1),
      ], todayStart: 50);
      expect(all.receivable, 1500);
      expect(all.activePlans, 3);
      expect(all.collectedToday, 50, reason: 'kal ka khulasa aaj ki wasooli mein nahi');
      expect(BranchSummary.fromMap(const BranchSummary(branchId: 'b1', receivable: 5).toMap()).receivable, 5);
    });
  });

  group('branch record (maalik, sirf dekhna)', () {
    final plans = <Map<String, Object?>>[
      {
        'serverId': 'p1', 'planNo': 'Q-B20001', 'customerServerId': 'c1', 'itemServerId': 'i1', 'status': 'active',
        'totalPrice': 1000, 'advance': 200, 'createdAt': 10,
        'schedule': [
          {'seq': 2, 'dueDate': 200, 'amount': 400},
          {'seq': 1, 'dueDate': 100, 'amount': 400},
        ],
      },
      {'serverId': 'p2', 'planNo': 'Q-B20002', 'customerServerId': 'c2', 'status': 'completed', 'totalPrice': 500, 'createdAt': 99},
      {'serverId': 'p3', 'planNo': 'Q-B20003', 'customerServerId': 'c1', 'status': 'active', 'totalPrice': 1, '_deleted': true},
    ];
    final customers = <Map<String, Object?>>[
      {'serverId': 'c1', 'name': 'Ali', 'phone': '0300'},
      {'serverId': 'c2', 'name': 'Bilal', 'phone': '0311'},
    ];

    test('plans + customer naam, mita hua bahar, jaari pehle, schedule tarteeb se', () {
      final rows = branchPlanRows(plans, customers);
      expect(rows.map((r) => r.planNo), ['Q-B20001', 'Q-B20002']);
      expect(rows.first.customerName, 'Ali');
      expect(rows.first.schedule.map((s) => s.seq), [1, 2]);
      expect(rows.first.matches('0300'), isTrue);
      expect(rows.first.matches('bilal'), isFalse);
    });

    test('IMEI search: imeiList array-contains se item milta hai', () async {
      final c = FakeCloud();
      c.docs['inst_items'] = [
        {'branchId': 'b2', 'serverId': 'inst_item:X-1', 'imeiList': ['356938035643809', 'R58M12ABCDE'], 'status': 'sold'},
        {'branchId': 'b1', 'serverId': 'inst_item:Y-1', 'imeiList': ['356938035643809'], 'status': 'in_stock'},
      ];
      final hit = await c.branchDocs('inst_items', 'b2', where: {'imeiList[]': '356938035643809'});
      expect(hit.map((e) => e['serverId']), ['inst_item:X-1']);
      expect(await c.branchDocs('inst_items', 'b2', where: {'imeiList[]': '000'}), isEmpty);
    });

    test('search: kya likha hai pehchan + roop (reads bachane ko seedhi barabari)', () {
      expect(branchSearchKind('q-7f0012'), BranchSearchKind.plan);
      expect(branchSearchKind('35201-1234567-1'), BranchSearchKind.cnic);
      expect(branchSearchKind('0300 1234567'), BranchSearchKind.phone);
      expect(branchSearchKind('ali'), BranchSearchKind.name);
      expect(branchSearchKind('a'), BranchSearchKind.tooShort);
      expect(branchSearchKind('123'), BranchSearchKind.tooShort);
      expect(branchSearchKind('356938035643809'), BranchSearchKind.imei);
      expect(branchSearchKind('3569 3803 5643 809'), BranchSearchKind.imei);
      expect(branchSearchKind('R58M12ABCDE'), BranchSearchKind.imei);
      expect(branchSearchKind('+923001234567'), BranchSearchKind.phone);
      expect(branchSearchKind('ali khan 2'), BranchSearchKind.name);
      expect(phoneVariants('0300-1234567'), containsAll(['03001234567', '+923001234567', '923001234567']));
      expect(phoneVariants('+923001234567'), contains('03001234567'));
      expect(cnicVariants('3520112345671'), contains('35201-1234567-1'));
      expect(nameVariants('ali khan'), containsAll(['ali khan', 'Ali khan', 'Ali Khan']));
      expect(branchItemIds('{"IMEI 1":"3567","IMEI 2":""}'), {'IMEI 1': '3567'});
      expect(branchItemIds({'Serial': 'X1'}), {'Serial': 'X1'});
      expect(branchItemIds('ghalat'), isEmpty);
      expect(branchItemTitle({'brand': 'Samsung', 'model': 'A15', 'idValues': '{"IMEI 1":"3567"}'}), 'Samsung A15 • 3567');
    });

    test('wasool / baqi / qiston ki haalat (advance qiston mein nahi ginta)', () {
      final p = branchPlanRows(plans, customers).first;
      final m = branchPlanMoney(p, [
        {'kind': 'advance', 'amount': 200},
        {'kind': 'installment', 'amount': 400, 'fine': 50},
        {'kind': 'installment', 'amount': 100},
        {'kind': 'installment', 'amount': 999, '_deleted': true},
      ]);
      expect(m.paid, 700);
      expect(m.installmentsPaid, 500);
      expect(m.remaining, 300);
      expect(m.fines, 50);
      expect(branchScheduleState(p, m.installmentsPaid, 150), ['paid', 'part']);
      expect(branchScheduleState(p, m.installmentsPaid, 250), ['paid', 'late']);
      expect(branchScheduleState(p, 0, 50), ['due', 'due']);
    });
  });

  // ------------------------------------------------------------------ asal DB + fake cloud

  group('transfer (DB)', () {
    late Directory tempDir;
    late FakeCloud cloud;
    late int catId;
    final repo = InstBranchRepository.instance;

    Future<int> newItem(String model, String imei) async {
      final db = await AppDatabase.instance.database;
      return db.insert('inst_items', {
        'categoryId': catId,
        'brand': 'Samsung',
        'model': model,
        'idValues': '{"IMEI 1":"$imei"}',
        'costPrice': 30000.0,
        'cashPrice': 36000.0,
        'status': itemInStock,
      });
    }

    Future<InstItem> item(int id) async {
      final db = await AppDatabase.instance.database;
      return InstItem.fromMap((await db.query('inst_items', where: 'id = ?', whereArgs: [id])).first);
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      tempDir = await Directory.systemTemp.createTemp('ah_branches_');
      await AppDatabase.instance.close();
      await databaseFactory.setDatabasesPath(tempDir.path);
      final db = await AppDatabase.instance.database;
      Session.username = 'branch-tester';
      Session.role = 'admin';
      LicenseService.instance.status.value = LicenseStatus.active;
      await BranchConfigStore.set('b1');
      SettingsSync.cloudConfigured = () async => true;
      cloud = FakeCloud();
      SyncRepository.backend = cloud;
      catId = await db.insert('inst_categories', {'name': 'Mobile', 'idFields': '["IMEI 1"]'});
    });

    tearDown(() async {
      await AppDatabase.instance.close();
      SyncRepository.backend = null;
      SettingsSync.cloudConfigured = CloudConfigStore.cloudReady;
      await BranchConfigStore.clear();
      Session.username = null;
      Session.role = 'cashier';
      LicenseService.instance.status.value = null;
      await tempDir.delete(recursive: true);
    });

    test('bhejna: cloud par transfer, yahan pieces "transferred" (stock se bahar)', () async {
      final a = await newItem('A15', '356789012345678');
      final id = await repo.send(items: [await item(a)], toBranch: 'b2', note: 'jaldi');
      final t = cloud.transfers[id]!;
      expect(t['fromBranch'], 'b1');
      expect(t['toBranch'], 'b2');
      expect(t['status'], 'sent');
      expect((t['items'] as List).length, 1);
      expect(((t['items'] as List).first as Map)['categoryName'], 'Mobile');
      final after = await item(a);
      expect(after.status, itemTransferred);
      expect(after.note, contains(transferMarker(id)));
      expect((await InstRepository.instance.homeStats()).itemsInStock, 0);
    });

    test('bhejna rad: apni branch, cashier, stock se bahar piece', () async {
      final a = await newItem('A15', '356789012345678');
      await expectLater(repo.send(items: [await item(a)], toBranch: 'b1'), throwsArgumentError);
      Session.role = 'cashier';
      await expectLater(repo.send(items: [await item(a)], toBranch: 'b2'), throwsArgumentError);
      Session.role = 'admin';
      final db = await AppDatabase.instance.database;
      await db.update('inst_items', {'status': itemSold}, where: 'id = ?', whereArgs: [a]);
      await expectLater(repo.send(items: [await item(a)], toBranch: 'b2'), throwsArgumentError);
      expect(cloud.transfers, isEmpty);
    });

    test('pending cancel: pieces wapas stock mein, cloud par cancelled', () async {
      final a = await newItem('A15', '356789012345678');
      final id = await repo.send(items: [await item(a)], toBranch: 'b2');
      final t = BranchTransfer.fromMap({...cloud.transfers[id]!, 'id': id});
      expect(await repo.cancel(t), 1);
      expect((await item(a)).status, itemInStock);
      expect(cloud.transfers[id]!['status'], 'cancelled');
      await expectLater(repo.cancel(t), throwsArgumentError, reason: 'dobara nahi');
    });

    test('aane wala transfer: nayi category + naya piece stock mein, sirf ek dafa', () async {
      cloud.transfers['in1'] = {
        'fromBranch': 'b2',
        'toBranch': 'b1',
        'status': 'sent',
        'sentAt': 1,
        'items': [
          {
            'categoryName': 'LED',
            'idFields': ['Serial No.'],
            'brand': 'Haier',
            'model': '32 inch',
            'idValues': {'Serial No.': 'HR-998877'},
            'costPrice': 40000,
            'cashPrice': 48000,
          },
        ],
      };
      final list = await repo.incoming();
      expect(list.single.pending, isTrue);
      expect(await repo.receive(list.single), 1);
      expect(cloud.transfers['in1']!['status'], 'received');
      final items = await InstRepository.instance.items(status: itemInStock);
      expect(items.single.title, 'Haier 32 inch');
      expect(items.single.costPrice, 40000);
      final cats = await InstRepository.instance.categories();
      expect(cats.map((c) => c.name), contains('LED'));
      expect(await repo.imported('in1'), isTrue);
      expect(await repo.importItems(list.single), 0, reason: 'dobara import nahi');
      await expectLater(repo.receive(list.single), throwsArgumentError, reason: 'cloud par pehle hi received');
    });

    test('wahi IMEI pehle se stock mein: receive se pehle hi rad (cloud par sent hi rahe)', () async {
      await newItem('A15', '356789012345678');
      cloud.transfers['in2'] = {
        'fromBranch': 'b2',
        'toBranch': 'b1',
        'status': 'sent',
        'items': [
          {'categoryName': 'Mobile', 'model': 'A15', 'idValues': {'IMEI 1': '356789012345678'}},
        ],
      };
      final t = (await repo.incoming()).single;
      await expectLater(repo.receive(t), throwsArgumentError);
      expect(cloud.transfers['in2']!['status'], 'sent');
    });

    test('bheja hua piece wapas aaya: wahi row dobara stock mein (duplicate nahi)', () async {
      final a = await newItem('A15', '356789012345678');
      await repo.send(items: [await item(a)], toBranch: 'b2');
      cloud.transfers['back'] = {
        'fromBranch': 'b2',
        'toBranch': 'b1',
        'status': 'sent',
        'items': [
          {'categoryName': 'Mobile', 'brand': 'Samsung', 'model': 'A15', 'idValues': {'IMEI 1': '356789012345678'}, 'costPrice': 30000},
        ],
      };
      final t = (await repo.incoming()).single;
      expect(await repo.receive(t), 1);
      final db = await AppDatabase.instance.database;
      final n = (await db.rawQuery('SELECT COUNT(*) AS n FROM inst_items')).first['n'];
      expect(n, 1);
      expect((await item(a)).status, itemInStock);
    });

    test('branch record: naam ke shuru se search sirf us branch mein', () async {
      cloud.docs['customers'] = [
        {'branchId': 'b2', 'serverId': 'c1', 'name': 'Ali Khan'},
        {'branchId': 'b2', 'serverId': 'c2', 'name': 'Bilal'},
        {'branchId': 'b3', 'serverId': 'c3', 'name': 'Ali Raza'},
      ];
      final api = await repo.api();
      final r = await api.branchPrefix('customers', 'b2', 'name', 'Ali');
      expect(r.single['serverId'], 'c1');
    });

    test('branch record: sirf us branch ke docs, extra filter ke saath', () async {
      cloud.docs['inst_items'] = [
        {'branchId': 'b2', 'serverId': 'x1', 'status': itemInStock},
        {'branchId': 'b2', 'serverId': 'x2', 'status': itemSold},
        {'branchId': 'b3', 'serverId': 'x3', 'status': itemInStock},
      ];
      final api = await repo.api();
      final r = await api.branchDocs('inst_items', 'b2', where: const {'status': itemInStock});
      expect(r.single['serverId'], 'x1');
    });

    test('khulasa: is branch ke ankde cloud par', () async {
      await newItem('A15', '356789012345678');
      await repo.publishSummary(force: true);
      final s = BranchSummary.fromMap(cloud.summaries['b1']!);
      expect(s.branchId, 'b1');
      expect(s.itemsInStock, 1);
      expect(s.stockCostValue, 30000);
      final all = await repo.summaries();
      expect(all.single.branchId, 'b1');
    });
  });
}

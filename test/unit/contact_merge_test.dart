import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dolo/core/contacts/contact_merge.dart';
import 'package:dolo/core/database/app_database.dart';
import 'package:dolo/core/database/tables.dart';
import 'package:dolo/core/sync/group_cloud.dart';
import 'package:dolo/core/sync/sync_service.dart';

import '../helpers/test_database.dart';

const _real = '33333333-3333-3333-3333-333333333333'; // real Sheeda's account

Future<Database> _db() => AppDatabase.instance.database;

Future<void> _contact(String id, String name, {int shadow = 1, String phone = ''}) async =>
    (await _db()).insert(DbTables.contacts, {
      'id': id, 'name': name, 'phone': phone, 'raast_id': '', 'avatar_initials': 'SH',
      'avatar_color': '#12B76A', 'is_shadow': shadow,
      'created_at': DateTime.now().toIso8601String(),
    });

Future<void> _expense(String id, String payer, Map<String, int> shares,
    {String? group}) async {
  final db = await _db();
  await db.insert(DbTables.expenses, {
    'id': id, 'group_id': group, 'payer_id': payer, 'title': id, 'category': 'Food',
    'total_amount': shares.values.fold<int>(0, (a, b) => a + b), 'split_mode': 'equal',
    'payment_method': 'Cash', 'is_settled': 0, 'is_trashed': 0,
    'created_at': DateTime.now().toIso8601String(),
  });
  for (final e in shares.entries) {
    await db.insert(DbTables.expenseSplits, {
      'id': '${id}_${e.key}', 'expense_id': id, 'contact_id': e.key,
      'share_amount': e.value, 'is_paid': e.key == payer ? 1 : 0,
    });
  }
}

void main() {
  setUpAll(() async {
    setUpTestDatabase();
    await databaseFactory.setDatabasesPath(
        Directory.systemTemp.createTempSync('dolo_merge_test').path);
  });

  setUp(() async {
    final db = await _db();
    await ContactMerge.ensureAliasTable(db);
    for (final t in [
      DbTables.expenseSplits, DbTables.expenses, DbTables.groupMembers,
      DbTables.groups, DbTables.syncJournal, ContactMerge.aliasTable,
    ]) {
      await db.delete(t);
    }
    await db.delete(DbTables.contacts, where: 'id != ?', whereArgs: ['user_self']);
    await db.insert(DbTables.groups, {
      'id': 'g1', 'name': 'Hostel', 'created_at': DateTime.now().toIso8601String(),
      'cloud_synced': 1,
    });
    await _contact('c_sheeda', 'Sheeda', phone: '03001234567');
    await _contact(_real, 'Sheeda K', shadow: 0);
    for (final c in ['user_self', 'c_sheeda', _real]) {
      await db.insert(DbTables.groupMembers, {
        'id': 'g1_$c', 'group_id': 'g1', 'contact_id': c, 'nickname': c,
        'joined_at': DateTime.now().toIso8601String(),
      });
    }
  });

  test('merging moves khata and group history to the real account', () async {
    // Personal khata: offline Sheeda owes you 500.
    await _expense('khata1', 'user_self', {'c_sheeda': 500, 'user_self': 0});
    // A group expense where both "Sheedas" got a share (the duplicate problem).
    await _expense('g_exp', 'user_self', {'user_self': 300, 'c_sheeda': 300, _real: 300},
        group: 'g1');

    final shared = await ContactMerge.merge(from: 'c_sheeda', to: _real);
    expect(shared, ['g1']);

    final db = await _db();
    expect(await db.query(DbTables.contacts, where: 'id = ?', whereArgs: ['c_sheeda']), isEmpty);
    final real = (await db.query(DbTables.contacts, where: 'id = ?', whereArgs: [_real])).single;
    expect(real['phone'], '03001234567', reason: 'kept from the offline contact');

    final khataSplit = (await db.query(DbTables.expenseSplits,
            where: 'expense_id = ? AND contact_id = ?', whereArgs: ['khata1', _real]))
        .single;
    expect(khataSplit['share_amount'], 500);
    expect((await db.query(DbTables.expenses, where: 'id = ?', whereArgs: ['khata1']))
        .single['group_id'], isNull, reason: 'still a private khata');

    final groupSplits = await db.query(DbTables.expenseSplits,
        where: 'expense_id = ? AND contact_id = ?', whereArgs: ['g_exp', _real]);
    expect(groupSplits.single['share_amount'], 600, reason: 'two shares added up');

    final members = await db.query(DbTables.groupMembers, where: 'group_id = ?', whereArgs: ['g1']);
    expect(members.map((m) => m['contact_id']), unorderedEquals(['user_self', _real]));

    expect(await ContactMerge.resolve(db, 'c_sheeda'), _real);
  });

  test('another phone applies a merge it receives through sync', () async {
    await _expense('g_exp', _real, {_real: 200, 'c_sheeda': 0, 'user_self': 200}, group: 'g1');

    await SyncService.ingestRemoteEvents([
      {
        'event_id': 'evt_merge',
        'group_id': 'g1',
        'event_type': 'contact_merged',
        'created_at': DateTime.now().toIso8601String(),
        'payload': {'from': 'c_sheeda', 'to': _real},
      },
    ]);

    final db = await _db();
    expect(await db.query(DbTables.contacts, where: 'id = ?', whereArgs: ['c_sheeda']), isEmpty);
    expect(await ContactMerge.resolve(db, 'c_sheeda'), _real);
  });

  test('late events and the cloud member list respect the merge', () async {
    await ContactMerge.merge(from: 'c_sheeda', to: _real);

    // An expense recorded on another phone before it heard about the merge.
    await SyncService.ingestRemoteEvents([
      {
        'event_id': 'evt_late',
        'group_id': 'g1',
        'event_type': 'expense_created',
        'created_at': DateTime.now().toIso8601String(),
        'payload': {
          'expense_id': 'late', 'title': 'Chai', 'category': 'Food', 'total_amount': 100,
          'split_mode': 'equal', 'payer_id': 'c_sheeda',
          'splits': [
            {'contact_id': 'c_sheeda', 'share_amount': 50, 'is_paid': 1},
            {'contact_id': 'user_self', 'share_amount': 50, 'is_paid': 0},
          ],
        },
      },
    ]);
    final db = await _db();
    expect((await db.query(DbTables.expenses, where: 'id = ?', whereArgs: ['late'])).single['payer_id'],
        _real);
    expect(await db.query(DbTables.contacts, where: 'id = ?', whereArgs: ['c_sheeda']), isEmpty);

    // The cloud still lists the offline row: it must not come back.
    await GroupCloud.applyMembers([
      {'group_id': 'g1', 'contact_id': 'c_sheeda', 'nickname': 'Sheeda', 'user_id': null},
    ], ownUid: 'me');
    expect(await db.query(DbTables.contacts, where: 'id = ?', whereArgs: ['c_sheeda']), isEmpty);
  });
}

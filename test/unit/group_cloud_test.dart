import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dolo/core/database/app_database.dart';
import 'package:dolo/core/database/tables.dart';
import 'package:dolo/core/sync/group_cloud.dart';
import 'package:dolo/core/sync/sync_service.dart';
import 'package:dolo/features/groups/presentation/widgets/invite_sheet.dart';

import '../helpers/test_database.dart';

const _myUid = '11111111-1111-1111-1111-111111111111';
const _bilalUid = '22222222-2222-2222-2222-222222222222';

void main() {
  setUpAll(() async {
    setUpTestDatabase();
    // Own database folder: test files run in parallel.
    await databaseFactory.setDatabasesPath(
        Directory.systemTemp.createTempSync('dolo_group_cloud').path);
  });

  setUp(() async {
    final db = await AppDatabase.instance.database;
    await db.delete(DbTables.groupMembers);
    await db.delete(DbTables.expenseSplits);
    await db.delete(DbTables.expenses);
    await db.delete(DbTables.syncJournal);
    await db.delete(DbTables.groups);
    await db.delete(DbTables.contacts, where: 'id != ?', whereArgs: ['user_self']);
    await db.insert(DbTables.groups, {
      'id': 'g1',
      'name': 'Hostel',
      'created_at': DateTime.now().toIso8601String(),
      'cloud_synced': 1,
    });
  });

  test('downloaded members become contacts; your own row maps to you', () async {
    final added = await GroupCloud.applyMembers([
      {'group_id': 'g1', 'contact_id': _myUid, 'nickname': 'Talha', 'user_id': _myUid},
      {'group_id': 'g1', 'contact_id': _bilalUid, 'nickname': 'Bilal', 'user_id': _bilalUid},
      {'group_id': 'g1', 'contact_id': 'c_sheeda', 'nickname': 'Sheeda', 'user_id': null},
    ], ownUid: _myUid);
    expect(added, 3);

    final db = await AppDatabase.instance.database;
    final members = await db.query(DbTables.groupMembers, orderBy: 'contact_id');
    expect(members.map((m) => m['contact_id']),
        containsAll(['user_self', _bilalUid, 'c_sheeda']));

    final bilal = (await db.query(DbTables.contacts,
            where: 'id = ?', whereArgs: [_bilalUid]))
        .single;
    expect(bilal['name'], 'Bilal');
    expect(bilal['is_shadow'], 0, reason: 'has a Dolo account');
    final sheeda = (await db.query(DbTables.contacts,
            where: 'id = ?', whereArgs: ['c_sheeda']))
        .single;
    expect(sheeda['is_shadow'], 1, reason: 'offline friend');

    // Running again adds nothing new.
    expect(
      await GroupCloud.applyMembers([
        {'group_id': 'g1', 'contact_id': _bilalUid, 'nickname': 'Bilal', 'user_id': _bilalUid},
      ], ownUid: _myUid),
      0,
    );
  });

  test('a synced expense from a friend creates their contact, then the '
      'member sync gives them their real name', () async {
    await SyncService.ingestRemoteEvents([
      {
        'event_id': 'evt_1',
        'group_id': 'g1',
        'event_type': 'expense_created',
        'created_at': DateTime.now().toIso8601String(),
        'payload': {
          'expense_id': 'e1',
          'title': 'Biryani',
          'category': 'Food',
          'total_amount': 900,
          'split_mode': 'equal',
          'payer_id': _bilalUid,
          'splits': [
            {'contact_id': _bilalUid, 'share_amount': 450, 'is_paid': 1},
            {'contact_id': 'user_self', 'share_amount': 450, 'is_paid': 0},
          ],
        },
      },
    ]);

    final db = await AppDatabase.instance.database;
    // Before the fix this row was silently skipped (missing avatar_color).
    var bilal = (await db.query(DbTables.contacts,
            where: 'id = ?', whereArgs: [_bilalUid]))
        .single;
    expect(bilal['name'], 'Group member');
    expect((await db.query(DbTables.expenses)).single['payer_id'], _bilalUid);

    await GroupCloud.applyMembers([
      {'group_id': 'g1', 'contact_id': _bilalUid, 'nickname': 'Bilal', 'user_id': _bilalUid},
    ], ownUid: _myUid);
    bilal = (await db.query(DbTables.contacts,
            where: 'id = ?', whereArgs: [_bilalUid]))
        .single;
    expect(bilal['name'], 'Bilal');
  });

  test('join rejects a code that is too short without going online', () async {
    final r = await GroupCloud.join('ab');
    expect(r.ok, isFalse);
    expect(r.error, 'Enter the full invite code');
  });

  test('invite message includes the group and the code', () {
    final msg = InviteSheet.message('Hostel', '4F9A2C1E');
    expect(msg, contains('*Hostel*'));
    expect(msg, contains('*4F9A2C1E*'));
    expect(msg, contains('Join with code'));
  });
}

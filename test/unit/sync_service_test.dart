import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dolo/core/database/app_database.dart';
import 'package:dolo/core/database/tables.dart';
import 'package:dolo/core/sync/group_cloud.dart';
import 'package:dolo/core/sync/sync_service.dart';

import '../helpers/test_database.dart';

void main() {
  setUpAll(setUpTestDatabase);

  setUp(() async {
    final db = await AppDatabase.instance.database;
    await db.delete(DbTables.syncJournal);
  });

  test('SyncService handles unconfigured cloud state gracefully', () async {
    final syncService = SyncService();
    // Default placeholder in template .env
    expect(syncService.isConfigured, isFalse);

    final result = await syncService.syncAll();
    expect(result.success, isFalse);
    expect(result.syncedCount, 0);
    expect(result.message, contains('Cloud relay is not configured'));
  });

  test('SyncService.recordGroupEvent inserts into local sync_journal', () async {
    await SyncService.recordGroupEvent(
      eventId: 'evt_test_1',
      groupId: 'group_hostel',
      eventType: 'insert_expense',
      payload: {'title': 'Hostel Milk', 'amount': 250},
    );

    final db = await AppDatabase.instance.database;
    final rows = await db.query(
      DbTables.syncJournal,
      where: 'event_id = ?',
      whereArgs: ['evt_test_1'],
    );

    expect(rows.length, 1);
    expect(rows.first['group_id'], 'group_hostel');
    expect(rows.first['event_type'], 'insert_expense');
    expect(rows.first['is_synced'], 0);
  });

  test('ingestRemoteEvents stores pulled events as synced and skips duplicates',
      () async {
    final events = [
      {
        'event_id': 'remote_1',
        'group_id': 'group_hostel',
        'event_type': 'EVENT_EXPENSE_CREATED',
        'payload': {'title': 'Mess bill', 'total_amount': 4800},
        'created_at': '2026-11-01T10:00:00Z',
      },
      {
        'event_id': 'remote_2',
        'group_id': 'group_hostel',
        'event_type': 'EVENT_SETTLEMENT_RECORDED',
        'payload': {'total_paid': 1200},
        'created_at': '2026-11-02T10:00:00Z',
      },
    ];

    expect(await SyncService.ingestRemoteEvents(events), 2);
    // A second pull of the same events adds nothing.
    expect(await SyncService.ingestRemoteEvents(events), 0);

    final db = await AppDatabase.instance.database;
    final rows = await db.query(
      DbTables.syncJournal,
      orderBy: 'event_id',
    );
    expect(rows.map((r) => r['event_id']), ['remote_1', 'remote_2']);
    // Pulled rows must never be pushed back to the cloud.
    expect(rows.every((r) => r['is_synced'] == 1), isTrue);
    expect(rows.first['payload'], contains('Mess bill'));
  });

  test('recordGroupEvent rejects blank groupId and uses UTC + UUIDv4 + last known UID',
      () async {
    expect(
      () => SyncService.recordGroupEvent(
        groupId: '   ',
        eventType: 'expense_created',
        payload: {'total_amount': 100},
      ),
      throwsA(isA<ArgumentError>()),
    );

    final db = await AppDatabase.instance.database;
    // Simulate signed-out state with last_supabase_user_id retained.
    await db.delete(DbTables.appSettings,
        where: 'key = ?', whereArgs: [SyncService.supabaseUserIdKey]);
    await db.insert(
      DbTables.appSettings,
      {'key': SyncService.lastSupabaseUserIdKey, 'value': 'uid-saved-123'},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );

    await SyncService.recordGroupEvent(
      groupId: 'group_hostel',
      eventType: 'expense_created',
      payload: {
        'expense_id': 'e_off',
        'payer_id': 'user_self',
        'total_amount': 500,
        'splits': [
          {'contact_id': 'user_self', 'share_amount': 500, 'is_paid': 1},
        ],
      },
    );

    final row = (await db.query(DbTables.syncJournal)).single;
    expect((row['created_at'] as String).endsWith('Z'), isTrue);
    expect(row['event_id'], isNot(startsWith('evt_')));
    expect(row['payload'] as String, contains('uid-saved-123'));
    expect(row['payload'] as String, isNot(contains('user_self')));
  });

  test('GroupCloud.normalizeInviteCode accepts 8-hex and 12-hex codes cleanly', () {
    expect(GroupCloud.normalizeInviteCode('4f9a-2c1e'), '4F9A2C1E');
    expect(GroupCloud.normalizeInviteCode('a1b2c3d4e5f6'), 'A1B2C3D4E5F6');
    expect(GroupCloud.normalizeInviteCode('ab12'), isNull);
  });
}

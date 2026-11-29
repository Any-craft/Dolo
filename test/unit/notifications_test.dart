import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dolo/core/database/app_database.dart';
import 'package:dolo/core/database/tables.dart';
import 'package:dolo/core/notifications/activity_feed.dart';
import 'package:dolo/core/notifications/notification_store.dart';
import 'package:dolo/core/notifications/reminder_scheduler.dart';

import '../helpers/test_database.dart';

// Rows created here all start with "nt_" so other test files that share
// the test database are left alone.
Future<void> _contact(String id, String name) async {
  final db = await AppDatabase.instance.database;
  await db.rawInsert(
    'INSERT OR IGNORE INTO "${DbTables.contacts}" '
    '(id, name, phone, raast_id, avatar_initials, avatar_color, is_shadow, created_at) '
    'VALUES (?, ?, "", "", "NT", "#12B76A", 0, ?)',
    [id, name, DateTime.now().toIso8601String()],
  );
}

Future<void> _expense({
  required String id,
  required String payer,
  required DateTime createdAt,
  required Map<String, int> unpaidShares,
  String? groupId,
  int total = 1000,
}) async {
  final db = await AppDatabase.instance.database;
  await db.insert(DbTables.expenses, {
    'id': id,
    'group_id': groupId,
    'payer_id': payer,
    'title': 'Biryani',
    'category': 'Food',
    'total_amount': total,
    'split_mode': 'equal',
    'payment_method': 'Cash',
    'is_settled': 0,
    'is_trashed': 0,
    'created_at': createdAt.toIso8601String(),
  });
  for (final e in unpaidShares.entries) {
    await db.insert(DbTables.expenseSplits, {
      'id': '${id}_${e.key}',
      'expense_id': id,
      'contact_id': e.key,
      'share_amount': e.value,
      'is_paid': 0,
    });
  }
}

Future<List<AppNotification>> _mine() async => (await NotificationStore.list())
    .where((n) =>
        (n.contactId ?? '').startsWith('nt_') ||
        (n.groupId ?? '').startsWith('nt_'))
    .toList();

void main() {
  group('ReminderScheduler.plan', () {
    final now = DateTime(2026, 11, 25, 20, 0); // Wednesday 8 pm

    test('says nothing when reminders are off or nobody owes you', () {
      const dues = DuesSummary([Debtor(contactId: 'a', name: 'Sheeda', amount: 500)]);
      expect(
        ReminderScheduler.plan(
            enabled: false, weekly: false, hour: 21, minute: 0, dues: dues, now: now),
        isNull,
      );
      expect(
        ReminderScheduler.plan(
            enabled: true,
            weekly: false,
            hour: 21,
            minute: 0,
            dues: const DuesSummary([]),
            now: now),
        isNull,
      );
    });

    test('names the biggest debtor and the total', () {
      const dues = DuesSummary([
        Debtor(contactId: 'a', name: 'Sheeda', amount: 1200),
        Debtor(contactId: 'b', name: 'Kaptaan', amount: 450),
        Debtor(contactId: 'c', name: 'Hamza', amount: 300),
      ]);
      final plan = ReminderScheduler.plan(
          enabled: true, weekly: false, hour: 21, minute: 0, dues: dues, now: now)!;
      expect(plan.body, contains('Sheeda owes you Rs 1,200'));
      expect(plan.body, contains('2 others'));
      expect(plan.body, contains('Rs 1,950 in total'));
    });

    test('daily: later today, or tomorrow if the time has passed', () {
      expect(
        ReminderScheduler.nextAt(now: now, hour: 21, minute: 0, weekly: false),
        DateTime(2026, 11, 25, 21, 0),
      );
      expect(
        ReminderScheduler.nextAt(now: now, hour: 9, minute: 30, weekly: false),
        DateTime(2026, 11, 26, 9, 30),
      );
    });

    test('weekly: the coming Sunday', () {
      expect(
        ReminderScheduler.nextAt(now: now, hour: 21, minute: 0, weekly: true),
        DateTime(2026, 11, 29, 21, 0),
      );
      // On Sunday after the time, it is next Sunday.
      expect(
        ReminderScheduler.nextAt(
            now: DateTime(2026, 11, 29, 22, 0), hour: 21, minute: 0, weekly: true),
        DateTime(2026, 12, 6, 21, 0),
      );
    });
  });

  group('ActivityFeed', () {
    setUpAll(() async {
      setUpTestDatabase();
      // Own database folder: test files run in parallel, and others wipe
      // the shared expenses table in their setUp.
      await databaseFactory.setDatabasesPath(
          Directory.systemTemp.createTempSync('dolo_notifications_test').path);
    });

    setUp(() async {
      final db = await AppDatabase.instance.database;
      await NotificationStore.ensureTable(db);
      await db.delete(NotificationStore.table,
          where: "contact_id LIKE 'nt_%' OR group_id LIKE 'nt_%'");
      await db.delete(DbTables.expenseSplits, where: "id LIKE 'nt_%'");
      await db.delete(DbTables.expenses, where: "id LIKE 'nt_%'");
      await db.delete(DbTables.groups, where: "id LIKE 'nt_%'");
      await _contact('nt_sheeda', 'Sheeda');
      await _contact('nt_bilal', 'Bilal');
    });

    test('overdue dues become one notification per person, only once a week',
        () async {
      final now = DateTime.now();
      await _expense(
        id: 'nt_old',
        payer: 'user_self',
        createdAt: now.subtract(const Duration(days: 10)),
        unpaidShares: {'nt_sheeda': 600},
      );
      await _expense(
        id: 'nt_new',
        payer: 'user_self',
        createdAt: now.subtract(const Duration(days: 1)),
        unpaidShares: {'nt_bilal': 300},
      );

      await ActivityFeed.refresh(now: now);
      var mine = await _mine();
      expect(mine.length, 1, reason: 'only the 10-day-old due is overdue');
      expect(mine.single.title, 'Sheeda still owes you Rs 600');
      expect(mine.single.contactId, 'nt_sheeda');
      expect(mine.single.isRead, isFalse);

      // Running again the same week adds nothing.
      await ActivityFeed.refresh(now: now);
      expect((await _mine()).length, 1);
    });

    test("a friend's group expense shows up with your share", () async {
      final db = await AppDatabase.instance.database;
      await db.insert(DbTables.groups, {
        'id': 'nt_group',
        'name': 'Hostel Gang',
        'created_at': DateTime.now().toIso8601String(),
        'cloud_synced': 1,
      });
      await _expense(
        id: 'nt_remote',
        payer: 'nt_bilal',
        groupId: 'nt_group',
        total: 1500,
        createdAt: DateTime.now().subtract(const Duration(hours: 2)),
        unpaidShares: {'user_self': 500, 'nt_sheeda': 500},
      );

      await ActivityFeed.refresh();
      final n = (await _mine()).singleWhere((n) => n.groupId == 'nt_group');
      expect(n.kind, NotificationKind.groupExpense);
      expect(n.title, 'New expense in Hostel Gang');
      expect(n.body, 'Bilal added Biryani for Rs 1,500. Your share is Rs 500.');
    });

    test('mark read and mark all read update the unread count', () async {
      await _expense(
        id: 'nt_old2',
        payer: 'user_self',
        createdAt: DateTime.now().subtract(const Duration(days: 9)),
        unpaidShares: {'nt_sheeda': 200, 'nt_bilal': 100},
      );
      await ActivityFeed.refresh();
      final mine = await _mine();
      expect(mine.length, 2);

      await NotificationStore.markRead(mine.first.id);
      expect((await _mine()).where((n) => !n.isRead).length, 1);

      await NotificationStore.markAllRead();
      expect((await _mine()).where((n) => !n.isRead), isEmpty);
    });

    test('dues summary lists who owes you, biggest first', () async {
      await _expense(
        id: 'nt_d1',
        payer: 'user_self',
        createdAt: DateTime.now(),
        unpaidShares: {'nt_sheeda': 900, 'nt_bilal': 250},
      );
      final dues = await ActivityFeed.duesSummary();
      final mine = dues.debtors.where((d) => d.contactId.startsWith('nt_')).toList();
      expect(mine.map((d) => d.name), ['Sheeda', 'Bilal']);
      expect(mine.first.amount, 900);
    });
  });
}

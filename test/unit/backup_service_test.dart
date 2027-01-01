import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dolo/core/backup/backup_service.dart';
import 'package:dolo/core/contacts/contact_merge.dart';
import 'package:dolo/core/database/app_database.dart';
import 'package:dolo/core/database/tables.dart';
import 'package:dolo/core/notifications/notification_store.dart';

import '../helpers/test_database.dart';

Future<void> _seed() async {
  final db = await AppDatabase.instance.database;
  final now = DateTime.now().toIso8601String();
  await db.insert(DbTables.contacts, {
    'id': 'c_sheeda', 'name': 'Sheeda', 'phone': '', 'raast_id': '',
    'avatar_initials': 'SH', 'avatar_color': '#12B76A', 'is_shadow': 1, 'created_at': now,
  });
  await db.insert(DbTables.expenses, {
    'id': 'e1', 'payer_id': 'user_self', 'title': 'Lunch', 'category': 'Food',
    'total_amount': 1200, 'split_mode': 'equal', 'payment_method': 'Cash',
    'is_settled': 0, 'is_trashed': 0, 'created_at': now,
  });
  await db.insert(DbTables.expenseSplits, {
    'id': 'e1_s', 'expense_id': 'e1', 'contact_id': 'c_sheeda', 'share_amount': 600, 'is_paid': 0,
  });
  await db.insert(DbTables.appSettings, {'key': 'supabase_user_id', 'value': 'secret-uid'},
      conflictAlgorithm: ConflictAlgorithm.replace);
}

void main() {
  setUpAll(() async {
    setUpTestDatabase();
    await databaseFactory.setDatabasesPath(
        Directory.systemTemp.createTempSync('dolo_backup_test').path);
  });

  setUp(() async {
    final db = await AppDatabase.instance.database;
    await db.delete(DbTables.expenseSplits);
    await db.delete(DbTables.expenses);
    await db.delete(DbTables.contacts, where: 'id != ?', whereArgs: ['user_self']);
  });

  test('back up, wipe, restore: everything comes back', () async {
    await _seed();
    final bytes = await BackupService.encrypt(await BackupService.collect(), 'hostel123');

    // The file is encrypted: the data isn't readable in it.
    final text = utf8.decode(bytes);
    expect(text, contains('"format":"dolo-backup"'));
    expect(text, isNot(contains('Sheeda')));
    expect(text, isNot(contains('secret-uid')));

    // Lose the phone's data.
    final db = await AppDatabase.instance.database;
    await db.delete(DbTables.expenseSplits);
    await db.delete(DbTables.expenses);
    await db.delete(DbTables.contacts, where: 'id != ?', whereArgs: ['user_self']);

    final backup = await BackupService.decrypt(bytes, 'hostel123');
    final s = BackupService.summarize(backup);
    expect((s.people, s.expenses), (1, 1));

    await BackupService.restore(backup);
    expect((await db.query(DbTables.contacts, where: 'id = ?', whereArgs: ['c_sheeda'])).single['name'],
        'Sheeda');
    expect((await db.query(DbTables.expenses)).single['total_amount'], 1200);
    expect((await db.query(DbTables.expenseSplits)).single['share_amount'], 600);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('wrong password is refused with a clear message', () async {
    await _seed();
    final bytes = await BackupService.encrypt(await BackupService.collect(), 'right-pass');
    expect(
      () => BackupService.decrypt(bytes, 'wrong-pass'),
      throwsA(isA<BackupException>().having(
          (e) => e.message, 'message', 'Wrong password, or the file is damaged.')),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('a random file is not taken for a backup', () async {
    expect(
      () => BackupService.decrypt(utf8.encode('hello'), 'x'),
      throwsA(isA<BackupException>()),
    );
    expect(
      () => BackupService.restore({'app': 'other'}),
      throwsA(isA<BackupException>()),
    );
  });

  test('backup file name has the date', () {
    expect(BackupService.fileName(DateTime(2026, 12, 3)), 'dolo-backup-2026-12-03.dolo');
  });

  test('backup and restore round-trips contact_aliases and notifications', () async {
    await _seed();
    final db = await AppDatabase.instance.database;
    await ContactMerge.ensureAliasTable(db);
    await NotificationStore.ensureTable(db);
    await db.insert(ContactMerge.aliasTable, {
      'from_id': 'c_old_shadow',
      'to_id': 'c_sheeda',
      'merged_at': DateTime.now().toIso8601String(),
    });
    await NotificationStore.add(
      dedupeKey: 'bk_test_1',
      kind: NotificationKind.overdue,
      title: 'Test reminder',
      body: 'Sheeda owes you',
    );

    final bytes = await BackupService.encrypt(await BackupService.collect(), 'pass123');

    // Mutate local state with stale alias & notification, then restore.
    await db.delete(ContactMerge.aliasTable);
    await db.delete(NotificationStore.table);
    await db.insert(ContactMerge.aliasTable, {
      'from_id': 'c_stale',
      'to_id': 'user_self',
      'merged_at': DateTime.now().toIso8601String(),
    });

    final decoded = await BackupService.decrypt(bytes, 'pass123');
    await BackupService.restore(decoded);

    final aliases = await db.query(ContactMerge.aliasTable);
    expect(aliases.map((r) => r['from_id']), ['c_old_shadow']);
    final notifs = await db.query(NotificationStore.table);
    expect(notifs.map((r) => r['dedupe_key']), ['bk_test_1']);
  }, timeout: const Timeout(Duration(minutes: 2)));

  test('decrypt rejects excessive KDF iterations or unsupported cipher', () async {
    final excessive = utf8.encode(jsonEncode({
      'format': BackupService.format,
      'version': BackupService.version,
      'kdf': {'name': 'pbkdf2-sha256', 'iterations': 99999999, 'salt': base64Encode(List.filled(24, 1))},
      'cipher': 'aes-256-gcm',
      'nonce': base64Encode(List.filled(12, 1)),
      'mac': base64Encode(List.filled(16, 1)),
      'data': base64Encode([1, 2, 3]),
    }));
    await expectLater(
      BackupService.decrypt(excessive, 'pw'),
      throwsA(isA<BackupException>()),
    );

    await _seed();
    final validBytes =
        await BackupService.encrypt(await BackupService.collect(), 'pw');
    final tampered =
        jsonDecode(utf8.decode(validBytes)) as Map<String, dynamic>;
    tampered['cipher'] = 'none';
    final badCipher = utf8.encode(jsonEncode(tampered));
    await expectLater(
      BackupService.decrypt(badCipher, 'pw'),
      throwsA(isA<BackupException>()),
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}

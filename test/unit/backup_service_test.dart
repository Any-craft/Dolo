import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dolo/core/backup/backup_service.dart';
import 'package:dolo/core/database/app_database.dart';
import 'package:dolo/core/database/tables.dart';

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
}

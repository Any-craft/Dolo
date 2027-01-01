import 'dart:io';

import 'package:flutter/foundation.dart' show kIsWeb;
import '../../../core/database/app_database.dart';
import '../../../core/database/tables.dart';

/// Handles auto-purge of soft-deleted (trashed) expenses and their receipt files.
/// Purges records that have been trashed for more than [purgeDaysThreshold] days.
class RetentionService {
  final AppDatabase _dbProvider = AppDatabase.instance;

  static const int purgeDaysThreshold = 30;

  /// Purges soft-deleted records and associated receipt image files older than
  /// [purgeDaysThreshold] days. Uses correct schema columns: `is_trashed` / `trashed_at`.
  Future<void> runAutoPurgeTask() async {
    final db = await _dbProvider.database;
    final cutoffDate = DateTime.now()
        .subtract(const Duration(days: purgeDaysThreshold))
        .toIso8601String();

    // Fetch receipt paths before deletion so we can clean up local files
    final expiredItems = await db.query(
      DbTables.expenses,
      columns: ['receipt_image_path'],
      where: 'is_trashed = 1 AND trashed_at <= ?',
      whereArgs: [cutoffDate],
    );

    // Delete local receipt image files
    for (final item in expiredItems) {
      final path = item['receipt_image_path'] as String?;
      await _deleteFile(path);
    }

    // Permanently delete splits and trashed expenses from SQLite (explicit
    // split delete cleans up any orphan rows created before FK enforcement).
    await db.transaction((txn) async {
      await txn.rawDelete('''
        DELETE FROM "${DbTables.expenseSplits}" WHERE expense_id IN (
          SELECT id FROM "${DbTables.expenses}"
          WHERE is_trashed = 1 AND trashed_at <= ?
        )
      ''', [cutoffDate]);
      await txn.delete(
        DbTables.expenses,
        where: 'is_trashed = 1 AND trashed_at <= ?',
        whereArgs: [cutoffDate],
      );
    });
  }

  /// Runs every clean-up the Storage settings ask for. Called once each time
  /// the app opens. Never throws.
  ///
  /// - Trash older than 30 days is deleted for good.
  /// - Receipt photos older than the "Delete receipt images after" setting
  ///   are removed (the expense itself stays).
  /// - Settled expenses older than the "Delete expense records after"
  ///   setting are deleted. Default is never.
  Future<void> runScheduledCleanup({DateTime? now}) async {
    final at = now ?? DateTime.now();
    try {
      await runAutoPurgeTask();
    } catch (_) {}
    try {
      final db = await _dbProvider.database;
      final settings = {
        for (final r in await db.query(DbTables.appSettings,
            where: 'key IN (?, ?)',
            whereArgs: ['auto_purge_images_days', 'auto_purge_metadata_days']))
          r['key'] as String: r['value'] as String?,
      };

      final imageDays = int.tryParse(settings['auto_purge_images_days'] ?? '7');
      if (imageDays != null && imageDays > 0) {
        final cutoff = at.subtract(Duration(days: imageDays)).toIso8601String();
        final rows = await db.query(
          DbTables.expenses,
          columns: ['id', 'receipt_image_path'],
          where: 'receipt_image_path IS NOT NULL AND created_at <= ?',
          whereArgs: [cutoff],
        );
        for (final r in rows) {
          await _deleteFile(r['receipt_image_path'] as String?);
        }
        if (rows.isNotEmpty) {
          await db.update(
            DbTables.expenses,
            {'receipt_image_path': null},
            where: 'receipt_image_path IS NOT NULL AND created_at <= ?',
            whereArgs: [cutoff],
          );
        }
        final shots = await db.query(
          DbTables.settlements,
          columns: ['screenshot_path'],
          where: 'screenshot_path IS NOT NULL AND settled_at <= ?',
          whereArgs: [cutoff],
        );
        for (final r in shots) {
          await _deleteFile(r['screenshot_path'] as String?);
        }
        if (shots.isNotEmpty) {
          await db.update(
            DbTables.settlements,
            {'screenshot_path': null},
            where: 'screenshot_path IS NOT NULL AND settled_at <= ?',
            whereArgs: [cutoff],
          );
        }
      }

      final recordDays = int.tryParse(settings['auto_purge_metadata_days'] ?? 'never');
      if (recordDays != null && recordDays > 0) {
        final cutoff = at.subtract(Duration(days: recordDays)).toIso8601String();
        await db.transaction((txn) async {
          await txn.rawDelete('''
            DELETE FROM "${DbTables.expenseSplits}" WHERE expense_id IN (
              SELECT id FROM "${DbTables.expenses}"
              WHERE is_settled = 1 AND settled_at IS NOT NULL AND settled_at <= ?
            )
          ''', [cutoff]);
          await txn.delete(
            DbTables.expenses,
            where: 'is_settled = 1 AND settled_at IS NOT NULL AND settled_at <= ?',
            whereArgs: [cutoff],
          );
        });
      }
    } catch (_) {
      // Clean-up is best effort; try again next launch.
    }
  }

  static Future<void> _deleteFile(String? path) async {
    if (kIsWeb || path == null || path.isEmpty) return;
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  /// Soft-delete (trash) a single expense by [expenseId].
  Future<void> trashExpense(String expenseId) async {
    final db = await _dbProvider.database;
    final now = DateTime.now().toIso8601String();
    await db.update(
      DbTables.expenses,
      {'is_trashed': 1, 'trashed_at': now},
      where: 'id = ?',
      whereArgs: [expenseId],
    );
  }

  /// Restore a trashed expense back to active state.
  Future<void> restoreExpense(String expenseId) async {
    final db = await _dbProvider.database;
    await db.update(
      DbTables.expenses,
      {'is_trashed': 0, 'trashed_at': null},
      where: 'id = ?',
      whereArgs: [expenseId],
    );
  }
}

import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../database/tables.dart';

/// Merging an offline ("shadow") friend into their real Dolo account
/// (PRD Module 18).
///
/// Example: you added "Sheeda" before she had Dolo, then she joined your
/// group with the invite code and now appears twice. Merging moves all of
/// offline-Sheeda's expenses, splits, settlements and memberships onto
/// real Sheeda and removes the duplicate. An alias is kept so anything that
/// still mentions the old id (late sync events, the cloud member list) is
/// mapped to the real one.
class ContactMerge {
  ContactMerge._();

  static const String aliasTable = 'contact_aliases';

  static Future<void> ensureAliasTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $aliasTable (
        from_id TEXT PRIMARY KEY,
        to_id TEXT NOT NULL,
        merged_at TEXT NOT NULL
      )
    ''');
  }

  /// The id [id] was merged into (following transitive chains), or [id] itself.
  static Future<String> resolve(DatabaseExecutor db, String id) async {
    await ensureAliasTable(db);
    var current = id;
    final visited = <String>{current};
    for (var hop = 0; hop < 32; hop++) {
      final rows = await db.query(aliasTable,
          columns: ['to_id'],
          where: 'from_id = ?',
          whereArgs: [current],
          limit: 1);
      if (rows.isEmpty) return current;
      final next = rows.first['to_id'] as String;
      if (!visited.add(next)) return current;
      current = next;
    }
    return current;
  }

  /// Ids that were merged away (so they are not re-added).
  static Future<Set<String>> mergedIds(DatabaseExecutor db) async {
    await ensureAliasTable(db);
    return {
      for (final r in await db.query(aliasTable, columns: ['from_id'])) r['from_id'] as String,
    };
  }

  /// Shared groups [contactId] is a member of (to tell other phones).
  static Future<List<String>> sharedGroupsOf(DatabaseExecutor db, String contactId) async {
    final rows = await db.rawQuery('''
      SELECT gm.group_id FROM "${DbTables.groupMembers}" gm
      JOIN "${DbTables.groups}" g ON g.id = gm.group_id
      WHERE gm.contact_id = ? AND g.cloud_synced = 1
    ''', [contactId]);
    return [for (final r in rows) r['group_id'] as String];
  }

  /// Moves everything from [from] onto [to] inside [txn]. Safe to call
  /// twice: a second call finds nothing left to move.
  static Future<void> mergeLocal(
    DatabaseExecutor txn, {
    required String from,
    required String to,
  }) async {
    if (from == 'user_self') return;
    await ensureAliasTable(txn);
    // Resolve transitive alias chains (e.g., delayed A->B after B->C).
    final target = await resolve(txn, to);
    if (from == target) return;
    const e = '"${DbTables.expenses}"';
    const s = '"${DbTables.expenseSplits}"';

    // 1. Who paid.
    await txn.rawUpdate('UPDATE $e SET payer_id = ? WHERE payer_id = ?', [target, from]);

    // 2. Splits. Where both had a share of the same expense:
    //    - If both have the same paid state, combine them into one split.
    //    - If one is paid and the other is unpaid, keep both split rows on
    //      [target] so the paid portion is preserved and never re-counted as
    //      unpaid dues.
    final both = await txn.rawQuery('''
      SELECT a.id AS from_split, b.id AS to_split,
             a.share_amount AS a_amt, b.share_amount AS b_amt,
             a.is_paid AS a_paid, b.is_paid AS b_paid
      FROM $s a JOIN $s b ON a.expense_id = b.expense_id
      WHERE a.contact_id = ? AND b.contact_id = ?
    ''', [from, target]);
    final handledFromSplits = <String>{};
    final accumulatedToAmount = <String, int>{};
    for (final r in both) {
      final fromSplit = r['from_split'] as String;
      if (handledFromSplits.contains(fromSplit)) continue;
      final aPaid = (r['a_paid'] as num? ?? 0) == 1;
      final bPaid = (r['b_paid'] as num? ?? 0) == 1;
      if (aPaid != bPaid) continue;
      handledFromSplits.add(fromSplit);
      final toSplit = r['to_split'] as String;
      final baseAmt =
          accumulatedToAmount[toSplit] ?? (r['b_amt'] as num).toInt();
      final combinedAmt = baseAmt + (r['a_amt'] as num).toInt();
      accumulatedToAmount[toSplit] = combinedAmt;
      await txn.update(
        DbTables.expenseSplits,
        {
          'share_amount': combinedAmt,
          'is_paid': aPaid ? 1 : 0,
        },
        where: 'id = ?',
        whereArgs: [toSplit],
      );
      await txn.delete(DbTables.expenseSplits, where: 'id = ?', whereArgs: [fromSplit]);
    }
    await txn.rawUpdate('UPDATE $s SET contact_id = ? WHERE contact_id = ?', [target, from]);
    // A payer's own share is never owed to themselves.
    await txn.rawUpdate('''
      UPDATE $s SET is_paid = 1
      WHERE contact_id = ? AND expense_id IN (SELECT id FROM $e WHERE payer_id = ?)
    ''', [target, target]);

    // 3. Group memberships (drop the duplicate where both are members).
    await txn.rawDelete('''
      DELETE FROM "${DbTables.groupMembers}"
      WHERE contact_id = ? AND group_id IN (
        SELECT group_id FROM "${DbTables.groupMembers}" WHERE contact_id = ?
      )
    ''', [from, target]);
    await txn.rawUpdate(
        'UPDATE "${DbTables.groupMembers}" SET contact_id = ? WHERE contact_id = ?', [target, from]);

    // 4. Settlements.
    await txn.rawUpdate(
        'UPDATE "${DbTables.settlements}" SET payer_id = ? WHERE payer_id = ?', [target, from]);
    await txn.rawUpdate(
        'UPDATE "${DbTables.settlements}" SET payee_id = ? WHERE payee_id = ?', [target, from]);

    // 5. Keep the offline contact's phone / Raast ID if the real one has none.
    final old = await txn.query(DbTables.contacts,
        where: 'id = ?', whereArgs: [from], limit: 1);
    if (old.isNotEmpty) {
      for (final col in ['phone', 'raast_id']) {
        final v = (old.first[col] as String?)?.trim() ?? '';
        if (v.isEmpty) continue;
        await txn.rawUpdate(
          'UPDATE "${DbTables.contacts}" SET $col = ? '
          "WHERE id = ? AND ($col IS NULL OR $col = '')",
          [v, target],
        );
      }
    }

    // 6. Inbox items about them (table may not exist yet).
    try {
      await txn.rawUpdate(
          'UPDATE notifications SET contact_id = ? WHERE contact_id = ?', [target, from]);
    } catch (_) {}

    // 7. Remove the duplicate and remember where it went. Earlier aliases
    //    that pointed at [from] now point at [target].
    await txn.delete(DbTables.contacts, where: 'id = ?', whereArgs: [from]);
    await txn.rawUpdate('UPDATE $aliasTable SET to_id = ? WHERE to_id = ?', [target, from]);
    await txn.insert(
      aliasTable,
      {'from_id': from, 'to_id': target, 'merged_at': DateTime.now().toIso8601String()},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Merges on this phone. Returns the shared groups that other phones
  /// should be told about.
  static Future<List<String>> merge({required String from, required String to}) async {
    final db = await AppDatabase.instance.database;
    final groups = await sharedGroupsOf(db, from);
    await db.transaction((txn) => mergeLocal(txn, from: from, to: to));
    return groups;
  }
}

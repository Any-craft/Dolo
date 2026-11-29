import '../database/app_database.dart';
import '../database/tables.dart';
import '../utils/money.dart';
import 'notification_store.dart';

/// One person who owes you money.
class Debtor {
  const Debtor({required this.contactId, required this.name, required this.amount});
  final String contactId;
  final String name;
  final int amount;
}

/// Everything others owe you right now, biggest first.
class DuesSummary {
  const DuesSummary(this.debtors);
  final List<Debtor> debtors;

  int get total => debtors.fold(0, (sum, d) => sum + d.amount);
  bool get isEmpty => total <= 0;
}

/// Builds inbox notifications from data already on the phone. It only
/// reads the expense tables; it never writes to them.
class ActivityFeed {
  ActivityFeed._();

  static const String _self = 'user_self';
  static const Duration overdueAfter = Duration(days: 7);
  static const Duration lookBack = Duration(days: 14);

  static String _q(String t) => '"$t"';

  /// Adds any new notifications. Returns how many were new.
  static Future<int> refresh({DateTime? now}) async {
    final at = now ?? DateTime.now();
    var added = 0;
    try {
      added += await _groupExpensesFromFriends(at);
      added += await _overdueDues(at);
      await NotificationStore.pruneRead();
    } catch (_) {
      // Never block the app on the inbox.
    }
    return added;
  }

  /// Expenses someone else paid in one of your groups (arrive through sync).
  static Future<int> _groupExpensesFromFriends(DateTime now) async {
    final db = await AppDatabase.instance.database;
    final since = now.subtract(lookBack).toIso8601String();
    final rows = await db.rawQuery('''
      SELECT e.id, e.title, e.total_amount, e.group_id, e.created_at,
             g.name AS group_name, c.name AS payer_name,
             COALESCE((SELECT es.share_amount FROM ${_q(DbTables.expenseSplits)} es
                       WHERE es.expense_id = e.id AND es.contact_id = ?), 0) AS my_share
      FROM ${_q(DbTables.expenses)} e
      LEFT JOIN ${_q(DbTables.groups)} g ON g.id = e.group_id
      LEFT JOIN ${_q(DbTables.contacts)} c ON c.id = e.payer_id
      WHERE e.group_id IS NOT NULL
        AND e.payer_id != ?
        AND e.is_trashed = 0
        AND e.created_at >= ?
    ''', [_self, _self, since]);

    var added = 0;
    for (final r in rows) {
      final payer = _displayName(r['payer_name'] as String?, fallback: 'Someone');
      final group = (r['group_name'] as String?) ?? 'your group';
      final total = (r['total_amount'] as num?)?.toInt() ?? 0;
      final share = (r['my_share'] as num?)?.toInt() ?? 0;
      final title = (r['title'] as String?)?.trim();
      final isNew = await NotificationStore.add(
        dedupeKey: 'group_expense:${r['id']}',
        kind: NotificationKind.groupExpense,
        title: 'New expense in $group',
        body: '$payer added ${title == null || title.isEmpty ? 'an expense' : title}'
            ' for ${formatRs(total)}.'
            '${share > 0 ? ' Your share is ${formatRs(share)}.' : ''}',
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? ''),
        groupId: r['group_id'] as String?,
      );
      if (isNew) added++;
    }
    return added;
  }

  /// People who have owed you for over a week. At most one per person per
  /// week, so the inbox doesn't fill up with repeats.
  static Future<int> _overdueDues(DateTime now) async {
    final db = await AppDatabase.instance.database;
    final cutoff = now.subtract(overdueAfter).toIso8601String();
    final rows = await db.rawQuery('''
      SELECT es.contact_id, c.name, SUM(es.share_amount) AS total,
             MIN(e.created_at) AS oldest
      FROM ${_q(DbTables.expenseSplits)} es
      JOIN ${_q(DbTables.expenses)} e ON e.id = es.expense_id
      LEFT JOIN ${_q(DbTables.contacts)} c ON c.id = es.contact_id
      WHERE e.payer_id = ?
        AND es.contact_id != ?
        AND es.is_paid = 0
        AND e.is_trashed = 0
        AND e.created_at < ?
      GROUP BY es.contact_id
      HAVING total > 0
    ''', [_self, _self, cutoff]);

    final week = _weekKey(now);
    var added = 0;
    for (final r in rows) {
      final contactId = r['contact_id'] as String;
      final name = _displayName(r['name'] as String?, fallback: 'A friend');
      final total = (r['total'] as num?)?.toInt() ?? 0;
      final oldest = DateTime.tryParse(r['oldest'] as String? ?? '');
      final days = oldest == null ? 7 : now.difference(oldest).inDays;
      final isNew = await NotificationStore.add(
        dedupeKey: 'overdue:$contactId:$week',
        kind: NotificationKind.overdue,
        title: '$name still owes you ${formatRs(total)}',
        body: 'Pending for $days days. Send a friendly reminder on WhatsApp.',
        contactId: contactId,
        contactName: name,
      );
      if (isNew) added++;
    }
    return added;
  }

  /// What others owe you, per person, biggest first. Used for reminders.
  static Future<DuesSummary> duesSummary() async {
    try {
      final db = await AppDatabase.instance.database;
      final rows = await db.rawQuery('''
        SELECT es.contact_id, c.name, SUM(es.share_amount) AS total
        FROM ${_q(DbTables.expenseSplits)} es
        JOIN ${_q(DbTables.expenses)} e ON e.id = es.expense_id
        LEFT JOIN ${_q(DbTables.contacts)} c ON c.id = es.contact_id
        WHERE e.payer_id = ?
          AND es.contact_id != ?
          AND es.is_paid = 0
          AND e.is_trashed = 0
        GROUP BY es.contact_id
        HAVING total > 0
        ORDER BY total DESC
      ''', [_self, _self]);
      return DuesSummary([
        for (final r in rows)
          Debtor(
            contactId: r['contact_id'] as String,
            name: _displayName(r['name'] as String?, fallback: 'A friend'),
            amount: (r['total'] as num?)?.toInt() ?? 0,
          ),
      ]);
    } catch (_) {
      return const DuesSummary([]);
    }
  }

  static String _displayName(String? name, {required String fallback}) {
    final n = name?.trim() ?? '';
    if (n.isEmpty || n == 'Group member') return fallback;
    return n;
  }

  /// "2026-W48": same value for every day of an ISO-ish week.
  static String _weekKey(DateTime d) {
    final monday = DateTime(d.year, d.month, d.day).subtract(Duration(days: d.weekday - 1));
    final firstMonday = DateTime(monday.year, 1, 1);
    final week = (monday.difference(firstMonday).inDays ~/ 7) + 1;
    return '${monday.year}-W$week';
  }
}

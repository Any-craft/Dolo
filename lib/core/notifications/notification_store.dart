import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';

/// What a notification is about, so the inbox can pick an icon and a screen.
enum NotificationKind {
  /// A friend added an expense in one of your groups.
  groupExpense('group_expense'),

  /// Someone has owed you money for over a week.
  overdue('overdue');

  const NotificationKind(this.id);
  final String id;

  static NotificationKind fromId(String? id) => NotificationKind.values
      .firstWhere((k) => k.id == id, orElse: () => NotificationKind.overdue);
}

class AppNotification {
  const AppNotification({
    required this.id,
    required this.kind,
    required this.title,
    required this.body,
    required this.createdAt,
    this.contactId,
    this.contactName,
    this.groupId,
    this.readAt,
  });

  final int id;
  final NotificationKind kind;
  final String title;
  final String body;
  final DateTime createdAt;

  /// Open this person's khata when tapped.
  final String? contactId;
  final String? contactName;

  /// Or open this group.
  final String? groupId;
  final DateTime? readAt;

  bool get isRead => readAt != null;

  factory AppNotification.fromRow(Map<String, Object?> r) => AppNotification(
        id: r['id'] as int,
        kind: NotificationKind.fromId(r['kind'] as String?),
        title: r['title'] as String? ?? '',
        body: r['body'] as String? ?? '',
        createdAt: DateTime.tryParse(r['created_at'] as String? ?? '') ??
            DateTime.now(),
        contactId: r['contact_id'] as String?,
        contactName: r['contact_name'] as String?,
        groupId: r['group_id'] as String?,
        readAt: DateTime.tryParse(r['read_at'] as String? ?? ''),
      );
}

/// The in-app inbox, stored on the phone in its own `notifications` table.
///
/// The table is created on first use (CREATE TABLE IF NOT EXISTS), so it
/// needs no change to the app's database migrations.
class NotificationStore {
  NotificationStore._();

  static const String table = 'notifications';

  static Future<Database> _db() async {
    final db = await AppDatabase.instance.database;
    await ensureTable(db);
    return db;
  }

  static Future<void> ensureTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $table (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        dedupe_key TEXT NOT NULL UNIQUE,
        kind TEXT NOT NULL,
        title TEXT NOT NULL,
        body TEXT NOT NULL,
        contact_id TEXT,
        contact_name TEXT,
        group_id TEXT,
        created_at TEXT NOT NULL,
        read_at TEXT
      )
    ''');
  }

  /// Adds a notification unless one with the same [dedupeKey] exists.
  /// Returns true if it was new.
  static Future<bool> add({
    required String dedupeKey,
    required NotificationKind kind,
    required String title,
    required String body,
    DateTime? createdAt,
    String? contactId,
    String? contactName,
    String? groupId,
  }) async {
    final db = await _db();
    final id = await db.insert(
      table,
      {
        'dedupe_key': dedupeKey,
        'kind': kind.id,
        'title': title,
        'body': body,
        'contact_id': contactId,
        'contact_name': contactName,
        'group_id': groupId,
        'created_at': (createdAt ?? DateTime.now()).toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
    return id != 0;
  }

  static Future<List<AppNotification>> list({int limit = 100}) async {
    final db = await _db();
    final rows = await db.query(
      table,
      orderBy: 'created_at DESC, id DESC',
      limit: limit,
    );
    return rows.map(AppNotification.fromRow).toList();
  }

  static Future<int> unreadCount() async {
    final db = await _db();
    final rows =
        await db.rawQuery('SELECT COUNT(*) AS c FROM $table WHERE read_at IS NULL');
    return (rows.first['c'] as int?) ?? 0;
  }

  static Future<void> markRead(int id) async {
    final db = await _db();
    await db.update(
      table,
      {'read_at': DateTime.now().toIso8601String()},
      where: 'id = ? AND read_at IS NULL',
      whereArgs: [id],
    );
  }

  static Future<void> markAllRead() async {
    final db = await _db();
    await db.update(
      table,
      {'read_at': DateTime.now().toIso8601String()},
      where: 'read_at IS NULL',
    );
  }

  /// Deletes read notifications older than [keep]. Unread ones are kept.
  static Future<void> pruneRead({Duration keep = const Duration(days: 30)}) async {
    final db = await _db();
    final cutoff = DateTime.now().subtract(keep).toIso8601String();
    await db.delete(
      table,
      where: 'read_at IS NOT NULL AND created_at < ?',
      whereArgs: [cutoff],
    );
  }
}

import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/tables.dart';

/// A friend in your khata, with what you owe each other across everything.
class Person {
  const Person({
    required this.id,
    required this.name,
    required this.initials,
    this.phone,
    this.isShadow = true,
    this.balance = 0,
  });

  final String id;
  final String name;
  final String initials;
  final String? phone;

  /// Not on Dolo yet (an "offline contact", PRD Module 18).
  final bool isShadow;

  /// Positive: they owe you. Negative: you owe them. Whole rupees.
  final int balance;
}

/// Contacts on this phone. Everyone you lend to, borrow from or split with.
class PeopleRepository {
  PeopleRepository._();

  static const String self = 'user_self';

  /// Avatar colours, picked by name so a person keeps theirs.
  static const List<String> _palette = [
    '#12B76A', '#818CF8', '#F43F5E', '#F59E0B', '#38BDF8', '#A855F7',
  ];

  static String initialsFor(String name) {
    final parts =
        name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) {
      final w = parts.first;
      return w.substring(0, w.length >= 2 ? 2 : 1).toUpperCase();
    }
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }

  static String colorFor(String name) =>
      _palette[name.trim().toLowerCase().hashCode.abs() % _palette.length];

  /// Everyone except you, with their balance, people with open balances
  /// first, then by name.
  static Future<List<Person>> list() async {
    final db = await AppDatabase.instance.database;
    final rows = await db.rawQuery('''
      SELECT c.id, c.name, c.phone, c.avatar_initials, c.is_shadow,
        COALESCE((
          SELECT SUM(es.share_amount)
          FROM "${DbTables.expenseSplits}" es
          JOIN "${DbTables.expenses}" e ON e.id = es.expense_id
          WHERE e.payer_id = ? AND es.contact_id = c.id
            AND es.is_paid = 0 AND e.is_trashed = 0
        ), 0) -
        COALESCE((
          SELECT SUM(es.share_amount)
          FROM "${DbTables.expenseSplits}" es
          JOIN "${DbTables.expenses}" e ON e.id = es.expense_id
          WHERE e.payer_id = c.id AND es.contact_id = ?
            AND es.is_paid = 0 AND e.is_trashed = 0
        ), 0) AS balance
      FROM "${DbTables.contacts}" c
      WHERE c.id != ?
      ORDER BY (balance != 0) DESC, c.name COLLATE NOCASE
    ''', [self, self, self]);

    return [
      for (final r in rows)
        Person(
          id: r['id'] as String,
          name: _clean(r['name'] as String?),
          initials: (r['avatar_initials'] as String?)?.trim().isNotEmpty == true
              ? r['avatar_initials'] as String
              : initialsFor(_clean(r['name'] as String?)),
          phone: (r['phone'] as String?)?.trim().isEmpty == true
              ? null
              : r['phone'] as String?,
          isShadow: (r['is_shadow'] as num? ?? 1) == 1,
          balance: (r['balance'] as num?)?.toInt() ?? 0,
        ),
    ];
  }

  /// Adds a friend. Phone is optional. Returns the new person.
  static Future<Person> add({required String name, String? phone}) async {
    final clean = name.trim();
    if (clean.isEmpty) throw ArgumentError('Name is required');
    final db = await AppDatabase.instance.database;
    final id = 'c_${const Uuid().v4()}';
    final initials = initialsFor(clean);
    await db.insert(
      DbTables.contacts,
      {
        'id': id,
        'name': clean,
        'phone': phone?.trim() ?? '',
        'raast_id': '',
        'avatar_initials': initials,
        'avatar_color': colorFor(clean),
        'is_shadow': 1,
        'created_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.abort,
    );
    return Person(
      id: id,
      name: clean,
      initials: initials,
      phone: phone?.trim().isEmpty == true ? null : phone?.trim(),
    );
  }

  /// Makes sure a contact row exists for [id] (used before saving money
  /// against them). Does nothing if it is already there.
  static Future<void> ensure(
    DatabaseExecutor db, {
    required String id,
    required String name,
    String? phone,
  }) async {
    if (id == self) return;
    await db.insert(
      DbTables.contacts,
      {
        'id': id,
        'name': name.trim().isEmpty ? 'Friend' : name.trim(),
        'phone': phone ?? '',
        'raast_id': '',
        'avatar_initials': initialsFor(name),
        'avatar_color': colorFor(name),
        'is_shadow': 1,
        'created_at': DateTime.now().toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  static String _clean(String? name) {
    final n = name?.trim() ?? '';
    return (n.isEmpty || n == 'Group member') ? 'Friend' : n;
  }
}

import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:dolo/core/database/app_database.dart';
import 'package:dolo/core/database/tables.dart';
import 'package:dolo/core/models/expense_model.dart';
import 'package:dolo/features/expense/presentation/providers/add_expense_provider.dart';
import 'package:dolo/features/people/data/people_repository.dart';
import 'package:dolo/features/retention/data/retention_service.dart';
import 'package:dolo/features/settlement/presentation/providers/settle_up_provider.dart';

import '../helpers/test_database.dart';

const _sheeda = Person(id: 'c_sheeda', name: 'Sheeda', initials: 'SH');

ExpenseTarget _group() => ExpenseTarget.group(
      id: 'g_hostel',
      name: 'Hostel',
      members: const [
        Participant(id: 'c_sheeda', name: 'Sheeda', initials: 'SH'),
        Participant(id: 'c_bilal', name: 'Bilal', initials: 'BI'),
      ],
    );

void main() {
  group('computeSplit', () {
    test('needs a target and an amount', () {
      expect(computeSplit(const AddExpenseState()).problem,
          'Choose who this expense is with');
      final s = AddExpenseState(target: ExpenseTarget.person(_sheeda));
      expect(computeSplit(s).problem, 'Enter an amount');
    });

    test('equal: leaving someone out splits between the rest', () {
      final s = AddExpenseState(
        target: _group(),
        totalAmount: 1000,
        excluded: const {'c_bilal'},
      );
      expect(computeSplit(s).shares, {'user_self': 500, 'c_sheeda': 500});
    });

    test('equal: odd rupee goes to the payer', () {
      final s = AddExpenseState(
          target: _group(), totalAmount: 1000, payerId: 'c_sheeda');
      final shares = computeSplit(s).shares;
      expect(shares['c_sheeda'], 334);
      expect(shares.values.reduce((a, b) => a + b), 1000);
    });

    test('percent must add up to 100', () {
      final s = AddExpenseState(
        target: _group(),
        totalAmount: 1000,
        splitMode: SplitMode.percent,
        percent: const {'user_self': 50, 'c_sheeda': 40},
      );
      expect(computeSplit(s).problem, 'Percentages add up to 90%, not 100%');

      final ok = s.copyWith(percent: {'user_self': 50, 'c_sheeda': 30, 'c_bilal': 20});
      expect(computeSplit(ok).shares, {'user_self': 500, 'c_sheeda': 300, 'c_bilal': 200});
    });

    test('tally: each item is split between who had it', () {
      final s = AddExpenseState(
        target: _group(),
        splitMode: SplitMode.itemized,
        items: const [
          TallyItem(key: 'a', title: 'Biryani', price: 350, memberIds: {'c_sheeda'}),
          TallyItem(key: 'b', title: 'Chai', price: 80, memberIds: {'user_self', 'c_bilal'}),
        ],
      );
      expect(s.effectiveTotal, 430);
      expect(computeSplit(s).shares, {'c_sheeda': 350, 'user_self': 40, 'c_bilal': 40});
    });

    test('rejects a split where nobody owes the payer anything', () {
      final s = AddExpenseState(
        target: ExpenseTarget.person(_sheeda),
        totalAmount: 500,
        excluded: const {'c_sheeda'},
      );
      expect(computeSplit(s).problem, startsWith('Nobody owes anything'));
    });

    test('personal expense assigns 100% to you and needs an amount', () {
      final empty = AddExpenseState(target: ExpenseTarget.personal());
      expect(computeSplit(empty).problem, 'Enter an amount');
      final ok = empty.copyWith(totalAmount: 450);
      expect(computeSplit(ok).isValid, isTrue);
      expect(computeSplit(ok).shares, {'user_self': 450});
    });
  });

  group('with the database', () {
    setUpAll(() async {
      setUpTestDatabase();
      // Own database folder: test files run in parallel.
      await databaseFactory.setDatabasesPath(
          Directory.systemTemp.createTempSync('dolo_money_flows').path);
    });

    setUp(() async {
      final db = await AppDatabase.instance.database;
      await db.delete(DbTables.expenseSplits);
      await db.delete(DbTables.expenses);
      await db.delete(DbTables.contacts, where: 'id != ?', whereArgs: ['user_self']);
    });

    test('adding a friend stores a real contact row', () async {
      final p = await PeopleRepository.add(name: 'Sheeda Khan', phone: '0300 1234567');
      expect(p.initials, 'SK');
      final list = await PeopleRepository.list();
      expect(list.single.name, 'Sheeda Khan');
      expect(list.single.balance, 0);
    });

    test('saving a 1-on-1 expense creates the expense and unpaid split',
        () async {
      final friend = await PeopleRepository.add(name: 'Sheeda');
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sub = container.listen(addExpenseProvider, (_, __) {});
      addTearDown(sub.close);

      final n = container.read(addExpenseProvider.notifier)
        ..setTarget(ExpenseTarget.person(friend))
        ..setTotalAmount(1200)
        ..setTitle('Lunch');
      expect(await n.saveExpense(), isNull);

      final db = await AppDatabase.instance.database;
      final e = (await db.query(DbTables.expenses)).single;
      expect(e['group_id'], isNull, reason: 'private khata, never synced');
      expect(e['payer_id'], 'user_self');
      expect(e['total_amount'], 1200);

      final splits = await db.query(DbTables.expenseSplits, orderBy: 'contact_id');
      expect({for (final s in splits) s['contact_id']: (s['share_amount'], s['is_paid'])}, {
        friend.id: (600, 0),
        'user_self': (600, 1),
      });

      // Sheeda now owes you Rs 600.
      expect((await PeopleRepository.list()).single.balance, 600);
    });

    test('when a friend paid, you owe them', () async {
      final friend = await PeopleRepository.add(name: 'Bilal');
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sub = container.listen(addExpenseProvider, (_, __) {});
      addTearDown(sub.close);

      final n = container.read(addExpenseProvider.notifier)
        ..setTarget(ExpenseTarget.person(friend))
        ..setPayer(friend.id)
        ..setTotalAmount(900);
      expect(await n.saveExpense(), isNull);
      expect((await PeopleRepository.list()).single.balance, -450);
    });

    test('scheduled clean-up removes old settled records only when asked',
        () async {
      final db = await AppDatabase.instance.database;
      final old = DateTime.now().subtract(const Duration(days: 40)).toIso8601String();
      await db.insert(DbTables.expenses, {
        'id': 'e_old', 'payer_id': 'user_self', 'title': 'Old', 'category': 'Food',
        'total_amount': 100, 'split_mode': 'equal', 'payment_method': 'Cash',
        'is_settled': 1, 'settled_at': old, 'is_trashed': 0, 'created_at': old,
      });

      // Default "never": kept.
      await RetentionService().runScheduledCleanup();
      expect(await db.query(DbTables.expenses), isNotEmpty);

      await db.insert(DbTables.appSettings,
          {'key': 'auto_purge_metadata_days', 'value': '30'},
          conflictAlgorithm: ConflictAlgorithm.replace);
      await RetentionService().runScheduledCleanup();
      expect(await db.query(DbTables.expenses), isEmpty);

      await db.delete(DbTables.appSettings,
          where: 'key = ?', whereArgs: ['auto_purge_metadata_days']);
    });

    test('saving a personal expense stores settled self split with no debt',
        () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final sub = container.listen(addExpenseProvider, (_, __) {});
      addTearDown(sub.close);

      final n = container.read(addExpenseProvider.notifier)
        ..setTarget(ExpenseTarget.personal())
        ..setTotalAmount(750)
        ..setCategory('Fuel')
        ..setTitle('Bike petrol');
      expect(await n.saveExpense(), isNull);

      final db = await AppDatabase.instance.database;
      final e = (await db.query(DbTables.expenses)).single;
      expect(e['group_id'], isNull);
      expect(e['payer_id'], 'user_self');
      expect(e['is_settled'], 1);
      expect(e['settled_at'], isNotNull);

      final s = (await db.query(DbTables.expenseSplits)).single;
      expect(s['contact_id'], 'user_self');
      expect(s['share_amount'], 750);
      expect(s['is_paid'], 1);
    });

    test('settle-up returns empty bills when nothing is unpaid (no mock bills)',
        () async {
      final notifier = SettleUpNotifier('nobody', 'Nobody');
      addTearDown(notifier.dispose);
      await notifier.reload();
      expect(notifier.state.bills, isEmpty);
      expect(notifier.state.isLoading, isFalse);
      expect(notifier.state.loadError, isNull);
    });

    test('setReceiptPath(null) clears receiptPath on AddExpenseNotifier', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final n = container.read(addExpenseProvider.notifier);
      n.setReceiptPath('/tmp/r1.jpg');
      expect(container.read(addExpenseProvider).receiptPath, '/tmp/r1.jpg');
      n.setReceiptPath(null);
      expect(container.read(addExpenseProvider).receiptPath, isNull);
    });

    test('partial counter-debt offset preserves SUM(share_amount) == total_amount',
        () async {
      final friend = await PeopleRepository.add(name: 'Sheeda');
      final db = await AppDatabase.instance.database;
      final now = DateTime.now().toIso8601String();

      // You owe Sheeda Rs 400 (from an Rs 800 split).
      await db.insert(DbTables.expenses, {
        'id': 'exp_i_owe', 'payer_id': friend.id, 'title': 'Dinner',
        'category': 'Food', 'total_amount': 800, 'split_mode': 'equal',
        'payment_method': 'Cash', 'is_settled': 0, 'is_trashed': 0, 'created_at': now,
      });
      await db.insert(DbTables.expenseSplits, {
        'id': 's_friend_own', 'expense_id': 'exp_i_owe', 'contact_id': friend.id,
        'share_amount': 400, 'is_paid': 1,
      });
      await db.insert(DbTables.expenseSplits, {
        'id': 's_i_owe', 'expense_id': 'exp_i_owe', 'contact_id': 'user_self',
        'share_amount': 400, 'is_paid': 0,
      });

      // Sheeda owes you Rs 1,000 (counter-debt > what you owe -> partial offset of 400).
      await db.insert(DbTables.expenses, {
        'id': 'exp_peer_owes', 'payer_id': 'user_self', 'title': 'Books',
        'category': 'Printouts', 'total_amount': 1000, 'split_mode': 'exact',
        'payment_method': 'Cash', 'is_settled': 0, 'is_trashed': 0, 'created_at': now,
      });
      await db.insert(DbTables.expenseSplits, {
        'id': 's_peer_owes', 'expense_id': 'exp_peer_owes', 'contact_id': friend.id,
        'share_amount': 1000, 'is_paid': 0,
      });

      final notifier = SettleUpNotifier(friend.id, friend.name);
      addTearDown(notifier.dispose);
      await notifier.reload();
      expect(notifier.state.totalSelectedRs, 400);
      expect(notifier.state.counterDebtOffset, 400);
      expect(notifier.state.netPayableRs, 0);

      expect(await notifier.confirmSettlement(), isTrue);

      // Historical SUM(share_amount) must still equal expenses.total_amount (1000).
      final splits = await db.query(DbTables.expenseSplits,
          where: 'expense_id = ?', whereArgs: ['exp_peer_owes']);
      final totalShares =
          splits.fold<int>(0, (sum, r) => sum + (r['share_amount'] as int));
      expect(totalShares, 1000);

      // Remaining unpaid balance owed by Sheeda is 600.
      expect((await PeopleRepository.list()).single.balance, 600);
    });
  });
}

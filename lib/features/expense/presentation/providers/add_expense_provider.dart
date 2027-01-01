import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:uuid/uuid.dart';
import '../../../../core/algorithms/split_calculator.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/database/tables.dart';
import '../../../../core/models/expense_model.dart';
import '../../../../core/sync/sync_service.dart';
import '../../../../core/utils/money.dart';
import '../../../groups/presentation/providers/group_detail_provider.dart';
import '../../../home/presentation/providers/dashboard_provider.dart';
import '../../../khata_1on1/presentation/providers/khata_detail_provider.dart';
import '../../../people/data/people_repository.dart';
import '../../../people/presentation/providers/people_provider.dart';
import '../../../settlement/presentation/screens/spends_screen.dart';

const String _self = PeopleRepository.self;

/// Someone taking part in an expense. "You" is always [PeopleRepository.self].
class Participant {
  const Participant({required this.id, required this.name, required this.initials});
  final String id;
  final String name;
  final String initials;

  bool get isYou => id == _self;
  static const you = Participant(id: _self, name: 'You', initials: 'ME');
}

/// Who an expense is with: just you (personal), one friend, or a group.
class ExpenseTarget {
  const ExpenseTarget._({
    required this.isGroup,
    required this.id,
    required this.name,
    required this.participants,
    this.isPersonal = false,
  });

  /// A personal expense paid by you with nothing owed by anyone.
  factory ExpenseTarget.personal() => const ExpenseTarget._(
        isGroup: false,
        isPersonal: true,
        id: _self,
        name: 'Just me',
        participants: [Participant.you],
      );

  /// A 1-on-1 expense with [person]. Never synced.
  factory ExpenseTarget.person(Person person) => ExpenseTarget._(
        isGroup: false,
        id: person.id,
        name: person.name,
        participants: [
          Participant.you,
          Participant(id: person.id, name: person.name, initials: person.initials),
        ],
      );

  /// A shared-group expense. [members] should include you.
  factory ExpenseTarget.group({
    required String id,
    required String name,
    required List<Participant> members,
  }) =>
      ExpenseTarget._(
        isGroup: true,
        id: id,
        name: name,
        participants: [
          Participant.you,
          ...members.where((m) => !m.isYou),
        ],
      );

  final bool isPersonal;
  final bool isGroup;
  final String id;
  final String name;
  final List<Participant> participants;

  /// Loads a group and its members from the database.
  static Future<ExpenseTarget?> loadGroup(String groupId) async {
    final db = await AppDatabase.instance.database;
    final g = await db.query(DbTables.groups,
        where: 'id = ?', whereArgs: [groupId], limit: 1);
    if (g.isEmpty) return null;
    final rows = await db.rawQuery('''
      SELECT gm.contact_id, gm.nickname, c.name, c.avatar_initials
      FROM "${DbTables.groupMembers}" gm
      LEFT JOIN "${DbTables.contacts}" c ON c.id = gm.contact_id
      WHERE gm.group_id = ?
      ORDER BY gm.joined_at, gm.id
    ''', [groupId]);
    final members = [
      for (final r in rows)
        if (r['contact_id'] != _self)
          () {
            final nick = (r['nickname'] as String?)?.trim() ?? '';
            final name = nick.isNotEmpty ? nick : ((r['name'] as String?) ?? 'Member');
            return Participant(
              id: r['contact_id'] as String,
              name: name,
              initials: PeopleRepository.initialsFor(name),
            );
          }(),
    ];
    return ExpenseTarget.group(
      id: groupId,
      name: (g.first['name'] as String?) ?? 'Group',
      members: members,
    );
  }
}

/// One line of a dhaba / canteen bill in Quick tally mode.
class TallyItem {
  const TallyItem({
    required this.key,
    this.title = '',
    this.price = 0,
    this.memberIds = const {},
  });
  final String key;
  final String title;
  final int price;
  final Set<String> memberIds;

  TallyItem copyWith({String? title, int? price, Set<String>? memberIds}) => TallyItem(
        key: key,
        title: title ?? this.title,
        price: price ?? this.price,
        memberIds: memberIds ?? this.memberIds,
      );
}

/// The result of splitting: each person's share, or what's wrong.
class SplitResult {
  const SplitResult(this.shares, [this.problem]);
  final Map<String, int> shares;

  /// A message to show the user, or null when the split is valid.
  final String? problem;
  bool get isValid => problem == null;
}

class AddExpenseState {
  const AddExpenseState({
    this.target,
    this.payerId = _self,
    this.totalAmount = 0,
    this.title = '',
    this.category = 'Food',
    this.splitMode = SplitMode.equal,
    this.excluded = const {},
    this.exact = const {},
    this.percent = const {},
    this.items = const [],
    this.receiptPath,
    this.isSaving = false,
  });

  final ExpenseTarget? target;
  final String payerId;
  final int totalAmount;
  final String title;
  final String category;
  final SplitMode splitMode;

  /// Equal mode: people left out of this expense.
  final Set<String> excluded;

  /// Exact mode: rupees per person.
  final Map<String, int> exact;

  /// Percent mode: percentage per person.
  final Map<String, double> percent;

  /// Quick tally mode: bill lines.
  final List<TallyItem> items;
  final String? receiptPath;
  final bool isSaving;

  List<Participant> get participants => target?.participants ?? const [];

  Participant? get payer {
    for (final p in participants) {
      if (p.id == payerId) return p;
    }
    return participants.isEmpty ? null : participants.first;
  }

  /// In Quick tally the total is the sum of the lines.
  int get effectiveTotal => splitMode == SplitMode.itemized
      ? items.fold(0, (s, i) => s + i.price)
      : totalAmount;

  SplitResult get split => computeSplit(this);

  static const Object _unset = Object();

  AddExpenseState copyWith({
    Object? target = _unset,
    String? payerId,
    int? totalAmount,
    String? title,
    String? category,
    SplitMode? splitMode,
    Set<String>? excluded,
    Map<String, int>? exact,
    Map<String, double>? percent,
    List<TallyItem>? items,
    Object? receiptPath = _unset,
    bool? isSaving,
  }) {
    return AddExpenseState(
      target: identical(target, _unset) ? this.target : target as ExpenseTarget?,
      payerId: payerId ?? this.payerId,
      totalAmount: totalAmount ?? this.totalAmount,
      title: title ?? this.title,
      category: category ?? this.category,
      splitMode: splitMode ?? this.splitMode,
      excluded: excluded ?? this.excluded,
      exact: exact ?? this.exact,
      percent: percent ?? this.percent,
      items: items ?? this.items,
      receiptPath: identical(receiptPath, _unset)
          ? this.receiptPath
          : receiptPath as String?,
      isSaving: isSaving ?? this.isSaving,
    );
  }
}

/// Pure split logic, so it can be tested without the UI.
SplitResult computeSplit(AddExpenseState s) {
  final people = s.participants;
  final target = s.target;
  if (target == null) return const SplitResult({}, 'Choose who this expense is with');
  final total = s.effectiveTotal;

  if (target.isPersonal) {
    if (total <= 0) return const SplitResult({}, 'Enter an amount');
    return SplitResult({_self: total});
  }

  Map<String, int> shares;
  switch (s.splitMode) {
    case SplitMode.equal:
      final included = people.where((p) => !s.excluded.contains(p.id)).toList();
      if (included.isEmpty) return const SplitResult({}, 'Include at least one person');
      if (total <= 0) return const SplitResult({}, 'Enter an amount');
      // The payer absorbs any odd rupee when they are included.
      final payerIndex = included.indexWhere((p) => p.id == s.payerId);
      final list = SplitCalculator.calculateEqualSplit(
        totalAmount: total,
        memberCount: included.length,
        payerIndex: payerIndex < 0 ? 0 : payerIndex,
      );
      shares = {for (var i = 0; i < included.length; i++) included[i].id: list[i]};
    case SplitMode.exact:
      if (total <= 0) return const SplitResult({}, 'Enter an amount');
      shares = {for (final p in people) p.id: s.exact[p.id] ?? 0};
      final sum = shares.values.fold(0, (a, b) => a + b);
      if (sum < total) return SplitResult(shares, '${formatRs(total - sum)} left to assign');
      if (sum > total) return SplitResult(shares, '${formatRs(sum - total)} more than the total');
    case SplitMode.percent:
      if (total <= 0) return const SplitResult({}, 'Enter an amount');
      final pcts = [for (final p in people) s.percent[p.id] ?? 0];
      final res = SplitCalculator.calculatePercentageSplit(
        totalAmount: total,
        percentages: pcts,
        payerIndex: people.indexWhere((p) => p.id == s.payerId).clamp(0, people.length - 1),
      );
      final sumPct = pcts.fold<double>(0, (a, b) => a + b);
      if (!res.isValid) {
        final shown = sumPct == sumPct.roundToDouble()
            ? sumPct.toInt().toString()
            : sumPct.toStringAsFixed(1);
        return SplitResult(const {}, 'Percentages add up to $shown%, not 100%');
      }
      shares = {for (var i = 0; i < people.length; i++) people[i].id: res.shares[i]};
    case SplitMode.itemized:
      if (s.items.isEmpty) return const SplitResult({}, 'Add the first item on the bill');
      if (s.items.any((i) => i.price <= 0)) {
        return const SplitResult({}, 'Every item needs a price');
      }
      if (s.items.any((i) => i.memberIds.isEmpty)) {
        return const SplitResult({}, 'Pick who had each item');
      }
      final tally = SplitCalculator.calculateItemizedTally(items: [
        for (final i in s.items)
          (title: i.title, price: i.price, memberIds: i.memberIds.toList()),
      ]);
      shares = tally.perMemberShares;
  }

  final owedByOthers = shares.entries
      .where((e) => e.key != s.payerId && e.value > 0)
      .fold(0, (a, e) => a + e.value);
  if (owedByOthers == 0) {
    return SplitResult(shares, 'Nobody owes anything yet. Include someone besides the payer');
  }
  return SplitResult(shares);
}

final addExpenseProvider =
    StateNotifierProvider.autoDispose<AddExpenseNotifier, AddExpenseState>(
  (ref) => AddExpenseNotifier(ref),
);

class AddExpenseNotifier extends StateNotifier<AddExpenseState> {
  AddExpenseNotifier([this._ref]) : super(const AddExpenseState());
  final Ref? _ref;

  void setTarget(ExpenseTarget target) {
    if (state.isSaving) return;
    // New people: reset per-person inputs and make you the payer.
    state = AddExpenseState(
      target: target,
      totalAmount: state.totalAmount,
      title: state.title,
      category: state.category,
      splitMode: target.isPersonal ? SplitMode.equal : state.splitMode,
      receiptPath: state.receiptPath,
      isSaving: state.isSaving,
    );
  }

  void setPayer(String id) => state = state.copyWith(payerId: id);
  void setTotalAmount(int amount) => state = state.copyWith(totalAmount: amount);
  void setTitle(String title) => state = state.copyWith(title: title);
  void setCategory(String category) => state = state.copyWith(category: category);
  void setSplitMode(SplitMode mode) => state = state.copyWith(splitMode: mode);
  void setReceiptPath(String? path) => state = state.copyWith(receiptPath: path);

  void toggleIncluded(String id) {
    final next = {...state.excluded};
    if (!next.remove(id)) next.add(id);
    state = state.copyWith(excluded: next);
  }

  void setExact(String id, int rupees) =>
      state = state.copyWith(exact: {...state.exact, id: rupees});

  void setPercent(String id, double pct) =>
      state = state.copyWith(percent: {...state.percent, id: pct});

  /// Fills Exact or Percent with an even starting point to adjust from.
  void fillEvenly() {
    final people = state.participants;
    if (people.isEmpty) return;
    if (state.splitMode == SplitMode.exact) {
      final list = SplitCalculator.calculateEqualSplit(
        totalAmount: state.totalAmount,
        memberCount: people.length,
      );
      state = state.copyWith(exact: {
        for (var i = 0; i < people.length; i++) people[i].id: list[i],
      });
    } else if (state.splitMode == SplitMode.percent) {
      final each = double.parse((100 / people.length).toStringAsFixed(2));
      final map = {for (final p in people) p.id: each};
      // Put the rounding leftover on the first person so it adds to 100.
      map[people.first.id] = double.parse(
          (100 - each * (people.length - 1)).toStringAsFixed(2));
      state = state.copyWith(percent: map);
    }
  }

  void addItem() {
    state = state.copyWith(items: [
      ...state.items,
      TallyItem(
        key: const Uuid().v4(),
        memberIds: {for (final p in state.participants) p.id},
      ),
    ]);
  }

  void updateItem(String key, {String? title, int? price, Set<String>? memberIds}) {
    state = state.copyWith(items: [
      for (final i in state.items)
        i.key == key ? i.copyWith(title: title, price: price, memberIds: memberIds) : i,
    ]);
  }

  void removeItem(String key) =>
      state = state.copyWith(items: state.items.where((i) => i.key != key).toList());

  /// Saves the expense. Returns null on success, or a message to show.
  Future<String?> saveExpense() async {
    final s = state;
    final split = s.split;
    if (!split.isValid) return split.problem;
    if (s.isSaving) return 'Already saving this expense...';
    state = s.copyWith(isSaving: true);

    try {
      final db = await AppDatabase.instance.database;
      final expenseId = const Uuid().v4();
      final now = DateTime.now().toIso8601String();
      final total = s.effectiveTotal;
      final title = s.title.trim().isEmpty ? s.category : s.title.trim();
      final target = s.target!;
      final shares = split.shares.entries.where((e) => e.value > 0).toList();

      await db.transaction((txn) async {
        for (final p in s.participants) {
          await PeopleRepository.ensure(txn, id: p.id, name: p.name);
        }
        await txn.insert(DbTables.expenses, {
          'id': expenseId,
          'group_id': target.isGroup ? target.id : null,
          'payer_id': target.isPersonal ? _self : s.payerId,
          'title': title,
          'category': s.category,
          'total_amount': total,
          'split_mode': target.isPersonal ? SplitMode.equal.name : s.splitMode.name,
          'payment_method': 'Cash',
          'receipt_image_path': s.receiptPath,
          'is_settled': target.isPersonal ? 1 : 0,
          'settled_at': target.isPersonal ? now : null,
          'is_trashed': 0,
          'created_at': now,
        });
        for (final e in shares) {
          await txn.insert(DbTables.expenseSplits, {
            'id': '${expenseId}_${e.key}',
            'expense_id': expenseId,
            'contact_id': e.key,
            'share_amount': e.value,
            // The payer's own share (and any personal expense) is already paid.
            'is_paid': (target.isPersonal || e.key == s.payerId) ? 1 : 0,
          });
        }
      });

      // Group expenses go to the append-only sync journal (Architecture §3).
      // Private 1-on-1 expenses never do.
      if (target.isGroup) {
        try {
          await SyncService.recordGroupEvent(
            eventId: const Uuid().v4(),
            groupId: target.id,
            eventType: 'expense_created',
            payload: {
              'expense_id': expenseId,
              'title': title,
              'category': s.category,
              'total_amount': total,
              'split_mode': s.splitMode.name,
              'payer_id': s.payerId,
              'created_at': now,
              'splits': [
                for (final e in shares)
                  {
                    'id': '${expenseId}_${e.key}',
                    'contact_id': e.key,
                    'share_amount': e.value,
                    'is_paid': e.key == s.payerId ? 1 : 0,
                  },
              ],
            },
          );
        } catch (_) {
          // Saved locally; a journal failure must not fail the save.
        }
      }

      _ref?.invalidate(dashboardSummaryProvider);
      _ref?.invalidate(spendsCategoryProvider);
      _ref?.invalidate(peopleProvider);
      if (target.isGroup) {
        _ref?.invalidate(groupsListProvider);
        _ref?.invalidate(groupDetailProvider);
      } else if (!target.isPersonal) {
        _ref?.invalidate(khataDetailProvider);
      }
      if (mounted) state = state.copyWith(isSaving: false);
      return null;
    } catch (_) {
      if (mounted) state = state.copyWith(isSaving: false);
      return "Couldn't save the expense. Try again.";
    }
  }
}

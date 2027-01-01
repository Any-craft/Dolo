import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:dolo/core/widgets/dolo_app_bar.dart';
import 'package:dolo/core/utils/money.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_dimensions.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/database/app_settings_store.dart';
import '../../../../core/database/tables.dart';
import '../widgets/donut_chart_painter.dart';

enum SpendsPeriod {
  week('Week'),
  month('Month'),
  year('Year');

  const SpendsPeriod(this.label);
  final String label;

  /// Start of the current week (Monday), month or year.
  DateTime startFrom(DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    switch (this) {
      case SpendsPeriod.week:
        return today.subtract(Duration(days: today.weekday - 1));
      case SpendsPeriod.month:
        return DateTime(now.year, now.month);
      case SpendsPeriod.year:
        return DateTime(now.year);
    }
  }

  String get emptyLabel => switch (this) {
        SpendsPeriod.week => 'this week',
        SpendsPeriod.month => 'this month',
        SpendsPeriod.year => 'this year',
      };
}

final spendsPeriodProvider = StateProvider<SpendsPeriod>((ref) => SpendsPeriod.month);

/// Your own share of expenses in the selected period, per category, in whole
/// rupees. A Rs 3,600 dinner split four ways counts as your Rs 900.
final spendsCategoryProvider = FutureProvider<Map<String, int>>((ref) async {
  final period = ref.watch(spendsPeriodProvider);
  final since = period.startFrom(DateTime.now()).toIso8601String();
  final db = await AppDatabase.instance.database;

  final result = await db.rawQuery('''
    SELECT e.category, SUM(es.share_amount) AS total
    FROM "${DbTables.expenseSplits}" es
    JOIN "${DbTables.expenses}" e ON e.id = es.expense_id
    WHERE es.contact_id = 'user_self'
      AND e.is_trashed = 0
      AND e.created_at >= ?
    GROUP BY e.category
    ORDER BY total DESC
  ''', [since]);

  final spends = <String, int>{};
  for (final row in result) {
    final category = row['category'] as String? ?? 'Other';
    final total = (row['total'] as num?)?.toInt() ?? 0;
    if (total > 0) spends[category] = total;
  }
  return spends;
});

const String _budgetKey = 'monthly_budget';

/// Monthly budget in rupees, or null if not set.
final monthlyBudgetProvider = FutureProvider<int?>((ref) async {
  final raw = await AppSettingsStore.read(_budgetKey);
  final v = int.tryParse(raw ?? '');
  return (v == null || v <= 0) ? null : v;
});

class SpendsScreen extends ConsumerWidget {
  const SpendsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final spendsAsync = ref.watch(spendsCategoryProvider);
    final period = ref.watch(spendsPeriodProvider);
    final isDark = context.isDark;

    return Scaffold(
      backgroundColor: AppColors.surfaceAlt(isDark),
      appBar: const DoloAppBar(
        title: 'Spends & Analytics',
        subtitle: 'Where your money went',
        automaticallyImplyLeading: false,
      ),
      body: ListView(
        padding: const EdgeInsets.all(AppDimensions.screenHorizontalPadding),
        children: [
          _PeriodSwitch(
            value: period,
            onChanged: (p) => ref.read(spendsPeriodProvider.notifier).state = p,
          ),
          const SizedBox(height: 16),
          spendsAsync.when(
            loading: () => const Padding(
              padding: EdgeInsets.only(top: 80),
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (_, __) => const _EmptySpends(
              title: "Couldn't load your spends",
              body: 'Switch tabs and come back to try again.',
            ),
            data: (categorySpends) {
              final total = categorySpends.values.fold(0, (s, v) => s + v);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (period == SpendsPeriod.month) ...[
                    _BudgetCard(spent: total),
                    const SizedBox(height: 16),
                  ],
                  if (categorySpends.isEmpty)
                    _EmptySpends(
                      title: 'No spending ${period.emptyLabel}',
                      body: 'Your share of each expense shows up here, by category.',
                    )
                  else ...[
                    _Card(
                      child: Column(
                        children: [
                          Builder(
                            builder: (_) {
                              final budget = period == SpendsPeriod.month
                                  ? ref.watch(monthlyBudgetProvider).valueOrNull
                                  : null;
                              final hasBudget = budget != null && budget > 0;
                              final pct = hasBudget
                                  ? (total / budget * 100).round()
                                  : null;
                              final over = hasBudget && total > budget;
                              return SpendsDonutChart(
                                categories: categorySpends
                                    .map((k, v) => MapEntry(k, v.toDouble())),
                                centerTitle: formatRs(total),
                                centerSubtitle: hasBudget
                                    ? '$pct% of ${formatRs(budget)}'
                                    : 'Total spent\n${period.emptyLabel}',
                                isOverBudget: over,
                              );
                            },
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'You spent ${formatRs(total)}',
                            style: AppTypography.cardTitle.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: AppColors.ink(isDark),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${categorySpends.length} ${categorySpends.length == 1 ? 'category' : 'categories'} · ${period.emptyLabel}',
                            style: AppTypography.caption
                                .copyWith(color: AppColors.muted(isDark), fontSize: 13),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    for (final e in categorySpends.entries)
                      _CategoryLegendTile(
                        category: e.key,
                        amountRs: e.value,
                        percentage: total > 0 ? e.value / total * 100 : 0,
                      ),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _PeriodSwitch extends StatelessWidget {
  const _PeriodSwitch({required this.value, required this.onChanged});
  final SpendsPeriod value;
  final ValueChanged<SpendsPeriod> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppColors.pill(isDark),
        borderRadius: BorderRadius.circular(AppDimensions.pillRadius),
      ),
      child: Row(
        children: [
          for (final p in SpendsPeriod.values)
            Expanded(
              child: Semantics(
                button: true,
                selected: p == value,
                child: GestureDetector(
                  onTap: () => onChanged(p),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    height: 38,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: p == value ? AppColors.mint : Colors.transparent,
                      borderRadius:
                          BorderRadius.circular(AppDimensions.pillRadius),
                    ),
                    child: Text(
                      p.label,
                      style: AppTypography.caption.copyWith(
                        color: p == value ? Colors.white : AppColors.muted(isDark),
                        fontWeight: FontWeight.w800,
                        fontSize: 13.5,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// "Rs 2,100 under budget" with a bar, or a prompt to set a budget.
class _BudgetCard extends ConsumerWidget {
  const _BudgetCard({required this.spent});
  final int spent;

  Future<void> _edit(BuildContext context, WidgetRef ref, int? current) async {
    final controller =
        TextEditingController(text: current == null ? '' : '$current');
    final value = await showDialog<int?>(
      context: context,
      builder: (ctx) {
        final dialogDark = Theme.of(ctx).brightness == Brightness.dark;
        return AlertDialog(
          title: const Text('Monthly budget'),
          content: TextField(
            controller: controller,
            autofocus: true,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            decoration: InputDecoration(
              prefixText: 'Rs ',
              hintText: 'e.g. 15000',
              hintStyle: TextStyle(
                color: AppColors.muted(dialogDark).withValues(alpha: 0.55),
                fontWeight: FontWeight.w400,
              ),
              helperText: 'Leave empty to remove the budget',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.pop(ctx, int.tryParse(controller.text.trim()) ?? 0),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
    if (value == null) return;
    await AppSettingsStore.write(_budgetKey, '$value');
    ref.invalidate(monthlyBudgetProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = context.isDark;
    final budget = ref.watch(monthlyBudgetProvider).valueOrNull;

    if (budget == null) {
      return _Card(
        child: Row(
          children: [
            Icon(Icons.savings_outlined, color: AppColors.selectedInk(isDark)),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                'Set a monthly budget to see how much room you have left.',
                style: AppTypography.caption
                    .copyWith(color: AppColors.muted(isDark), fontSize: 13.5),
              ),
            ),
            TextButton(
              onPressed: () => _edit(context, ref, null),
              child: const Text('Set budget'),
            ),
          ],
        ),
      );
    }

    final left = budget - spent;
    final over = left < 0;
    final ratio = (spent / budget).clamp(0.0, 1.0);
    final barColor = over
        ? AppColors.rose
        : ratio > 0.85
            ? AppColors.categoryPrintouts
            : AppColors.mint;

    return _Card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  over
                      ? '${formatRs(-left)} over budget'
                      : '${formatRs(left)} under budget',
                  style: AppTypography.cardTitle.copyWith(
                    color: over ? AppColors.roseInk(isDark) : AppColors.selectedInk(isDark),
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Edit budget',
                onPressed: () => _edit(context, ref, budget),
                icon: Icon(Icons.edit_outlined,
                    size: 20, color: AppColors.muted(isDark)),
              ),
            ],
          ),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: ratio,
              minHeight: 10,
              backgroundColor: AppColors.pill(isDark),
              color: barColor,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '${formatRs(spent)} of ${formatRs(budget)} this month',
            style: AppTypography.caption
                .copyWith(color: AppColors.muted(isDark), fontSize: 13),
          ),
        ],
      ),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface(isDark),
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
        border: Border.all(color: AppColors.pill(isDark)),
      ),
      child: child,
    );
  }
}

class _EmptySpends extends StatelessWidget {
  const _EmptySpends({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48, horizontal: 16),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: AppColors.selectedFill(isDark),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(Icons.pie_chart_outline_rounded,
                size: 30, color: AppColors.selectedInk(isDark)),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTypography.cardTitle.copyWith(
              color: AppColors.ink(isDark),
              fontWeight: FontWeight.w800,
              fontSize: 16,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            body,
            textAlign: TextAlign.center,
            style: AppTypography.caption
                .copyWith(color: AppColors.muted(isDark), fontSize: 13.5),
          ),
        ],
      ),
    );
  }
}

class _CategoryLegendTile extends StatelessWidget {
  const _CategoryLegendTile({
    required this.category,
    required this.amountRs,
    required this.percentage,
  });

  final String category;
  final int amountRs;
  final double percentage;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    final color = AppColors.category(category);

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.surface(isDark),
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
        border: Border.all(color: AppColors.pill(isDark)),
      ),
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              category,
              style: AppTypography.cardTitle.copyWith(
                fontWeight: FontWeight.w600,
                color: AppColors.ink(isDark),
              ),
            ),
          ),
          Text(
            '${formatRs(amountRs)} · ${percentage.round()}%',
            style: AppTypography.rupeeAmount.copyWith(
              fontWeight: FontWeight.w800,
              color: AppColors.ink(isDark),
            ),
          ),
        ],
      ),
    );
  }
}

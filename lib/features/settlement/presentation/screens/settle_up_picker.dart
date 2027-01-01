import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/database/tables.dart';
import '../../../../core/utils/money.dart';
import 'settle_up_sheet.dart';

/// Someone you owe money to.
class Creditor {
  const Creditor({required this.contactId, required this.name, required this.amount});
  final String contactId;
  final String name;
  final int amount;
}

/// People you owe, biggest first. Read-only query on the expense tables.
final peopleYouOweProvider =
    FutureProvider.autoDispose<List<Creditor>>((ref) async {
  final db = await AppDatabase.instance.database;
  final rows = await db.rawQuery('''
    SELECT e.payer_id AS contact_id, c.name, SUM(es.share_amount) AS total
    FROM "${DbTables.expenseSplits}" es
    JOIN "${DbTables.expenses}" e ON e.id = es.expense_id
    LEFT JOIN "${DbTables.contacts}" c ON c.id = e.payer_id
    WHERE es.contact_id = 'user_self'
      AND e.payer_id != 'user_self'
      AND es.is_paid = 0
      AND e.is_trashed = 0
    GROUP BY e.payer_id
    HAVING total > 0
    ORDER BY total DESC
  ''');
  return [
    for (final r in rows)
      Creditor(
        contactId: r['contact_id'] as String,
        name: _name(r['name'] as String?),
        amount: (r['total'] as num?)?.toInt() ?? 0,
      ),
  ];
});

String _name(String? n) {
  final t = n?.trim() ?? '';
  return (t.isEmpty || t == 'Group member') ? 'A friend' : t;
}

/// "Who are you paying?" sheet, opened from Home's Settle up button.
/// Picking a person opens the settle-up sheet for them.
class SettleUpPicker extends ConsumerWidget {
  const SettleUpPicker({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const SettleUpPicker(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = isDark ? AppColors.textDarkPrimary : AppColors.textLightPrimary;
    final muted = isDark ? AppColors.textDarkMuted : AppColors.textLightMuted;
    final people = ref.watch(peopleYouOweProvider);

    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.7,
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Who are you paying?',
                style: AppTypography.screenTitle.copyWith(color: primary, fontSize: 22),
              ),
              const SizedBox(height: 4),
              Text(
                'Pick a person to clear what you owe them.',
                style: AppTypography.caption.copyWith(color: muted, fontSize: 14),
              ),
              const SizedBox(height: 16),
              Flexible(
                child: people.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                  error: (_, __) => const _Message(
                    icon: Icons.error_outline_rounded,
                    title: "Couldn't load your dues",
                    body: 'Close this and try again.',
                  ),
                  data: (list) => list.isEmpty
                      ? const _Message(
                          icon: Icons.celebration_outlined,
                          title: "You don't owe anyone",
                          body: 'When a friend pays for you, they will show up here.',
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 8),
                          itemBuilder: (context, i) => _PersonTile(
                            person: list[i],
                            onTap: () {
                              final p = list[i];
                              final navContext = Navigator.of(context).context;
                              Navigator.pop(context);
                              SettleUpSheet.show(
                                navContext,
                                peerId: p.contactId,
                                peerName: p.name,
                              );
                            },
                          ),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PersonTile extends StatelessWidget {
  const _PersonTile({required this.person, required this.onTap});
  final Creditor person;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = isDark ? AppColors.textDarkPrimary : AppColors.textLightPrimary;
    final muted = isDark ? AppColors.textDarkMuted : AppColors.textLightMuted;
    final initials = person.name
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();

    return Material(
      color: isDark ? AppColors.darkBackground : AppColors.lightBackground,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 42,
                height: 42,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppColors.selectedFill(isDark),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Text(
                  initials.isEmpty ? '?' : initials,
                  style: AppTypography.cardTitle.copyWith(
                    color: AppColors.selectedInk(isDark),
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  person.name,
                  style: AppTypography.cardTitle.copyWith(
                    color: primary,
                    fontWeight: FontWeight.w700,
                    fontSize: 15,
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    formatRs(person.amount),
                    style: AppTypography.rupeeAmount.copyWith(
                      color: isDark ? AppColors.roseTextDark : AppColors.roseTextLight,
                      fontWeight: FontWeight.w800,
                      fontSize: 15,
                    ),
                  ),
                  Text("You'll give",
                      style: AppTypography.caption.copyWith(color: muted, fontSize: 11.5)),
                ],
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right_rounded, color: muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body});
  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = isDark ? AppColors.textDarkPrimary : AppColors.textLightPrimary;
    final muted = isDark ? AppColors.textDarkMuted : AppColors.textLightMuted;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 36, color: AppColors.selectedInk(isDark)),
          const SizedBox(height: 10),
          Text(title,
              style: AppTypography.cardTitle.copyWith(
                  color: primary, fontWeight: FontWeight.w800, fontSize: 16)),
          const SizedBox(height: 4),
          Text(body,
              textAlign: TextAlign.center,
              style: AppTypography.caption.copyWith(color: muted, fontSize: 13.5)),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/database/tables.dart';
import '../../../people/presentation/widgets/person_picker.dart';
import '../providers/add_expense_provider.dart';

/// Your groups, for the picker. Read straight from the database.
final _pickerGroupsProvider =
    FutureProvider.autoDispose<List<({String id, String name, int members})>>(
        (ref) async {
  final db = await AppDatabase.instance.database;
  final rows = await db.rawQuery('''
    SELECT g.id, g.name,
      (SELECT COUNT(*) FROM "${DbTables.groupMembers}" gm WHERE gm.group_id = g.id) AS members
    FROM "${DbTables.groups}" g
    ORDER BY g.created_at DESC
  ''');
  return [
    for (final r in rows)
      (
        id: r['id'] as String,
        name: (r['name'] as String?) ?? 'Group',
        members: (r['members'] as num?)?.toInt() ?? 0,
      ),
  ];
});

/// "Who is this expense with?": one friend, or one of your groups.
class ExpenseTargetPicker extends ConsumerWidget {
  const ExpenseTargetPicker({super.key});

  static Future<ExpenseTarget?> pick(BuildContext context) {
    return showModalBottomSheet<ExpenseTarget>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const ExpenseTargetPicker(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = context.isDark;
    final groups = ref.watch(_pickerGroupsProvider);

    Widget tile({
      required IconData icon,
      required String title,
      String? subtitle,
      required VoidCallback onTap,
    }) =>
        Material(
          color: AppColors.surfaceAlt(isDark),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppColors.selectedFill(isDark),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(icon, color: AppColors.selectedInk(isDark)),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title,
                            style: AppTypography.cardTitle.copyWith(
                                color: AppColors.ink(isDark),
                                fontWeight: FontWeight.w700)),
                        if (subtitle != null)
                          Text(subtitle,
                              style: AppTypography.caption.copyWith(
                                  color: AppColors.muted(isDark), fontSize: 12)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: AppColors.muted(isDark)),
                ],
              ),
            ),
          ),
        );

    return SafeArea(
      child: ConstrainedBox(
        constraints:
            BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.75),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Who is this with?',
                  style: AppTypography.screenTitle
                      .copyWith(color: AppColors.ink(isDark), fontSize: 22)),
              const SizedBox(height: 14),
              tile(
                icon: Icons.wallet_outlined,
                title: 'Just me (personal)',
                subtitle: 'Tracks in Spends only, nothing owed to anyone',
                onTap: () => Navigator.pop(context, ExpenseTarget.personal()),
              ),
              const SizedBox(height: 8),
              tile(
                icon: Icons.person_outline_rounded,
                title: 'One friend',
                subtitle: 'Private khata, stays on this phone',
                onTap: () async {
                  final person = await PersonPicker.pick(context,
                      title: 'Split with', subtitle: 'Pick a friend or add someone new.');
                  if (person != null && context.mounted) {
                    Navigator.pop(context, ExpenseTarget.person(person));
                  }
                },
              ),
              const SizedBox(height: 16),
              Text('YOUR GROUPS',
                  style: AppTypography.sectionLabel
                      .copyWith(color: AppColors.muted(isDark), fontSize: 12)),
              const SizedBox(height: 8),
              Flexible(
                child: groups.when(
                  loading: () => const Center(child: CircularProgressIndicator()),
                  error: (_, __) => const SizedBox.shrink(),
                  data: (list) => list.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Text(
                            'No groups yet. Create one from the Groups tab.',
                            style: AppTypography.caption.copyWith(
                                color: AppColors.muted(isDark), fontSize: 13),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: list.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 6),
                          itemBuilder: (_, i) {
                            final g = list[i];
                            return tile(
                              icon: Icons.groups_rounded,
                              title: g.name,
                              subtitle: '${g.members} members',
                              onTap: () async {
                                try {
                                  final t = await ExpenseTarget.loadGroup(g.id);
                                  if (!context.mounted) return;
                                  if (t != null) {
                                    Navigator.pop(context, t);
                                  } else {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text('Could not open this group. Please try again.'),
                                      ),
                                    );
                                  }
                                } catch (_) {
                                  if (!context.mounted) return;
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Could not load group details. Please try again.'),
                                    ),
                                  );
                                }
                              },
                            );
                          },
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

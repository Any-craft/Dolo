import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/notifications/notification_store.dart';
import '../../../../core/widgets/dolo_app_bar.dart';
import '../../../groups/presentation/screens/group_detail_screen.dart';
import '../../../khata_1on1/presentation/screens/khata_detail_screen.dart';
import '../providers/notifications_provider.dart';

/// In-app inbox: friends' group expenses and dues that are over a week old.
class NotificationsInboxScreen extends ConsumerWidget {
  const NotificationsInboxScreen({super.key});

  Future<void> _open(
      BuildContext context, WidgetRef ref, AppNotification n) async {
    await NotificationStore.markRead(n.id);
    ref.invalidate(unreadNotificationsProvider);
    ref.invalidate(notificationsProvider);
    if (!context.mounted) return;

    final Widget? target = n.groupId != null
        ? GroupDetailScreen(groupId: n.groupId!)
        : n.contactId != null
            ? KhataDetailScreen(peerId: n.contactId!, peerName: n.contactName)
            : null;
    if (target != null) {
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => target));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final itemsAsync = ref.watch(notificationsProvider);
    final unread = ref.watch(unreadNotificationsProvider).valueOrNull ?? 0;

    return Scaffold(
      appBar: DoloAppBar(
        title: 'Notifications',
        actions: [
          if (unread > 0)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: TextButton(
                style: TextButton.styleFrom(foregroundColor: AppColors.onCockpit),
                onPressed: () async {
                  await NotificationStore.markAllRead();
                  ref.invalidate(unreadNotificationsProvider);
                  ref.invalidate(notificationsProvider);
                },
                child: const Text('Mark all read'),
              ),
            ),
        ],
      ),
      body: RefreshIndicator(
        color: AppColors.mint,
        onRefresh: () => refreshInbox(ref),
        child: itemsAsync.when(
          loading: () => const Center(child: CircularProgressIndicator()),
          error: (_, __) => const _Empty(
            title: "Couldn't load notifications",
            body: 'Pull down to try again.',
          ),
          data: (items) {
            if (items.isEmpty) {
              return const _Empty(
                title: "You're all caught up",
                body: "We'll let you know when friends add group expenses, "
                    'or when someone has owed you for over a week.',
              );
            }
            final sections = _group(items, DateTime.now());
            return ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                for (final s in sections) ...[
                  _SectionLabel(s.label),
                  for (final n in s.items)
                    _NotificationTile(
                      key: ValueKey('notification_${n.id}'),
                      n: n,
                      onTap: () => _open(context, ref, n),
                      onMarkRead: () async {
                        await NotificationStore.markRead(n.id);
                        ref.invalidate(unreadNotificationsProvider);
                        ref.invalidate(notificationsProvider);
                      },
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }

  static List<({String label, List<AppNotification> items})> _group(
      List<AppNotification> items, DateTime now) {
    final today = DateTime(now.year, now.month, now.day);
    final weekStart = today.subtract(const Duration(days: 6));
    final buckets = <String, List<AppNotification>>{
      'Today': [],
      'This week': [],
      'Earlier': [],
    };
    for (final n in items) {
      final d = n.createdAt;
      final day = DateTime(d.year, d.month, d.day);
      final key = !day.isBefore(today)
          ? 'Today'
          : !day.isBefore(weekStart)
              ? 'This week'
              : 'Earlier';
      buckets[key]!.add(n);
    }
    return [
      for (final e in buckets.entries)
        if (e.value.isNotEmpty) (label: e.key, items: e.value),
    ];
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 12, 4, 8),
      child: Text(
        text.toUpperCase(),
        style: AppTypography.sectionLabel.copyWith(
          color: isDark ? AppColors.textDarkMuted : AppColors.textLightMuted,
          fontSize: 12,
        ),
      ),
    );
  }
}

class _NotificationTile extends StatelessWidget {
  const _NotificationTile({
    super.key,
    required this.n,
    required this.onTap,
    required this.onMarkRead,
  });

  final AppNotification n;
  final VoidCallback onTap;
  final Future<void> Function() onMarkRead;

  static String timeLabel(DateTime t, DateTime now) {
    final diff = now.difference(t);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    if (diff.inHours < 24) return '${diff.inHours} h ago';
    if (diff.inDays < 7) return DateFormat('EEE').format(t);
    return DateFormat('d MMM').format(t);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = isDark ? AppColors.textDarkPrimary : AppColors.textLightPrimary;
    final muted = isDark ? AppColors.textDarkMuted : AppColors.textLightMuted;
    final card = isDark ? AppColors.darkSurface : AppColors.lightSurface;
    final border = isDark ? AppColors.darkPillInactive : AppColors.lightPillInactive;

    final isOverdue = n.kind == NotificationKind.overdue;
    final iconBg = isOverdue
        ? (isDark ? AppColors.roseGlass : AppColors.roseSquircleBg)
        : AppColors.selectedFill(isDark);
    final iconFg = isOverdue
        ? (isDark ? AppColors.roseTextDark : AppColors.roseTextLight)
        : AppColors.selectedInk(isDark);

    final tile = Material(
      color: n.isRead ? card : AppColors.selectedFill(isDark),
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: iconBg,
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(
                  isOverdue ? Icons.schedule_rounded : Icons.groups_rounded,
                  color: iconFg,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            n.title,
                            style: AppTypography.cardTitle.copyWith(
                              color: primary,
                              fontSize: 14.5,
                              fontWeight:
                                  n.isRead ? FontWeight.w600 : FontWeight.w800,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          timeLabel(n.createdAt, DateTime.now()),
                          style: AppTypography.caption
                              .copyWith(color: muted, fontSize: 11.5),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Text(
                      n.body,
                      style: AppTypography.caption.copyWith(
                        color: muted,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              if (!n.isRead) ...[
                const SizedBox(width: 8),
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  width: 9,
                  height: 9,
                  decoration: const BoxDecoration(
                    color: AppColors.mint,
                    shape: BoxShape.circle,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: n.isRead
          ? tile
          : Dismissible(
              key: ValueKey('dismiss_${n.id}'),
              direction: DismissDirection.endToStart,
              // Swiping marks it read; the row stays in the list.
              confirmDismiss: (_) async {
                await onMarkRead();
                return false;
              },
              background: Container(
                alignment: Alignment.centerRight,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                decoration: BoxDecoration(
                  color: AppColors.mint,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Mark read',
                        style: TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w700)),
                    SizedBox(width: 6),
                    Icon(Icons.done_all_rounded, color: Colors.white),
                  ],
                ),
              ),
              child: tile,
            ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.title, required this.body});
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final muted = isDark ? AppColors.textDarkMuted : AppColors.textLightMuted;
    final primary = isDark ? AppColors.textDarkPrimary : AppColors.textLightPrimary;

    // Scrollable so pull-to-refresh still works on an empty inbox.
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 96),
      children: [
        Center(
          child: Container(
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: AppColors.selectedFill(isDark),
              borderRadius: BorderRadius.circular(24),
            ),
            child: Icon(Icons.notifications_none_rounded,
                size: 34, color: AppColors.selectedInk(isDark)),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          title,
          textAlign: TextAlign.center,
          style: AppTypography.cardTitle.copyWith(
            color: primary,
            fontSize: 17,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          body,
          textAlign: TextAlign.center,
          style: AppTypography.caption.copyWith(color: muted, fontSize: 14, height: 1.5),
        ),
      ],
    );
  }
}

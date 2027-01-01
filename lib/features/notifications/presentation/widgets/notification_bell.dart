import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../providers/notifications_provider.dart';
import '../screens/notifications_inbox_screen.dart';

/// Bell for the green header, with a red badge for unread notifications.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});

  static Future<void> openInbox(BuildContext context, WidgetRef ref) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const NotificationsInboxScreen()),
    );
    ref.invalidate(unreadNotificationsProvider);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(unreadNotificationsProvider).valueOrNull ?? 0;
    final label = unread == 0
        ? 'Notifications'
        : 'Notifications, $unread unread';

    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: () => openInbox(context, ref),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => openInbox(context, ref),
        child: SizedBox(
          width: 44,
          height: 48,
          child: Stack(
            clipBehavior: Clip.none,
            alignment: Alignment.center,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: AppColors.glassTriadBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.glassTriadBorder),
                ),
                child: const Icon(
                  Icons.notifications_none_rounded,
                  color: AppColors.onCockpit,
                  size: 22,
                ),
              ),
              if (unread > 0)
                Positioned(
                  top: 0,
                  right: -2,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 18),
                    height: 18,
                    padding: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: BoxDecoration(
                      color: AppColors.rose,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      unread > 9 ? '9+' : '$unread',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        height: 1,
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

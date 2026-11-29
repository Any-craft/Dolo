import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/notifications/activity_feed.dart';
import '../../../../core/notifications/notification_store.dart';

/// Inbox items, newest first.
final notificationsProvider =
    FutureProvider.autoDispose<List<AppNotification>>((ref) async {
  return NotificationStore.list();
});

/// Number on the bell badge.
final unreadNotificationsProvider = FutureProvider<int>((ref) async {
  try {
    return await NotificationStore.unreadCount();
  } catch (_) {
    return 0;
  }
});

/// Looks for new activity, then refreshes the bell and the inbox.
Future<void> refreshInbox(WidgetRef ref) async {
  await ActivityFeed.refresh();
  ref.invalidate(unreadNotificationsProvider);
  ref.invalidate(notificationsProvider);
}

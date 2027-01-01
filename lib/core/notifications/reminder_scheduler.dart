import 'package:flutter/foundation.dart';

import '../database/app_settings_store.dart';
import '../utils/money.dart';
import 'activity_feed.dart';
import 'notification_service.dart';

/// What the next reminder should say and when it should first fire.
class ReminderPlan {
  const ReminderPlan({
    required this.title,
    required this.body,
    required this.firstAt,
    required this.weekly,
  });
  final String title;
  final String body;
  final DateTime firstAt;
  final bool weekly;
}

/// Turns the Reminders settings plus who owes you into one scheduled
/// phone notification. Call [refresh] whenever either could have changed:
/// on app start, when the app comes back, after saving money, and when a
/// reminder setting changes.
class ReminderScheduler {
  ReminderScheduler._();

  static const int reminderId = 1001;

  // Same keys the Reminders screen saves (notifications_screen.dart).
  static const String enabledKey = 'daily_reminder_enabled';
  static const String frequencyKey = 'reminder_frequency';
  static const String timeKey = 'reminder_time';

  /// Weekly reminders go out on Sunday, when most students settle up.
  static const int weeklyDay = DateTime.sunday;

  /// Pure: decides the reminder, or null when there is nothing to say.
  static ReminderPlan? plan({
    required bool enabled,
    required bool weekly,
    required int hour,
    required int minute,
    required DuesSummary dues,
    required DateTime now,
  }) {
    if (!enabled || dues.isEmpty) return null;

    final top = dues.debtors.first;
    final others = dues.debtors.length - 1;
    final body = others == 0
        ? '${top.name} owes you ${formatRs(top.amount)}. Tap to send a friendly reminder.'
        : '${top.name} owes you ${formatRs(top.amount)}, and ${others == 1 ? '1 other person' : '$others others'} '
            'owe you more. ${formatRs(dues.total)} in total.';

    return ReminderPlan(
      title: 'Time to collect your udhaar',
      body: body,
      firstAt: nextAt(now: now, hour: hour, minute: minute, weekly: weekly),
      weekly: weekly,
    );
  }

  /// Next moment at [hour]:[minute] after [now]; for weekly, also on Sunday.
  /// Uses calendar date arithmetic (not Duration(days: ...)) so local clock
  /// time doesn't drift across DST transitions.
  static DateTime nextAt({
    required DateTime now,
    required int hour,
    required int minute,
    required bool weekly,
  }) {
    var at = DateTime(now.year, now.month, now.day, hour, minute);
    if (weekly) {
      final daysAhead = (weeklyDay - at.weekday) % 7;
      at = DateTime(now.year, now.month, now.day + daysAhead, hour, minute);
      if (!at.isAfter(now)) {
        at = DateTime(now.year, now.month, now.day + daysAhead + 7, hour, minute);
      }
    } else if (!at.isAfter(now)) {
      at = DateTime(now.year, now.month, now.day + 1, hour, minute);
    }
    return at;
  }

  /// Reads settings and dues, then schedules or cancels the reminder.
  static Future<void> refresh() async {
    final service = NotificationService.instance;
    if (!service.isSupported) return;
    try {
      final enabled = await AppSettingsStore.read(enabledKey) == 'true';
      final weekly = await AppSettingsStore.read(frequencyKey) == 'weekly';
      final time = (await AppSettingsStore.read(timeKey)) ?? '21:00';
      final parts = time.split(':');
      final hour = (int.tryParse(parts.first) ?? 21).clamp(0, 23);
      final minute =
          (parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0).clamp(0, 59);

      final next = plan(
        enabled: enabled,
        weekly: weekly,
        hour: hour,
        minute: minute,
        dues: enabled ? await ActivityFeed.duesSummary() : const DuesSummary([]),
        now: DateTime.now(),
      );

      await service.cancel(reminderId);
      if (next != null) {
        await service.scheduleRepeating(
          id: reminderId,
          title: next.title,
          body: next.body,
          firstAt: next.firstAt,
          weekly: next.weekly,
        );
      }
    } catch (e) {
      debugPrint('Could not schedule reminder: $e');
    }
  }
}

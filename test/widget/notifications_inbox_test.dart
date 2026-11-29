import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dolo/core/notifications/notification_store.dart';
import 'package:dolo/core/theme/app_theme.dart';
import 'package:dolo/features/notifications/presentation/providers/notifications_provider.dart';
import 'package:dolo/features/notifications/presentation/screens/notifications_inbox_screen.dart';
import 'package:dolo/features/notifications/presentation/widgets/notification_bell.dart';

Widget _app(Widget home, List<AppNotification> items) => ProviderScope(
      overrides: [
        notificationsProvider.overrideWith((ref) async => items),
        unreadNotificationsProvider
            .overrideWith((ref) async => items.where((n) => !n.isRead).length),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: home),
    );

void main() {
  final now = DateTime.now();
  final items = [
    AppNotification(
      id: 1,
      kind: NotificationKind.groupExpense,
      title: 'New expense in Hostel Gang',
      body: 'Bilal added Biryani for Rs 1,500. Your share is Rs 500.',
      createdAt: now.subtract(const Duration(minutes: 5)),
      groupId: 'g1',
    ),
    AppNotification(
      id: 2,
      kind: NotificationKind.overdue,
      title: 'Sheeda still owes you Rs 600',
      body: 'Pending for 10 days. Send a friendly reminder on WhatsApp.',
      createdAt: now.subtract(const Duration(days: 3)),
      contactId: 'sheeda',
      readAt: now,
    ),
  ];

  testWidgets('Inbox groups items by day and offers Mark all read',
      (tester) async {
    await tester.pumpWidget(_app(const NotificationsInboxScreen(), items));
    await tester.pumpAndSettle();

    expect(find.text('Notifications'), findsOneWidget);
    expect(find.text('TODAY'), findsOneWidget);
    expect(find.text('THIS WEEK'), findsOneWidget);
    expect(find.text('New expense in Hostel Gang'), findsOneWidget);
    expect(find.text('Sheeda still owes you Rs 600'), findsOneWidget);
    expect(find.text('Mark all read'), findsOneWidget);
  });

  testWidgets('Empty inbox says you are all caught up', (tester) async {
    await tester.pumpWidget(_app(const NotificationsInboxScreen(), const []));
    await tester.pumpAndSettle();

    expect(find.text("You're all caught up"), findsOneWidget);
    expect(find.text('Mark all read'), findsNothing);
  });

  testWidgets('Bell shows the unread count', (tester) async {
    await tester.pumpWidget(_app(
      const Scaffold(body: Center(child: NotificationBell())),
      items,
    ));
    await tester.pumpAndSettle();

    expect(find.text('1'), findsOneWidget);
    expect(find.bySemanticsLabel('Notifications, 1 unread'), findsOneWidget);
  });
}

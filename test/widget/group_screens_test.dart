import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dolo/features/groups/presentation/screens/group_detail_screen.dart';
import 'package:dolo/features/groups/presentation/screens/new_group_screen.dart';

void main() {
  testWidgets('GroupDetailScreen shows tabs, actions and Add expense', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(home: GroupDetailScreen(groupId: 'missing_group')),
      ),
    );
    await tester.pumpAndSettle();

    // No sample data any more: an unknown group shows an empty screen.
    expect(find.text('Hostel Gang'), findsNothing);

    expect(find.text('Expenses'), findsOneWidget);
    expect(find.text('Balances'), findsOneWidget);
    expect(find.text('Members'), findsOneWidget);
    expect(find.text('Remind on WhatsApp'), findsOneWidget);
    expect(find.byKey(const ValueKey('group_add_expense')), findsOneWidget);
  });

  testWidgets('NewGroupScreen starts empty with just you', (tester) async {
    await tester.pumpWidget(
      const ProviderScope(child: MaterialApp(home: NewGroupScreen())),
    );
    await tester.pumpAndSettle();

    expect(find.text('New group'), findsOneWidget);
    expect(find.text('GROUP NAME'), findsOneWidget);
    expect(find.text('MEMBERS AND NICKNAMES'), findsOneWidget);
    expect(find.text('Group name (Hostel Gang, Flat 402...)'), findsOneWidget);

    // No pre-filled friends.
    expect(find.text('Sheeda'), findsNothing);
    expect(find.text('Kaptaan'), findsNothing);

    expect(find.text('+ Invite via WhatsApp'), findsOneWidget);
    expect(find.text('Create group'), findsOneWidget);
  });
}

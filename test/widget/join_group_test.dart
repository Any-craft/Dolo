import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dolo/core/theme/app_theme.dart';
import 'package:dolo/features/groups/presentation/screens/groups_list_screen.dart';
import 'package:dolo/features/groups/presentation/screens/join_group_screen.dart';

Widget _app(Widget home) => ProviderScope(
      child: MaterialApp(theme: AppTheme.light(), home: home),
    );

void main() {
  testWidgets('Join screen upper-cases the code and explains a bad one',
      (tester) async {
    await tester.pumpWidget(_app(const JoinGroupScreen()));
    await tester.pumpAndSettle();

    expect(find.text('Enter the invite code'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('join_code')), 'ab1');
    await tester.pumpAndSettle();
    expect(find.text('AB1'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('join_button')));
    await tester.pumpAndSettle();
    expect(find.text('Enter the full invite code'), findsOneWidget);
  });

  testWidgets('Groups has a Join button that opens the Join screen',
      (tester) async {
    await tester.pumpWidget(_app(const GroupsListScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('groups_join')));
    await tester.pumpAndSettle();
    expect(find.text('Join a group'), findsOneWidget);
  });
}


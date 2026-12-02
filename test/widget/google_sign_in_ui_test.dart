import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dolo/core/sync/group_cloud.dart';
import 'package:dolo/core/theme/app_theme.dart';
import 'package:dolo/features/groups/presentation/widgets/group_sign_in.dart';
import 'package:dolo/features/groups/presentation/widgets/invite_sheet.dart';

// No Supabase in tests, so nobody is signed in.
void main() {
  testWidgets('Invite asks you to continue with Google first', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: InviteSheet(groupId: 'g1', groupName: 'Hostel'),
        ),
      ),
    ));
    await tester.pumpAndSettle();

    expect(find.text('Invite friends to Hostel'), findsOneWidget);
    expect(find.byKey(const ValueKey('invite_sign_in')), findsOneWidget);
    expect(find.byKey(const ValueKey('invite_code')), findsNothing);
  });

  testWidgets('Groups card offers Google sign-in', (tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.light(),
      home: const Scaffold(body: GroupSignInCard()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Continue with Google'), findsOneWidget);
    expect(find.textContaining('Sign in with Google'), findsOneWidget);
  });

  test('sharing a group needs Google sign-in (or a configured server)', () async {
    final err = await GroupCloud.ensureShared('g1');
    expect(err, isNotNull);
  });
}

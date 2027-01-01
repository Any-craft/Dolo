import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dolo/core/theme/app_theme.dart';
import 'package:dolo/features/expense/presentation/providers/add_expense_provider.dart';
import 'package:dolo/features/expense/presentation/screens/add_expense_screen.dart';
import 'package:dolo/features/people/data/people_repository.dart';

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _app({ExpenseTarget? target}) => ProviderScope(
      child: MaterialApp(
        theme: AppTheme.light(),
        home: AddExpenseScreen(target: target),
      ),
    );

void main() {
  testWidgets('Opens empty and asks who the expense is with', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app());
    await tester.pumpAndSettle();

    expect(find.text('New expense'), findsOneWidget);
    expect(find.text('Choose who'), findsOneWidget);
    expect(find.text('Choose a friend or group to split this with'), findsOneWidget);
    // No mock data.
    expect(find.text('Sheeda'), findsNothing);
    expect(find.text('Dinner at Bundu Khan'), findsNothing);

    for (final t in ['Equal', 'Exact', 'Percent', 'Tally']) {
      expect(find.text(t), findsOneWidget);
    }
    for (final c in ['Food', 'Hostel', 'Fuel', 'Printouts', 'Udhar']) {
      expect(find.text(c), findsOneWidget);
    }
    expect(find.text('Save expense'), findsOneWidget);
  });

  testWidgets('With a friend: equal split shows shares and the status line',
      (tester) async {
    _phone(tester);
    const sheeda = Person(id: 'c_sheeda', name: 'Sheeda', initials: 'SH');
    await tester.pumpWidget(_app(target: ExpenseTarget.person(sheeda)));
    await tester.pumpAndSettle();

    expect(find.text('With Sheeda'), findsOneWidget);
    expect(find.text('Paid by You'), findsOneWidget);
    expect(find.text('Enter an amount'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('expense_amount')), '1001');
    await tester.pumpAndSettle();

    // Odd rupee goes to the payer (you).
    expect(find.text('Rs 501'), findsOneWidget);
    expect(find.text('Rs 500'), findsOneWidget);
    expect(find.text('Split adds up'), findsOneWidget);
  });

  testWidgets('Exact split tells you what is left to assign', (tester) async {
    _phone(tester);
    const sheeda = Person(id: 'c_sheeda', name: 'Sheeda', initials: 'SH');
    await tester.pumpWidget(_app(target: ExpenseTarget.person(sheeda)));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('expense_amount')), '1000');
    await tester.tap(find.text('Exact'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(const ValueKey('exact_c_sheeda')), '700');
    await tester.pumpAndSettle();
    expect(find.text('Rs 300 left to assign'), findsOneWidget);

    await tester.enterText(find.byKey(const ValueKey('exact_user_self')), '300');
    await tester.pumpAndSettle();
    expect(find.text('Split adds up'), findsOneWidget);
  });

  testWidgets('Personal expense hides split controls and payer chip',
      (tester) async {
    _phone(tester);
    await tester.pumpWidget(_app(target: ExpenseTarget.personal()));
    await tester.pumpAndSettle();

    expect(find.text('Personal expense'), findsOneWidget);
    expect(find.byKey(const ValueKey('expense_payer')), findsNothing);
    expect(find.text('Equal'), findsNothing);
    expect(find.text('Save expense'), findsOneWidget);
  });
}

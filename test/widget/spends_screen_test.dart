import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dolo/core/theme/app_theme.dart';
import 'package:dolo/features/settlement/presentation/screens/spends_screen.dart';

Widget _app(Map<String, int> spends, int? budget) => ProviderScope(
      overrides: [
        spendsCategoryProvider.overrideWith((ref) async => spends),
        monthlyBudgetProvider.overrideWith((ref) async => budget),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const SpendsScreen()),
    );

void main() {
  testWidgets('Shows your spend, budget headroom and categories',
      (tester) async {
    await tester.pumpWidget(_app({'Food': 900, 'Hostel': 3000}, 6000));
    await tester.pumpAndSettle();

    expect(find.text('Month'), findsOneWidget);
    expect(find.text('Rs 2,100 under budget'), findsOneWidget);
    expect(find.text('Rs 3,900 of Rs 6,000 this month'), findsOneWidget);
    expect(find.text('You spent Rs 3,900'), findsOneWidget);
    expect(find.text('Rs 900 · 23%'), findsOneWidget);
  });

  testWidgets('Over budget', (tester) async {
    await tester.pumpWidget(_app({'Food': 1500}, 1000));
    await tester.pumpAndSettle();
    expect(find.text('Rs 500 over budget'), findsOneWidget);
  });

  testWidgets('No budget and nothing spent', (tester) async {
    await tester.pumpWidget(_app({}, null));
    await tester.pumpAndSettle();
    expect(find.text('Set budget'), findsOneWidget);
    expect(find.text('No spending this month'), findsOneWidget);
  });

  testWidgets('Budget card is only on the Month view', (tester) async {
    await tester.pumpWidget(_app({'Food': 500}, 1000));
    await tester.pumpAndSettle();
    expect(find.text('Rs 500 under budget'), findsOneWidget);

    await tester.tap(find.text('Week'));
    await tester.pumpAndSettle();
    expect(find.text('Rs 500 under budget'), findsNothing);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dolo/core/database/app_database.dart';
import 'package:dolo/core/theme/app_theme.dart';
import 'package:dolo/features/profile/presentation/providers/profile_provider.dart';
import 'package:dolo/features/settlement/presentation/screens/profile_screen.dart';

// Minimal valid 1x1 transparent PNG.
final _tinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
);

class _SeededProfile extends UserProfileNotifier {
  _SeededProfile(UserProfile initial) : super(AppDatabase.instance) {
    state = initial;
  }

  @override
  Future<void> setRaastQrImagePath(String path) async {
    state = state.copyWith(raastQrImagePath: path.trim());
  }
}

void main() {
  testWidgets(
      'Raast ID without imported QR image shows Copy + Import buttons',
      (tester) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));

    await tester.pumpWidget(ProviderScope(
      overrides: [
        userProfileProvider.overrideWith(
          (_) => _SeededProfile(
            const UserProfile(name: 'Ali', raastId: '03001234567'),
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const ProfileScreen(),
      ),
    ));

    expect(find.byType(Image), findsNothing);
    expect(find.text('Copy Raast ID'), findsOneWidget);
    expect(find.text('Import QR'), findsOneWidget);

    await tester.tap(find.text('Copy Raast ID'));
    await tester.pump();
    expect(copiedText, '03001234567');
  });

  testWidgets('Saved QR image renders and Remove QR deletes it',
      (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('dolo_qr_test_');
    final qrFile = File('${tempDir.path}/qr.png')
      ..writeAsBytesSync(_tinyPngBytes);
    addTearDown(() {
      if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
    });

    await tester.pumpWidget(ProviderScope(
      overrides: [
        userProfileProvider.overrideWith(
          (_) => _SeededProfile(
            UserProfile(
              name: 'Ali',
              raastId: '03001234567',
              raastQrImagePath: qrFile.path,
            ),
          ),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const ProfileScreen(),
      ),
    ));

    expect(find.byType(Image), findsOneWidget);
    expect(find.text('Replace QR'), findsOneWidget);
    expect(find.text('Remove QR'), findsOneWidget);

    await tester.ensureVisible(find.text('Remove QR'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove QR'));
    await tester.pump();

    expect(find.byType(Image), findsNothing);
    expect(find.text('Copy Raast ID'), findsOneWidget);
    expect(find.text('Import QR'), findsOneWidget);
  });

  testWidgets('Empty profile shows Import QR and Add Raast ID', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        userProfileProvider.overrideWith(
          (_) => _SeededProfile(const UserProfile()),
        ),
      ],
      child: MaterialApp(
        theme: AppTheme.light(),
        home: const ProfileScreen(),
      ),
    ));

    expect(find.byType(Image), findsNothing);
    expect(find.text('Import QR'), findsOneWidget);
    expect(find.text('Add Raast ID'), findsOneWidget);
  });
}

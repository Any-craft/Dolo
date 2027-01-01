import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:dolo/core/theme/app_theme.dart';
import 'package:dolo/core/update/update_service.dart';
import 'package:dolo/core/widgets/update_available_dialog.dart';

void main() {
  const sampleUpdate = UpdateInfo(
    currentVersion: '1.0.0',
    latestVersion: '1.2.0',
    tagName: 'v1.2.0',
    releaseNotes: '- Faster sync\n- Dark mode contrast fixes',
    downloadUrl:
        'https://github.com/Any-craft/Dolo/releases/download/v1.2.0/Dolo-v1.2.0.apk',
    releaseUrl: 'https://github.com/Any-craft/Dolo/releases/tag/v1.2.0',
  );

  testWidgets('UpdateAvailableDialog renders versions, notes, and actions',
      (tester) async {
    var laterTapped = false;
    var downloadTapped = false;

    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AppTheme.dark(),
          home: Scaffold(
            body: UpdateAvailableDialog(
              info: sampleUpdate,
              onLater: () => laterTapped = true,
              onDownload: () => downloadTapped = true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('Update available'), findsOneWidget);
    expect(find.text('v1.0.0 → v1.2.0'), findsOneWidget);
    expect(find.textContaining('Faster sync'), findsOneWidget);
    expect(find.text('Later'), findsOneWidget);
    expect(find.text('Download Update'), findsOneWidget);

    await tester.tap(find.text('Later'));
    await tester.pump();
    expect(laterTapped, isTrue);

    await tester.tap(find.text('Download Update'));
    await tester.pump();
    expect(downloadTapped, isTrue);
  });
}

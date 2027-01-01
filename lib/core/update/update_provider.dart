import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'update_service.dart';

/// Singleton [UpdateService] provider (overridable in tests).
final updateServiceProvider = Provider<UpdateService>((ref) {
  return UpdateService.instance;
});

/// Normalized installed version string (e.g. `1.0.0`).
final currentAppVersionProvider = FutureProvider<String>((ref) {
  return ref.watch(updateServiceProvider).getCurrentVersion();
});

/// Automatic silent update check (respects dismissed version and fires at most
/// one local notification per new version).
final updateCheckProvider =
    FutureProvider.autoDispose<UpdateCheckResult>((ref) {
  return ref.watch(updateServiceProvider).checkForUpdate(
        respectDismissed: true,
        notifyIfNew: true,
      );
});

/// Manual "Check for Updates" helper that ignores previously dismissed
/// versions so the user always sees an available release.
Future<UpdateCheckResult> checkForUpdatesManually(WidgetRef ref) {
  return ref.read(updateServiceProvider).checkForUpdate(
        respectDismissed: false,
        notifyIfNew: false,
      );
}

/// Persists dismissal of [version] and refreshes [updateCheckProvider].
Future<void> dismissAppUpdate(WidgetRef ref, String version) async {
  await ref.read(updateServiceProvider).dismissVersion(version);
  ref.invalidate(updateCheckProvider);
}

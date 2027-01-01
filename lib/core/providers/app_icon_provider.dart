import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../constants/app_icons_config.dart';
import '../database/app_database.dart';
import '../database/tables.dart';

final appIconProvider = StateNotifierProvider<AppIconNotifier, AppIconOption>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return AppIconNotifier(db);
});

class AppIconNotifier extends StateNotifier<AppIconOption> {
  final AppDatabase _dbHelper;

  AppIconNotifier(this._dbHelper) : super(AppIconsConfig.defaultIcon) {
    _loadSavedIcon();
  }

  Future<void> _loadSavedIcon() async {
    try {
      final db = await _dbHelper.database;
      final results = await db.query(
        DbTables.appSettings,
        where: 'key = ?',
        whereArgs: ['active_app_icon'],
        limit: 1,
      );

      if (results.isNotEmpty) {
        final iconId = results.first['value'] as String?;
        if (iconId != null && mounted) {
          state = AppIconsConfig.getById(iconId);
        }
      }
    } catch (_) {
      // Keep default icon if database query fails or during cold start
    }
  }

  static const MethodChannel _channel = MethodChannel('dolo/app_icon');

  /// Whether this platform can change the home-screen icon (Android only).
  static bool get canChangeLauncherIcon => !kIsWeb && Platform.isAndroid;

  /// Saves the choice and, on Android, switches the home-screen icon.
  /// Returns true if the launcher icon was changed.
  Future<bool> setAppIcon(AppIconOption icon) async {
    state = icon;
    var changed = false;
    if (canChangeLauncherIcon) {
      try {
        changed = await _channel.invokeMethod<bool>('setIcon', {
              'id': icon.id,
              'all': [for (final i in AppIconsConfig.availableIcons) i.id],
            }) ??
            false;
      } catch (_) {
        changed = false;
      }
    }
    try {
      final db = await _dbHelper.database;
      // INSERT OR REPLACE to upsert the single settings row
      await db.rawInsert('''
        INSERT OR REPLACE INTO ${DbTables.appSettings} (key, value)
        VALUES ('active_app_icon', ?)
      ''', [icon.id]);
    } catch (_) {
      // Log or ignore offline persistence error
    }
    return changed;
  }
}

import 'dart:io' show Platform;
import 'dart:ui' show Color;

import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

/// Thin wrapper around flutter_local_notifications.
///
/// Phone notifications only exist on Android and iOS. On web and desktop
/// every call quietly does nothing, so callers never need platform checks.
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  bool _ready = false;

  /// Payload of an inbox notification the user tapped. The start gate listens
  /// and opens the inbox.
  final ValueNotifier<String?> tapped = ValueNotifier<String?>(null);

  /// Set to true when the user taps an "app_update" notification (warm or
  /// cold start). Kept separate from [tapped] so the inbox listener doesn't
  /// hijack update taps.
  final ValueNotifier<bool> updateTapped = ValueNotifier<bool>(false);

  static const String inboxPayload = 'inbox';
  static const String updatePayload = 'app_update';
  static const int updateNotificationId = 1002;

  bool get isSupported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static const AndroidNotificationDetails _androidReminder =
      AndroidNotificationDetails(
    'dolo_reminders',
    'Payment reminders',
    channelDescription: 'Daily or weekly nudges about money friends owe you',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
    color: Color(0xFF12B76A),
  );

  static const NotificationDetails _details = NotificationDetails(
    android: _androidReminder,
    iOS: DarwinNotificationDetails(),
  );

  static const AndroidNotificationDetails _androidUpdate =
      AndroidNotificationDetails(
    'dolo_updates',
    'App updates',
    channelDescription: 'Notifications when a new version of Dolo is available',
    importance: Importance.defaultImportance,
    priority: Priority.defaultPriority,
    color: Color(0xFF12B76A),
  );

  static const NotificationDetails _updateDetails = NotificationDetails(
    android: _androidUpdate,
    iOS: DarwinNotificationDetails(),
  );

  void _handlePayload(String? payload) {
    if (payload == updatePayload) {
      updateTapped.value = true;
    } else {
      tapped.value = payload ?? inboxPayload;
    }
  }

  Future<void> init() async {
    if (_ready || !isSupported) return;
    try {
      tzdata.initializeTimeZones();
      try {
        final zone = await FlutterTimezone.getLocalTimezone();
        tz.setLocalLocation(tz.getLocation(zone.identifier));
      } catch (_) {
        tz.setLocalLocation(tz.getLocation('Asia/Karachi'));
      }

      await _plugin.initialize(
        const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          // Ask on iOS only when the user turns reminders on.
          iOS: DarwinInitializationSettings(
            requestAlertPermission: false,
            requestBadgePermission: false,
            requestSoundPermission: false,
          ),
        ),
        onDidReceiveNotificationResponse: (r) => _handlePayload(r.payload),
      );

      // App opened by tapping a notification while it was closed.
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        _handlePayload(launch!.notificationResponse?.payload);
      }
      _ready = true;
    } catch (e) {
      debugPrint('Notifications unavailable: $e');
    }
  }

  /// Shows the system prompt (Android 13+, iOS). Returns true if allowed.
  Future<bool> requestPermission() async {
    if (!isSupported) return false;
    await init();
    try {
      if (Platform.isAndroid) {
        final android = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        return await android?.requestNotificationsPermission() ?? false;
      }
      final ios = _plugin.resolvePlatformSpecificImplementation<
          IOSFlutterLocalNotificationsPlugin>();
      return await ios?.requestPermissions(
              alert: true, badge: true, sound: true) ??
          false;
    } catch (_) {
      return false;
    }
  }

  /// Schedules a repeating reminder starting at [firstAt] (local time),
  /// every day at that time, or every week on that weekday and time.
  Future<void> scheduleRepeating({
    required int id,
    required String title,
    required String body,
    required DateTime firstAt,
    required bool weekly,
  }) async {
    if (!isSupported) return;
    await init();
    if (!_ready) return;
    await _plugin.zonedSchedule(
      id,
      title,
      body,
      tz.TZDateTime.from(firstAt, tz.local),
      _details,
      // Inexact is fine for a money nudge and needs no exact-alarm permission.
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
      matchDateTimeComponents: weekly
          ? DateTimeComponents.dayOfWeekAndTime
          : DateTimeComponents.time,
      payload: inboxPayload,
    );
  }

  /// Shows a one-shot notification informing the user of a new app release.
  Future<void> showUpdateAvailable({
    required String title,
    required String body,
  }) async {
    if (!isSupported) return;
    await init();
    if (!_ready) return;
    await _plugin.show(
      updateNotificationId,
      title,
      body,
      _updateDetails,
      payload: updatePayload,
    );
  }

  Future<void> cancel(int id) async {
    if (!isSupported || !_ready) return;
    await _plugin.cancel(id);
  }
}

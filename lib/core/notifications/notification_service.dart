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

  /// Payload of a notification the user tapped. The main screen listens
  /// and opens the inbox.
  final ValueNotifier<String?> tapped = ValueNotifier<String?>(null);

  static const String inboxPayload = 'inbox';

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
        onDidReceiveNotificationResponse: (r) =>
            tapped.value = r.payload ?? inboxPayload,
      );

      // App opened by tapping a notification while it was closed.
      final launch = await _plugin.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp ?? false) {
        tapped.value = launch!.notificationResponse?.payload ?? inboxPayload;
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

  Future<void> cancel(int id) async {
    if (!isSupported || !_ready) return;
    await _plugin.cancel(id);
  }
}

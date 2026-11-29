import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/database/app_database.dart';
import '../../../core/database/app_settings_store.dart';
import '../../../core/database/tables.dart';
import '../../../core/notifications/notification_service.dart';
import '../../../core/notifications/reminder_scheduler.dart';
import '../../home/presentation/providers/dashboard_provider.dart';
import '../../notifications/presentation/providers/notifications_provider.dart';
import '../../notifications/presentation/screens/notifications_inbox_screen.dart';
import '../../navigation/main_scaffold.dart';
import '../../retention/data/retention_service.dart';
import 'screens/splash_screen.dart';
import 'screens/welcome_screen.dart';

/// `app_settings` key set once the welcome flow is finished.
const String kOnboardingDoneKey = 'onboarding_done';

enum _Phase { splash, welcome, home }

/// What the app shows on launch: the splash animation, then the welcome
/// flow on first run, then the main tabs.
class AppStartGate extends ConsumerStatefulWidget {
  const AppStartGate({super.key});

  @override
  ConsumerState<AppStartGate> createState() => _AppStartGateState();
}

class _AppStartGateState extends ConsumerState<AppStartGate>
    with WidgetsBindingObserver {
  _Phase _phase = _Phase.splash;
  late final Future<bool> _needsWelcome = _checkNeedsWelcome();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    NotificationService.instance.tapped.addListener(_onNotificationTapped);
    NotificationService.instance.init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    NotificationService.instance.tapped.removeListener(_onNotificationTapped);
    super.dispose();
  }

  // Coming back to the app: look for new activity and refresh the reminder.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _phase == _Phase.home) {
      _refreshNotifications();
    }
  }

  void _refreshNotifications() {
    refreshInbox(ref);
    ReminderScheduler.refresh();
  }

  // A tapped notification opens the inbox once the main screen is up.
  void _onNotificationTapped() {
    if (NotificationService.instance.tapped.value == null) return;
    if (_phase != _Phase.home || !mounted) return;
    NotificationService.instance.tapped.value = null;
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const NotificationsInboxScreen()),
    );
  }

  void _enterHome() {
    setState(() => _phase = _Phase.home);
    // Apply the Storage settings (old receipts, trash, settled records),
    // then refresh balances in case anything was removed.
    RetentionService()
        .runScheduledCleanup()
        .then((_) => mounted ? ref.invalidate(dashboardSummaryProvider) : null);
    _refreshNotifications();
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _onNotificationTapped());
  }

  /// First run = the welcome flow was never finished and the user never set
  /// a name (people who already set one in Profile skip it).
  static Future<bool> _checkNeedsWelcome() async {
    final done = await AppSettingsStore.read(kOnboardingDoneKey);
    if (done == 'true') return false;
    try {
      final db = await AppDatabase.instance.database;
      final rows = await db.rawQuery(
        'SELECT name FROM "${DbTables.contacts}" WHERE id = ? LIMIT 1',
        ['user_self'],
      );
      final name = rows.isEmpty ? '' : (rows.first['name'] as String? ?? '');
      final hasName = name.trim().isNotEmpty && name.trim().toLowerCase() != 'you';
      if (hasName) {
        await _markDone();
        return false;
      }
    } catch (_) {
      // Database unavailable: still show the welcome flow.
    }
    return true;
  }

  static Future<void> _markDone() async {
    try {
      await AppSettingsStore.write(kOnboardingDoneKey, 'true');
    } catch (_) {}
  }

  Future<void> _afterSplash() async {
    final needsWelcome = await _needsWelcome;
    if (!mounted) return;
    if (needsWelcome) {
      setState(() => _phase = _Phase.welcome);
    } else {
      _enterHome();
    }
  }

  Future<void> _afterWelcome() async {
    await _markDone();
    // Home greets the user by the name they just entered.
    ref.invalidate(dashboardSummaryProvider);
    if (mounted) _enterHome();
  }

  @override
  Widget build(BuildContext context) {
    // Balances changed (expense saved, settled, synced): update the reminder
    // text and look for inbox items.
    ref.listen(dashboardSummaryProvider, (_, next) {
      if (next.hasValue && _phase == _Phase.home) _refreshNotifications();
    });

    final Widget child = switch (_phase) {
      _Phase.splash => SplashScreen(
          key: const ValueKey('splash'),
          onFinished: _afterSplash,
        ),
      _Phase.welcome => WelcomeScreen(
          key: const ValueKey('welcome'),
          onDone: _afterWelcome,
        ),
      _Phase.home => const MainScaffold(key: ValueKey('home')),
    };

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 450),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      child: child,
    );
  }
}

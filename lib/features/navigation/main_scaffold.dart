import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/config/app_config.dart';
import '../../core/update/update_provider.dart';
import '../../core/update/update_service.dart';
import '../../core/widgets/update_available_dialog.dart';
import '../home/presentation/screens/home_screen.dart';
import '../groups/presentation/screens/groups_list_screen.dart';
import '../settlement/presentation/screens/spends_screen.dart';
import '../settlement/presentation/screens/profile_screen.dart';
import '../expense/presentation/screens/add_expense_screen.dart';
import '../settlement/presentation/screens/settle_up_picker.dart';

class MainScaffold extends ConsumerStatefulWidget {
  const MainScaffold({super.key});

  @override
  ConsumerState<MainScaffold> createState() => _MainScaffoldState();
}

class _MainScaffoldState extends ConsumerState<MainScaffold> {
  int _currentIndex = 0;
  StreamSubscription<void>? _updateTapSub;
  bool _updateDialogOpen = false;

  @override
  void initState() {
    super.initState();
    if (!AppConfig.enableSelfUpdate) return;
    _updateTapSub = UpdateService.updateTapStream.listen((_) {
      _handleUpdateNotificationTap();
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (UpdateService.consumePendingUpdateTap()) {
        _handleUpdateNotificationTap();
      } else {
        _runSilentUpdateCheck();
      }
    });
  }

  @override
  void dispose() {
    _updateTapSub?.cancel();
    super.dispose();
  }

  Future<void> _runSilentUpdateCheck() async {
    try {
      final result = await ref.read(updateCheckProvider.future);
      if (!mounted || _updateDialogOpen) return;
      if (result.hasUpdate && result.update != null) {
        await _presentUpdateDialog(result.update!);
      }
    } catch (_) {
      // Silent launch check never interrupts the user on network/check failure.
    }
  }

  Future<void> _handleUpdateNotificationTap() async {
    if (!mounted || _updateDialogOpen) return;
    try {
      final result = await checkForUpdatesManually(ref);
      if (!mounted || _updateDialogOpen) return;
      if (result.hasUpdate && result.update != null) {
        await _presentUpdateDialog(result.update!);
      }
    } catch (_) {
      // Ignore transient errors when resuming from notification tap.
    }
  }

  Future<void> _presentUpdateDialog(UpdateInfo info) async {
    if (!mounted || _updateDialogOpen) return;
    _updateDialogOpen = true;
    try {
      await UpdateAvailableDialog.show(context, ref, info);
    } finally {
      _updateDialogOpen = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final screens = [
      HomeScreen(
        onAddExpenseTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const AddExpenseScreen()),
          );
        },
        onSettleUpTap: () => SettleUpPicker.show(context),
        onProfileTap: () {
          setState(() => _currentIndex = 3);
        },
        onSpendsTap: () {
          setState(() => _currentIndex = 2);
        },
      ),
      const GroupsListScreen(),
      const SpendsScreen(),
      const ProfileScreen(),
    ];

    return Scaffold(
      body: IndexedStack(
        index: _currentIndex,
        children: screens,
      ),
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: (index) => setState(() => _currentIndex = index),
        type: BottomNavigationBarType.fixed,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.grid_view_rounded),
            label: 'Home',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.group_rounded),
            label: 'Groups',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.pie_chart_rounded),
            label: 'Spends',
          ),
          BottomNavigationBarItem(
            icon: Icon(Icons.person_rounded),
            label: 'Profile',
          ),
        ],
      ),
    );
  }
}
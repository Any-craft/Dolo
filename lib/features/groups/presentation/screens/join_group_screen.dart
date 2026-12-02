import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/sync/group_cloud.dart';
import '../../../../core/sync/sync_service.dart';
import '../widgets/group_sign_in.dart';
import '../../../../core/widgets/dolo_app_bar.dart';
import '../../../home/presentation/providers/dashboard_provider.dart';
import '../providers/group_detail_provider.dart';
import 'group_detail_screen.dart';

/// Join a friend's shared group by typing their invite code.
class JoinGroupScreen extends ConsumerStatefulWidget {
  const JoinGroupScreen({super.key});

  @override
  ConsumerState<JoinGroupScreen> createState() => _JoinGroupScreenState();
}

class _JoinGroupScreenState extends ConsumerState<JoinGroupScreen> {
  final _code = TextEditingController();
  bool _joining = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    if (_joining) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _joining = true;
      _error = null;
    });
    // Joining needs a Google account; ask only if the code looks complete.
    final looksComplete =
        _code.text.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').length >= 6;
    if (looksComplete && SyncService.instance.currentUserId == null) {
      final signedIn = await signInForGroups(context);
      if (!mounted) return;
      if (!signedIn) {
        setState(() => _joining = false);
        return;
      }
    }
    final result = await GroupCloud.join(_code.text);
    if (!mounted) return;
    if (!result.ok) {
      setState(() {
        _joining = false;
        _error = result.error;
      });
      return;
    }
    ref.invalidate(groupsListProvider);
    ref.invalidate(dashboardSummaryProvider);
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => GroupDetailScreen(groupId: result.groupId!)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Scaffold(
      backgroundColor: AppColors.surfaceAlt(isDark),
      appBar: const DoloAppBar(title: 'Join a group'),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: AppColors.selectedFill(isDark),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(Icons.group_add_rounded,
                size: 30, color: AppColors.selectedInk(isDark)),
          ),
          const SizedBox(height: 16),
          Text('Enter the invite code',
              style: AppTypography.screenTitle
                  .copyWith(color: AppColors.ink(isDark), fontSize: 22)),
          const SizedBox(height: 6),
          Text(
            'Ask a friend in the group to tap Invite and send you the code. '
            "You'll see the group's expenses and balances right after joining.",
            style: AppTypography.caption
                .copyWith(color: AppColors.muted(isDark), fontSize: 14, height: 1.5),
          ),
          const SizedBox(height: 22),
          TextField(
            key: const ValueKey('join_code'),
            controller: _code,
            autofocus: true,
            textAlign: TextAlign.center,
            textCapitalization: TextCapitalization.characters,
            maxLength: 8,
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'[A-Za-z0-9]')),
              TextInputFormatter.withFunction(
                (_, v) => v.copyWith(text: v.text.toUpperCase()),
              ),
            ],
            style: AppTypography.heroBalance.copyWith(
              fontSize: 30,
              letterSpacing: 6,
              color: AppColors.ink(isDark),
            ),
            decoration: InputDecoration(
              hintText: '4F9A2C1E',
              hintStyle: AppTypography.heroBalance.copyWith(
                fontSize: 30,
                letterSpacing: 6,
                color: AppColors.muted(isDark).withValues(alpha: 0.4),
              ),
              counterText: '',
              filled: true,
              fillColor: AppColors.surface(isDark),
              errorText: _error,
              errorMaxLines: 3,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: AppColors.border(isDark)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide(color: AppColors.border(isDark)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: const BorderSide(color: AppColors.mint, width: 2),
              ),
            ),
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            onSubmitted: (_) => _join(),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 52,
            child: FilledButton(
              key: const ValueKey('join_button'),
              onPressed: _joining ? null : _join,
              child: _joining
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                    )
                  : const Text('Join group'),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Icon(Icons.lock_outline_rounded, size: 16, color: AppColors.muted(isDark)),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Joining asks you to sign in with Google. Your personal khatas stay on this phone.',
                  style: AppTypography.caption
                      .copyWith(color: AppColors.muted(isDark), fontSize: 12.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

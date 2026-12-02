import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/sync/group_cloud.dart';
import '../../../../core/sync/sync_service.dart';
import 'group_sign_in.dart';

/// "Invite friends": turns the group into a shared one if needed, then shows
/// its invite code with WhatsApp share and copy buttons.
class InviteSheet extends StatefulWidget {
  const InviteSheet({super.key, required this.groupId, required this.groupName});

  final String groupId;
  final String groupName;

  static Future<void> show(BuildContext context,
      {required String groupId, required String groupName}) {
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => InviteSheet(groupId: groupId, groupName: groupName),
    );
  }

  /// The WhatsApp message friends receive.
  static String message(String groupName, String code) =>
      'Join my group *$groupName* on Dolo so we all see the same balances.\n\n'
      'Open Dolo → Groups → Join with code, and enter:\n*$code*';

  @override
  State<InviteSheet> createState() => _InviteSheetState();
}

class _InviteSheetState extends State<InviteSheet> {
  bool _loading = true;
  String? _code;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  bool get _needsSignIn => SyncService.instance.currentUserId == null;

  Future<void> _signInThenLoad() async {
    if (await signInForGroups(context)) _load();
  }

  Future<void> _load() async {
    if (_needsSignIn) {
      setState(() => _loading = false);
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final err = await GroupCloud.ensureShared(widget.groupId);
    String? code;
    if (err == null) code = await GroupCloud.inviteCode(widget.groupId);
    if (!mounted) return;
    setState(() {
      _loading = false;
      _code = code;
      _error = err ??
          (code == null
              ? "This group doesn't have an invite code yet. Ask the person who "
                  'manages Dolo\'s server to run the Phase 2 setup, then try again.'
              : null);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Invite friends to ${widget.groupName}',
                style: AppTypography.screenTitle
                    .copyWith(color: AppColors.ink(isDark), fontSize: 21)),
            const SizedBox(height: 4),
            Text(
              'They enter this code in Dolo to join. Everyone then sees the same expenses and balances.',
              style: AppTypography.caption
                  .copyWith(color: AppColors.muted(isDark), fontSize: 13.5),
            ),
            const SizedBox(height: 20),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 28),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_needsSignIn) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.selectedFill(isDark),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(
                  'To share this group, sign in with Google first. Your personal '
                  'khatas stay on this phone.',
                  style: AppTypography.caption.copyWith(
                      color: AppColors.ink(isDark), fontSize: 13.5),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  key: const ValueKey('invite_sign_in'),
                  onPressed: _signInThenLoad,
                  icon: const Icon(Icons.login_rounded),
                  label: const Text('Continue with Google'),
                ),
              ),
            ] else if (_error != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: isDark ? AppColors.roseGlass : AppColors.roseSquircleBg,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(_error!,
                    style: AppTypography.caption.copyWith(
                        color: AppColors.roseInk(isDark), fontSize: 13.5)),
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton(onPressed: _load, child: const Text('Try again')),
              ),
            ] else ...[
              Container(
                key: const ValueKey('invite_code'),
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 20),
                decoration: BoxDecoration(
                  color: AppColors.selectedFill(isDark),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: AppColors.mint.withValues(alpha: 0.4)),
                ),
                child: Column(
                  children: [
                    Text('INVITE CODE',
                        style: AppTypography.sectionLabel.copyWith(
                            color: AppColors.muted(isDark), fontSize: 11.5)),
                    const SizedBox(height: 6),
                    SelectableText(
                      _code!,
                      style: AppTypography.heroBalance.copyWith(
                        color: AppColors.selectedInk(isDark),
                        fontSize: 34,
                        letterSpacing: 6,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: FilledButton.icon(
                  onPressed: () =>
                      Share.share(InviteSheet.message(widget.groupName, _code!)),
                  icon: const Icon(Icons.share_rounded),
                  label: const Text('Share on WhatsApp'),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: OutlinedButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: _code!));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Invite code copied')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded),
                  label: const Text('Copy code'),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/database/app_settings_store.dart';
import '../../../../core/sync/sync_service.dart';

/// Sign-in for shared ("combined") khatas. Personal khatas never need it.
class GroupAuth {
  GroupAuth._();

  /// Silently creates (or reuses) the anonymous Supabase session.
  /// Returns true when a session exists.
  static Future<bool> signInWithGoogle() async {
    final uid = await SyncService.instance.ensureAnonymousSession();
    return uid != null;
  }

  static const String promptSeenKey = 'group_signin_prompt_seen';

  static Future<bool> promptSeen() async =>
      (await AppSettingsStore.read(promptSeenKey)) == 'true';

  static Future<void> markPromptSeen() async {
    try {
      await AppSettingsStore.write(promptSeenKey, 'true');
    } catch (_) {}
  }
}

/// Sign-in is currently anonymous (no Google account), so the UI talks about
/// turning on group sync rather than signing in with Google.
Future<bool> _turnOnSync(BuildContext context) async {
  final ok = await GroupAuth.signInWithGoogle();
  if (!context.mounted) return ok;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'Group sync is on. Friends in your groups will see the same balances.'
              : "Couldn't turn on group sync. Check your internet and try again.",
        ),
      ),
    );
  return ok;
}

/// Card at the top of the Groups list. Once sync is on it shrinks to a
/// one-line status.
class GroupSignInCard extends StatefulWidget {
  const GroupSignInCard({super.key});

  @override
  State<GroupSignInCard> createState() => _GroupSignInCardState();
}

class _GroupSignInCardState extends State<GroupSignInCard> {
  late Future<String?> _userId = SyncService.instance.storedUserId();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = isDark ? AppColors.textDarkPrimary : AppColors.textLightPrimary;
    final muted = isDark ? AppColors.textDarkMuted : AppColors.textLightMuted;

    return FutureBuilder<String?>(
      future: _userId,
      builder: (context, snap) {
        if (snap.data != null) {
          return Row(
            children: [
              Icon(Icons.cloud_done_outlined,
                  size: 18, color: AppColors.selectedInk(isDark)),
              const SizedBox(width: 8),
              Text(
                'Group sync is on',
                style: AppTypography.caption.copyWith(
                  color: AppColors.selectedInk(isDark),
                  fontWeight: FontWeight.w700,
                  fontSize: 13,
                ),
              ),
            ],
          );
        }
        return _card(context, isDark, primary, muted);
      },
    );
  }

  Widget _card(BuildContext context, bool isDark, Color primary, Color muted) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.selectedFill(isDark),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.mint.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sync_alt_rounded,
                  color: AppColors.selectedInk(isDark), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Share a khata with friends',
                  style: AppTypography.cardTitle.copyWith(
                    color: primary,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Turn on group sync so everyone in a group sees the same balances on their own phone.',
            style: AppTypography.caption.copyWith(color: muted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          _SyncButton(onPressed: () async {
            if (await _turnOnSync(context) && mounted) {
              setState(() => _userId = SyncService.instance.storedUserId());
            }
          }),
        ],
      ),
    );
  }
}

/// Shown the first time someone taps "+ New" on Groups, and by Sync now.
/// "Use on this phone only" runs [onContinueLocal]; turning sync on runs
/// [onSyncOn]. The returned future completes after either choice.
Future<void> showGroupSignInSheet(
  BuildContext context, {
  required VoidCallback onContinueLocal,
  VoidCallback? onSyncOn,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) {
      final isDark = Theme.of(sheetContext).brightness == Brightness.dark;
      final primary =
          isDark ? AppColors.textDarkPrimary : AppColors.textLightPrimary;
      final muted = isDark ? AppColors.textDarkMuted : AppColors.textLightMuted;

      Widget point(IconData icon, String text) => Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Icon(icon, size: 20, color: AppColors.selectedInk(isDark)),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    text,
                    style: AppTypography.bodySemiBold.copyWith(
                      color: primary,
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          );

      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Make it a combined khata?',
                style: AppTypography.screenTitle.copyWith(
                  color: primary,
                  fontSize: 22,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Turning on group sync lets everyone in the group add expenses and see the same totals. No account or password needed.',
                style: AppTypography.caption.copyWith(color: muted, fontSize: 14),
              ),
              const SizedBox(height: 18),
              point(Icons.people_alt_outlined, 'Friends see expenses as you add them'),
              point(Icons.wifi_rounded, 'Needs internet only when syncing'),
              point(Icons.lock_outline_rounded, 'Personal khatas still never leave this phone'),
              const SizedBox(height: 8),
              _SyncButton(onPressed: () async {
                // Keep the sheet open until sync is on, so callers that await
                // this sheet see the result.
                final ok = await _turnOnSync(context);
                if (sheetContext.mounted) Navigator.pop(sheetContext);
                if (ok) onSyncOn?.call();
              }),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: TextButton(
                  onPressed: () {
                    Navigator.pop(sheetContext);
                    onContinueLocal();
                  },
                  child: const Text('Use on this phone only'),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _SyncButton extends StatelessWidget {
  const _SyncButton({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: double.infinity,
      height: 48,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        style: OutlinedButton.styleFrom(
          backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
          foregroundColor:
              isDark ? AppColors.textDarkPrimary : AppColors.textLightPrimary,
          side: BorderSide(
            color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: const Icon(Icons.cloud_sync_outlined, size: 20),
        label: Text(
          'Turn on group sync',
          style: AppTypography.cardTitle.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
      ),
    );
  }
}

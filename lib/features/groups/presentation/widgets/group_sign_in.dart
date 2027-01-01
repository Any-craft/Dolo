import 'package:flutter/material.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../../core/database/app_settings_store.dart';
import '../../../../core/sync/sync_service.dart';

/// Sign-in for shared ("combined") khatas. Personal khatas never need it.
class GroupAuth {
  GroupAuth._();

  /// Signs in with Google (or reuses the existing session).
  /// Returns true when signed in.
  static Future<bool> signInWithGoogle() async =>
      (await SyncService.instance.signInWithGoogle()).ok;

  static const String promptSeenKey = 'group_signin_prompt_seen';

  static Future<bool> promptSeen() async =>
      (await AppSettingsStore.read(promptSeenKey)) == 'true';

  static Future<void> markPromptSeen() async {
    try {
      await AppSettingsStore.write(promptSeenKey, 'true');
    } catch (_) {}
  }
}

/// Signs in with Google and tells the user how it went. Returns true when
/// signed in. Used by the Groups card, the sign-in sheet, Invite and Join.
Future<bool> signInForGroups(BuildContext context) async {
  final result = await SyncService.instance.signInWithGoogle();
  if (!context.mounted) return result.ok;
  final String? message = result.ok
      ? 'Signed in. Your shared groups now sync with friends.'
      : result.redirecting
          ? 'Opening Google sign-in...'
          : result.cancelled
              ? null
              : result.error;
  if (message != null) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }
  return result.ok;
}

Future<bool> _turnOnSync(BuildContext context) => signInForGroups(context);

/// Card at the top of the Groups list. Once sync is on it shrinks to a
/// one-line status.
class GroupSignInCard extends StatefulWidget {
  const GroupSignInCard({super.key});

  @override
  State<GroupSignInCard> createState() => _GroupSignInCardState();
}

class _GroupSignInCardState extends State<GroupSignInCard> {
  late Future<String?> _userId = Future.value(SyncService.instance.currentUserId);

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
              Expanded(
                child: Text(
                  SyncService.instance.currentEmail == null
                      ? 'Group sync is on'
                      : 'Group sync is on · ${SyncService.instance.currentEmail}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.caption.copyWith(
                    color: AppColors.selectedInk(isDark),
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                  ),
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
            'Sign in with Google so everyone in a group sees the same balances on their own phone.',
            style: AppTypography.caption.copyWith(color: muted, fontSize: 13),
          ),
          const SizedBox(height: 12),
          _SyncButton(onPressed: () async {
            if (await _turnOnSync(context) && mounted) {
              setState(() => _userId = Future.value(SyncService.instance.currentUserId));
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
                'Sign in with your Google account so everyone in the group can add expenses and see the same totals. Only needed for shared groups.',
                style: AppTypography.caption.copyWith(color: muted, fontSize: 14),
              ),
              const SizedBox(height: 18),
              point(Icons.people_alt_outlined, 'Friends see expenses as you add them'),
              point(Icons.phonelink_rounded, 'Your groups come back if you change phones'),
              point(Icons.lock_outline_rounded, 'Personal khatas still never leave this phone'),
              const SizedBox(height: 8),
              _SyncButton(onPressed: () async {
                // Keep the sheet open until sync is on, so callers that await
                // this sheet see the result.
                final ok = await _turnOnSync(context);
                if (!sheetContext.mounted) return;
                Navigator.pop(sheetContext);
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
        icon: const Icon(Icons.login_rounded, size: 20),
        label: Text(
          'Continue with Google',
          style: AppTypography.cardTitle.copyWith(
            fontWeight: FontWeight.w700,
            fontSize: 15,
          ),
        ),
      ),
    );
  }
}

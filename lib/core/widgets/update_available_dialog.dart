import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_colors.dart';
import '../constants/app_dimensions.dart';
import '../constants/app_typography.dart';
import '../update/update_provider.dart';
import '../update/update_service.dart';

/// Material 3 dialog prompting the user to download a newer GitHub Release APK.
class UpdateAvailableDialog extends ConsumerWidget {
  const UpdateAvailableDialog({
    super.key,
    required this.info,
    this.onLater,
    this.onDownload,
  });

  final UpdateInfo info;
  final VoidCallback? onLater;
  final VoidCallback? onDownload;

  /// Presents the update dialog and persists dismissal when the user taps Later.
  static Future<void> show(
    BuildContext context,
    WidgetRef ref,
    UpdateInfo info,
  ) {
    return showDialog<void>(
      context: context,
      builder: (dialogContext) => UpdateAvailableDialog(
        info: info,
        onLater: () async {
          Navigator.of(dialogContext).pop();
          await dismissAppUpdate(ref, info.latestVersion);
        },
        onDownload: () => _launchDownload(dialogContext, info),
      ),
    );
  }

  static Future<void> _launchDownload(
    BuildContext context,
    UpdateInfo info,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    final url = UpdateService.isValidApkDownloadUrl(info.downloadUrl)
        ? info.downloadUrl
        : info.releaseUrl;
    final uri = Uri.tryParse(url);
    Navigator.of(context).pop();
    if (uri == null) {
      messenger.showSnackBar(
        const SnackBar(content: Text('Invalid update link.')),
      );
      return;
    }
    try {
      final launched = await launchUrl(
        uri,
        mode: LaunchMode.externalApplication,
      );
      if (!launched) {
        messenger.showSnackBar(
          const SnackBar(
            content: Text('Could not open browser to download update.'),
          ),
        );
      }
    } catch (_) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Could not open browser to download update.'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isDark = context.isDark;
    final notes = info.releaseNotes.trim().isEmpty
        ? 'Bug fixes, security hardening, and performance improvements.'
        : info.releaseNotes.trim();

    return AlertDialog(
      backgroundColor: AppColors.surface(isDark),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
      ),
      title: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: AppColors.selectedFill(isDark),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(
              Icons.system_update_rounded,
              color: AppColors.selectedInk(isDark),
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Update available',
                  style: AppTypography.cardTitle.copyWith(
                    color: AppColors.ink(isDark),
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'v${info.currentVersion} → v${info.latestVersion}',
                  style: AppTypography.caption.copyWith(
                    color: AppColors.selectedInk(isDark),
                    fontWeight: FontWeight.w700,
                    fontSize: 12.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 260),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'WHAT\'S NEW',
                style: AppTypography.sectionLabel.copyWith(
                  color: AppColors.muted(isDark),
                  fontSize: 11,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                notes,
                style: AppTypography.bodySemiBold.copyWith(
                  color: AppColors.ink(isDark),
                  fontWeight: FontWeight.w500,
                  fontSize: 13.5,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: onLater ?? () => Navigator.of(context).pop(),
          child: const Text('Later'),
        ),
        FilledButton.icon(
          onPressed: onDownload ?? () => _launchDownload(context, info),
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.mint,
            foregroundColor: AppColors.textLightPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppDimensions.ctaRadius),
            ),
          ),
          icon: const Icon(Icons.download_rounded, size: 18),
          label: const Text(
            'Download Update',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    );
  }
}

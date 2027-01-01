import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:dolo/core/widgets/dolo_app_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_dimensions.dart';
import '../../../../core/constants/app_typography.dart';
import '../../presentation/providers/profile_provider.dart';
import '../../../trash/presentation/screens/trash_screen.dart';
import '../../../settings/presentation/screens/storage_sync_screen.dart';
import '../../../settings/presentation/screens/notifications_screen.dart';
import '../../../settings/presentation/screens/appearance_screen.dart';

const String _qrCompatNotice =
    'Note: Some personal wallet QRs (like JazzCash) may only work inside the '
    'same app and not across all banks via Raast. If JazzCash shows "- null", '
    'update or re-login to JazzCash for a fresh QR — or share your Raast ID / IBAN. '
    'SadaPay does not show a built-in personal QR, and Easypaisa / NayaPay '
    'gallery scans can vary by bank app.';
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final profile = ref.watch(profileProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final String name = profile.name;
    final String phone = profile.phone;
    final String raastId = profile.raastId.trim();
    final String raastQrImagePath = profile.raastQrImagePath.trim();
    final bool hasQrImage =
        raastQrImagePath.isNotEmpty && File(raastQrImagePath).existsSync();
    final String bankName = profile.bankName;
    final String avatarInitial =
        name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'U';

    return Scaffold(
      backgroundColor:
          isDark ? AppColors.darkBackground : AppColors.lightBackground,
      // Editing lives on the profile card's pencil button.
      appBar: const DoloAppBar(
        title: 'Profile & Pay Me QR',
        subtitle: 'Your details, QR and settings',
        automaticallyImplyLeading: false,
      ),
      body: SingleChildScrollView(
        padding:
            const EdgeInsets.all(AppDimensions.screenHorizontalPadding),
        child: Column(
          children: [
            // ── Profile header ───────────────────────────────────────
            _ProfileHero(
              initials: _initials(name, fallback: avatarInitial),
              name: name.trim().isNotEmpty && name.trim().toLowerCase() != 'you'
                  ? name.trim()
                  : 'Add your name',
              phone: phone.isNotEmpty ? phone : 'Add your WhatsApp number',
              onEdit: () => _navigateToEditProfile(context, ref),
            ),
            const SizedBox(height: 16),

            // ── Pay Me QR Card ────────────────────────────────────────
            _Card(
              isDark: isDark,
              child: Column(
                children: [
                  const Text(
                    'PAY ME QR',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                      color: AppColors.textLightMuted,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Display the user's own cropped bank/wallet QR image directly
                  // (works with every wallet and avoids ML Kit decoding issues).
                  // Never fabricate a `raast:<id>` QR, since bank apps ignore it.
                  if (hasQrImage) ...[
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius:
                            BorderRadius.circular(AppDimensions.cardRadius),
                        border: Border.all(
                            color: AppColors.lightBorder, width: 1.5),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Image.file(
                          File(raastQrImagePath),
                          width: 210,
                          height: 210,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ),
                    if (raastId.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        'Raast ID: $raastId',
                        style: const TextStyle(
                            fontWeight: FontWeight.w600,
                            color: AppColors.textLightMuted,
                            fontSize: 13),
                      ),
                    ],
                    const SizedBox(height: 10),
                    Text(
                      _qrCompatNotice,
                      textAlign: TextAlign.center,
                      style: AppTypography.caption.copyWith(
                        color: AppColors.muted(isDark),
                        fontSize: 11.5,
                        height: 1.35,
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton.icon(
                        onPressed: () => Share.shareXFiles(
                          [XFile(raastQrImagePath)],
                          text: raastId.isNotEmpty
                              ? 'Pay me via Raast: $raastId (Dolo)'
                              : 'Pay me via Raast (Dolo)',
                        ),
                        icon: const Icon(Icons.share_rounded, size: 16),
                        label: const Text('Share QR / Raast ID'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.mint,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                                AppDimensions.ctaRadius),
                          ),
                          elevation: 0,
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        TextButton.icon(
                          onPressed: () => _importRaastQr(context, ref),
                          icon: const Icon(Icons.upload_file_rounded, size: 16),
                          label: const Text('Replace QR'),
                        ),
                        TextButton.icon(
                          onPressed: () =>
                              _removeRaastQr(ref, raastQrImagePath),
                          icon: const Icon(Icons.delete_outline_rounded,
                              size: 16),
                          label: const Text('Remove QR'),
                        ),
                      ],
                    ),
                  ] else if (raastId.isNotEmpty)
                    _NoImportedQr(
                      isDark: isDark,
                      raastId: raastId,
                      onCopy: () => _copyRaastId(context, raastId),
                      onImport: () => _importRaastQr(context, ref),
                    )
                  else
                    _NoRaastId(
                      isDark: isDark,
                      onAdd: () => _navigateToEditProfile(context, ref),
                      onImport: () => _importRaastQr(context, ref),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ── Payment Details Card ──────────────────────────────────
            _Card(
              isDark: isDark,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'PAYMENT DETAILS',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.5,
                      color: AppColors.textLightMuted,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _DetailRow(
                    label: 'Bank / Wallet',
                    value: bankName.isNotEmpty ? bankName : 'Not set',
                    isDark: isDark,
                  ),
                  const SizedBox(height: 8),
                  _DetailRow(
                    label: 'Raast ID / IBAN',
                    value: raastId.isNotEmpty ? raastId : 'Not set',
                    isDark: isDark,
                    onCopy: raastId.isNotEmpty
                        ? () {
                            Clipboard.setData(
                                ClipboardData(text: raastId));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Raast ID copied!'),
                                duration: Duration(seconds: 2),
                              ),
                            );
                          }
                        : null,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // ── Settings Rows ─────────────────────────────────────────
            _Card(
              isDark: isDark,
              child: Column(
                children: [
                  _SettingsRow(
                    icon: Icons.delete_outline_rounded,
                    label: 'Trash',
                    isDark: isDark,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => const TrashScreen()),
                    ),
                  ),
                  // "Group Nicknames" row hidden until it opens a screen.
                  const Divider(height: 1),
                  _SettingsRow(
                    icon: Icons.notifications_rounded,
                    label: 'Reminders',
                    isDark: isDark,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const NotificationsScreen(),
                      ),
                    ),
                  ),
                  const Divider(height: 1),
                  _SettingsRow(
                    icon: Icons.sync_rounded,
                    label: 'Cloud Sync',
                    isDark: isDark,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                          builder: (_) => const StorageSyncScreen()),
                    ),
                  ),
                  const Divider(height: 1),
                  _SettingsRow(
                    icon: Icons.palette_rounded,
                    label: 'Appearance & App Icon',
                    isDark: isDark,
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const AppearanceScreen(),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 32),
          ],
        ),
      ),
    );
  }

  void _copyRaastId(BuildContext context, String raastId) {
    Clipboard.setData(ClipboardData(text: raastId));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Raast ID copied!'),
        duration: Duration(seconds: 2),
      ),
    );
  }

  Future<void> _removeRaastQr(WidgetRef ref, String oldPath) async {
    await ref.read(profileProvider.notifier).setRaastQrImagePath('');
    if (oldPath.isNotEmpty) {
      try {
        final f = File(oldPath);
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
  }

  Future<void> _importRaastQr(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(profileProvider.notifier);
    final oldPath = ref.read(profileProvider).raastQrImagePath;
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null || !context.mounted) return;

    final Uint8List? croppedBytes = await showDialog<Uint8List>(
      context: context,
      builder: (_) => _QrCropDialog(sourcePath: file.path),
    );
    if (croppedBytes == null || croppedBytes.isEmpty) return;

    try {
      final dir = await getApplicationDocumentsDirectory();
      // Unique filename avoids Flutter FileImage cache showing the old QR.
      final newPath =
          '${dir.path}/raast_qr_${DateTime.now().millisecondsSinceEpoch}.png';
      await File(newPath).writeAsBytes(croppedBytes, flush: true);
      await notifier.setRaastQrImagePath(newPath);
      if (oldPath.isNotEmpty && oldPath != newPath) {
        try {
          final old = File(oldPath);
          if (await old.exists()) await old.delete();
        } catch (_) {}
      }
      messenger.showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 6),
          content: Text(
            'QR saved. Note: Personal QRs (e.g. JazzCash, especially if it shows "- null") may not scan in all bank apps — update/re-login JazzCash or share your Raast ID.',
          ),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(content: Text('Could not save QR image: $e')),
      );
    }
  }

  void _navigateToEditProfile(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _EditProfileSheet(ref: ref),
    );
  }
}

// ─── Shared Card Wrapper ─────────────────────────────────────────────────────

class _Card extends StatelessWidget {
  final Widget child;
  final bool isDark;
  const _Card({required this.child, required this.isDark});

  @override
  Widget build(BuildContext context) {
    // A Material (not a decorated Container) so ListTile ink splashes in the
    // settings rows paint on the card instead of being hidden behind it.
    return Material(
      color: isDark ? AppColors.darkSurface : AppColors.lightSurface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
        side: BorderSide(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        child: child,
      ),
    );
  }
}

// ─── Detail Row ───────────────────────────────────────────────────────────────

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;
  final bool isDark;
  final VoidCallback? onCopy;
  const _DetailRow(
      {required this.label,
      required this.value,
      required this.isDark,
      this.onCopy});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(label,
            style: const TextStyle(color: AppColors.textLightMuted)),
        Row(
          children: [
            Text(
              value,
              style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: isDark
                      ? AppColors.textDarkPrimary
                      : AppColors.textLightPrimary),
            ),
            if (onCopy != null) ...[
              const SizedBox(width: 6),
              GestureDetector(
                onTap: onCopy,
                child: const Icon(Icons.copy_rounded,
                    size: 14, color: AppColors.textLightMuted),
              ),
            ],
          ],
        ),
      ],
    );
  }
}

// ─── Settings Row ────────────────────────────────────────────────────────────

class _SettingsRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isDark;
  final VoidCallback onTap;
  const _SettingsRow(
      {required this.icon,
      required this.label,
      required this.isDark,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: AppColors.selectedFill(isDark),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Icon(icon, color: AppColors.selectedInk(isDark), size: 20),
      ),
      title: Text(
        label,
        style: TextStyle(
            fontWeight: FontWeight.w500,
            color: isDark
                ? AppColors.textDarkPrimary
                : AppColors.textLightPrimary),
      ),
      trailing: const Icon(Icons.chevron_right_rounded,
          color: AppColors.textLightMuted),
      contentPadding: EdgeInsets.zero,
    );
  }
}

// ─── Edit Profile Bottom Sheet ───────────────────────────────────────────────

class _EditProfileSheet extends ConsumerStatefulWidget {
  final WidgetRef ref;
  const _EditProfileSheet({required this.ref});

  @override
  ConsumerState<_EditProfileSheet> createState() =>
      _EditProfileSheetState();
}

class _EditProfileSheetState extends ConsumerState<_EditProfileSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _phoneCtrl;
  late final TextEditingController _raastCtrl;
  late final TextEditingController _bankCtrl;

  @override
  void initState() {
    super.initState();
    final profile = ref.read(profileProvider);
    final rawName = profile.name.trim();
    _nameCtrl = TextEditingController(
      text: rawName.toLowerCase() == 'you' ? '' : rawName,
    );
    _phoneCtrl = TextEditingController(text: profile.phone);
    _raastCtrl = TextEditingController(text: profile.raastId);
    _bankCtrl = TextEditingController(text: profile.bankName);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _raastCtrl.dispose();
    _bankCtrl.dispose();
    super.dispose();
  }

  void _save() {
    ref.read(profileProvider.notifier).updateProfile(
          name: _nameCtrl.text.trim(),
          phone: _phoneCtrl.text.trim(),
          raastId: _raastCtrl.text.trim(),
          bankName: _bankCtrl.text.trim(),
        );
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Container(
        decoration: BoxDecoration(
          color: isDark ? AppColors.darkSurface : Colors.white,
          borderRadius: const BorderRadius.vertical(
              top: Radius.circular(AppDimensions.radiusXL)),
        ),
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Edit Profile',
                style:
                    TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text(
              'Update your details below. Import your bank QR from the Profile card.',
              style: TextStyle(
                  color: AppColors.textLightMuted, fontSize: 13),
            ),
            const SizedBox(height: 20),
            _Field(
              controller: _nameCtrl,
              label: 'Full Name',
              hint: 'Enter your full name',
            ),
            const SizedBox(height: 12),
            _Field(
              controller: _phoneCtrl,
              label: 'Phone (for WhatsApp)',
              hint: 'e.g. 0300 1234567',
              keyboardType: TextInputType.phone,
            ),
            const SizedBox(height: 12),
            _Field(
              controller: _raastCtrl,
              label: 'Raast ID / IBAN',
              hint: 'e.g. 03001234567 or PK...',
              keyboardType: TextInputType.text,
            ),
            const SizedBox(height: 12),
            _Field(
              controller: _bankCtrl,
              label: 'Bank / Wallet',
              hint: 'e.g. SadaPay, JazzCash',
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: AppDimensions.ctaHeight,
              child: ElevatedButton(
                onPressed: _save,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.mint,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(AppDimensions.ctaRadius)),
                  elevation: 0,
                ),
                child: const Text('Save changes',
                    style: TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final String hint;
  final TextInputType keyboardType;
  const _Field({
    required this.controller,
    required this.label,
    this.hint = '',
    this.keyboardType = TextInputType.text,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintStyle: TextStyle(
          color: AppColors.muted(isDark).withValues(alpha: 0.55),
          fontWeight: FontWeight.w400,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppDimensions.radiusMD),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      ),
    );
  }
}

// ─── Profile header and helpers ─────────────────────────────────────────────

String _initials(String name, {required String fallback}) {
  final words = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
  if (words.isEmpty || name.trim().toLowerCase() == 'you') return fallback;
  return words.take(2).map((w) => w[0].toUpperCase()).join();
}

/// Green header card: avatar initials, name, number and an edit button.
class _ProfileHero extends StatelessWidget {
  const _ProfileHero({
    required this.initials,
    required this.name,
    required this.phone,
    required this.onEdit,
  });

  final String initials;
  final String name;
  final String phone;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius + 4),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? const [AppColors.darkCockpitGradientStart, AppColors.darkCockpitGradientEnd]
              : const [AppColors.cockpitGradientStart, AppColors.cockpitGradientEnd],
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 68,
            height: 68,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                  color: Colors.white.withValues(alpha: 0.6), width: 3),
            ),
            child: Text(
              initials,
              style: AppTypography.heroBalance.copyWith(
                fontSize: 26,
                letterSpacing: 0,
                color: AppColors.cockpitGradientEnd,
              ),
            ),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.screenTitle.copyWith(
                    color: AppColors.onCockpit,
                    fontSize: 21,
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    const Icon(Icons.phone_outlined,
                        size: 14, color: AppColors.onCockpitMuted),
                    const SizedBox(width: 5),
                    Expanded(
                      child: Text(
                        phone,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTypography.caption.copyWith(
                          color: AppColors.onCockpitMuted,
                          fontSize: 13.5,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Edit profile',
            onPressed: onEdit,
            style: IconButton.styleFrom(
              backgroundColor: AppColors.glassTriadBg,
              foregroundColor: AppColors.onCockpit,
            ),
            icon: const Icon(Icons.edit_outlined, size: 20),
          ),
        ],
      ),
    );
  }
}

/// Lets the user zoom & drag a bank screenshot so only the QR is saved.
class _QrCropDialog extends StatefulWidget {
  const _QrCropDialog({required this.sourcePath});
  final String sourcePath;

  @override
  State<_QrCropDialog> createState() => _QrCropDialogState();
}

class _QrCropDialogState extends State<_QrCropDialog> {
  final GlobalKey _cropKey = GlobalKey();
  bool _saving = false;

  Future<void> _saveCrop() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final boundary =
          _cropKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) {
        if (mounted) Navigator.pop(context);
        return;
      }
      final ui.Image img = await boundary.toImage(pixelRatio: 3.0);
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (mounted) {
        Navigator.pop(context, byteData?.buffer.asUint8List());
      }
    } catch (_) {
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Dialog(
      backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
      ),
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Crop your QR',
              style: AppTypography.cardTitle.copyWith(
                color: AppColors.ink(isDark),
                fontWeight: FontWeight.w800,
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Pinch to zoom and drag so only the QR fits inside the square.',
              textAlign: TextAlign.center,
              style: AppTypography.caption.copyWith(
                color: AppColors.muted(isDark),
                fontSize: 13,
              ),
            ),
            const SizedBox(height: 16),
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.mint, width: 2),
              ),
              clipBehavior: Clip.antiAlias,
              child: RepaintBoundary(
                key: _cropKey,
                child: SizedBox(
                  width: 240,
                  height: 240,
                  child: ColoredBox(
                    color: Colors.white,
                    child: InteractiveViewer(
                      minScale: 0.8,
                      maxScale: 5.0,
                      boundaryMargin: const EdgeInsets.all(120),
                      child: Image.file(
                        File(widget.sourcePath),
                        fit: BoxFit.contain,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: AppColors.selectedFill(isDark),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(
                _qrCompatNotice,
                style: AppTypography.caption.copyWith(
                  color: AppColors.muted(isDark),
                  fontSize: 11.5,
                  height: 1.35,
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: ElevatedButton(
                    onPressed: _saving ? null : _saveCrop,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.mint,
                      foregroundColor: Colors.white,
                      elevation: 0,
                    ),
                    child: Text(_saving ? 'Saving...' : 'Save QR'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Shown when a Raast ID is set but no real bank QR has been imported yet.
class _NoImportedQr extends StatelessWidget {
  const _NoImportedQr({
    required this.isDark,
    required this.raastId,
    required this.onCopy,
    required this.onImport,
  });

  final bool isDark;
  final String raastId;
  final VoidCallback onCopy;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
      decoration: BoxDecoration(
        color: AppColors.selectedFill(isDark),
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
      ),
      child: Column(
        children: [
          Icon(Icons.qr_code_2_rounded,
              size: 40, color: AppColors.selectedInk(isDark)),
          const SizedBox(height: 8),
          Text(
            'Import your bank QR to show a scannable code',
            textAlign: TextAlign.center,
            style: AppTypography.cardTitle.copyWith(
              color: AppColors.ink(isDark),
              fontWeight: FontWeight.w800,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Raast ID: $raastId',
            textAlign: TextAlign.center,
            style: AppTypography.caption.copyWith(
              color: AppColors.muted(isDark),
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: onCopy,
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: const Text('Copy Raast ID'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.mint,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(AppDimensions.ctaRadius),
                ),
                elevation: 0,
              ),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: onImport,
              icon: const Icon(Icons.upload_file_rounded, size: 16),
              label: const Text('Import QR'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown instead of the QR until a Raast ID is set or a bank QR is imported.
class _NoRaastId extends StatelessWidget {
  const _NoRaastId({
    required this.isDark,
    required this.onAdd,
    required this.onImport,
  });
  final bool isDark;
  final VoidCallback onAdd;
  final VoidCallback onImport;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
      decoration: BoxDecoration(
        color: AppColors.selectedFill(isDark),
        borderRadius: BorderRadius.circular(AppDimensions.cardRadius),
      ),
      child: Column(
        children: [
          Icon(Icons.qr_code_2_rounded,
              size: 44, color: AppColors.selectedInk(isDark)),
          const SizedBox(height: 8),
          Text(
            'Add your Raast ID or import your bank QR',
            textAlign: TextAlign.center,
            style: AppTypography.cardTitle.copyWith(
              color: AppColors.ink(isDark),
              fontWeight: FontWeight.w800,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Import the QR from SadaPay, NayaPay, Easypaisa, JazzCash or your bank app.',
            textAlign: TextAlign.center,
            style: AppTypography.caption
                .copyWith(color: AppColors.muted(isDark), fontSize: 13),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: onImport,
            icon: const Icon(Icons.upload_file_rounded, size: 18),
            label: const Text('Import QR'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: const Text('Add Raast ID'),
          ),
        ],
      ),
    );
  }
}

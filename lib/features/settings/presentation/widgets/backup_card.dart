import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../../../core/backup/backup_service.dart';
import '../../../../core/constants/app_colors.dart';
import '../../../../core/constants/app_typography.dart';
import '../../../groups/presentation/providers/group_detail_provider.dart';
import '../../../home/presentation/providers/dashboard_provider.dart';
import '../../../people/presentation/providers/people_provider.dart';
import '../../../profile/presentation/providers/profile_provider.dart';
import '../../../settlement/presentation/screens/spends_screen.dart';

/// Storage & Sync → Backup and restore (PRD Module 21).
class BackupCard extends ConsumerStatefulWidget {
  const BackupCard({super.key, this.onRestored});

  /// Called after a backup has been successfully restored so parent screens
  /// can reload any locally cached settings.
  final VoidCallback? onRestored;

  @override
  ConsumerState<BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends ConsumerState<BackupCard> {
  bool _busy = false;

  void _snack(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _backup() async {
    final password = await _askPassword(context, confirm: true);
    if (password == null || !mounted) return;
    setState(() => _busy = true);
    try {
      final bytes = await BackupService.encrypt(await BackupService.collect(), password);
      final name = BackupService.fileName();
      // Phones: write a real file so it keeps its name when shared.
      // Web: share_plus downloads the bytes directly.
      final XFile file;
      if (kIsWeb) {
        file = XFile.fromData(bytes, name: name, mimeType: 'application/octet-stream');
      } else {
        final dir = await getTemporaryDirectory();
        final f = File('${dir.path}/$name');
        await f.writeAsBytes(bytes, flush: true);
        file = XFile(f.path, name: name, mimeType: 'application/octet-stream');
      }
      await Share.shareXFiles(
        [file],
        text: 'Dolo backup ($name). Keep it somewhere safe, like Google Drive '
            'or WhatsApp "Message yourself".',
      );
    } catch (_) {
      if (mounted) _snack("Couldn't create the backup. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final picked = await FilePicker.platform.pickFiles(withData: true);
    final bytes = picked?.files.single.bytes;
    if (bytes == null || !mounted) return;

    final password = await _askPassword(context, confirm: false);
    if (password == null || !mounted) return;

    setState(() => _busy = true);
    Map<String, dynamic> backup;
    try {
      backup = await BackupService.decrypt(bytes, password);
    } on BackupException catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        _snack(e.message);
      }
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);

    final s = BackupService.summarize(backup);
    final created = DateTime.tryParse(backup['created_at'] as String? ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Replace everything with this backup?'),
        content: Text(
          '${created == null ? 'This backup' : 'Backup from ${created.day}/${created.month}/${created.year}'} '
          'has ${s.people} people, ${s.groups} groups and ${s.expenses} expenses.\n\n'
          'Everything on this phone now will be replaced. This can\'t be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.rose),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Replace'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _busy = true);
    try {
      await BackupService.restore(backup);
      // Reload everything that shows data.
      ref.invalidate(dashboardSummaryProvider);
      ref.invalidate(peopleProvider);
      ref.invalidate(groupsListProvider);
      ref.invalidate(groupDetailProvider);
      ref.invalidate(spendsCategoryProvider);
      ref.invalidate(userProfileProvider);
      widget.onRestored?.call();
      if (mounted) _snack('Backup restored');
    } on BackupException catch (e) {
      if (mounted) _snack(e.message);
    } catch (_) {
      if (mounted) _snack("Couldn't restore. Nothing was changed.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = context.isDark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.surface(isDark),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border(isDark)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Save a password-protected copy of everything: khatas, groups, '
            'expenses and settings. Restore it on a new phone.',
            style: AppTypography.caption
                .copyWith(color: AppColors.muted(isDark), fontSize: 13.5, height: 1.45),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 50,
            child: FilledButton.icon(
              key: const ValueKey('backup_now'),
              onPressed: _busy ? null : _backup,
              icon: _busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                    )
                  : const Icon(Icons.backup_outlined),
              label: const Text('Back up now'),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: OutlinedButton.icon(
              key: const ValueKey('restore_backup'),
              onPressed: _busy ? null : _restore,
              icon: const Icon(Icons.settings_backup_restore_rounded),
              label: const Text('Restore from a backup'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks for the backup password. With [confirm], asks twice and enforces a
/// minimum length (when creating a backup).
Future<String?> _askPassword(BuildContext context, {required bool confirm}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _PasswordDialog(confirm: confirm),
  );
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog({required this.confirm});
  final bool confirm;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _p1 = TextEditingController();
  final _p2 = TextEditingController();
  String? _error;
  bool _show = false;

  @override
  void dispose() {
    _p1.dispose();
    _p2.dispose();
    super.dispose();
  }

  void _submit() {
    final p = _p1.text;
    if (widget.confirm) {
      if (p.length < 6) {
        setState(() => _error = 'Use at least 6 characters');
        return;
      }
      if (p != _p2.text) {
        setState(() => _error = "The passwords don't match");
        return;
      }
    } else if (p.isEmpty) {
      setState(() => _error = 'Enter the backup password');
      return;
    }
    Navigator.pop(context, p);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.confirm ? 'Protect your backup' : 'Backup password'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.confirm)
              const Padding(
                padding: EdgeInsets.only(bottom: 12),
                child: Text(
                  "You'll need this password to restore. If you forget it, the "
                  "backup can't be opened, not even by us.",
                ),
              ),
            TextField(
              key: const ValueKey('backup_password'),
              controller: _p1,
              autofocus: true,
              obscureText: !_show,
              decoration: InputDecoration(
                labelText: 'Password',
                suffixIcon: IconButton(
                  tooltip: _show ? 'Hide password' : 'Show password',
                  icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                  onPressed: () => setState(() => _show = !_show),
                ),
              ),
              onSubmitted: (_) => widget.confirm ? null : _submit(),
            ),
            if (widget.confirm)
              TextField(
                key: const ValueKey('backup_password_confirm'),
                controller: _p2,
                obscureText: !_show,
                decoration: const InputDecoration(labelText: 'Type it again'),
                onSubmitted: (_) => _submit(),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_error!,
                    style: TextStyle(color: AppColors.roseInk(context.isDark))),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(
          onPressed: _submit,
          child: Text(widget.confirm ? 'Create backup' : 'Open backup'),
        ),
      ],
    );
  }
}

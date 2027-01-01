import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../core/database/app_database.dart';
import '../../../../core/database/tables.dart';

class UserProfile {
  final String name;
  final String phone;
  final String raastId;
  final String raastQrImagePath;
  final String accountTitle;
  final String bankName;
  final String avatarInitials;

  const UserProfile({
    this.name = '',
    this.phone = '',
    this.raastId = '',
    this.raastQrImagePath = '',
    this.accountTitle = '',
    this.bankName = '',
    this.avatarInitials = '',
  });

  UserProfile copyWith({
    String? name,
    String? phone,
    String? raastId,
    String? raastQrImagePath,
    String? accountTitle,
    String? bankName,
    String? avatarInitials,
  }) {
    return UserProfile(
      name: name ?? this.name,
      phone: phone ?? this.phone,
      raastId: raastId ?? this.raastId,
      raastQrImagePath: raastQrImagePath ?? this.raastQrImagePath,
      accountTitle: accountTitle ?? this.accountTitle,
      bankName: bankName ?? this.bankName,
      avatarInitials: avatarInitials ?? this.avatarInitials,
    );
  }
}

final userProfileProvider = StateNotifierProvider<UserProfileNotifier, UserProfile>((ref) {
  final db = ref.watch(appDatabaseProvider);
  return UserProfileNotifier(db);
});

class UserProfileNotifier extends StateNotifier<UserProfile> {
  static const String _raastQrImageKey = 'raast_qr_image_path';
  static const String _bankNameKey = 'user_bank_name';
  final AppDatabase _db;

  UserProfileNotifier(this._db)
      : super(
          const UserProfile(
            name: '',
            phone: '',
            raastId: '',
            raastQrImagePath: '',
            accountTitle: '',
            bankName: '',
            avatarInitials: '',
          ),
        ) {
    _loadProfile();
  }

  Future<void> _loadProfile() async {
    try {
      final db = await _db.database;
      final results = await db.query(
        DbTables.contacts,
        where: 'id = ?',
        whereArgs: ['user_self'],
        limit: 1,
      );
      final settingRows = await db.query(
        DbTables.appSettings,
        where: 'key IN (?, ?)',
        whereArgs: [_raastQrImageKey, _bankNameKey],
      );
      final settings = {
        for (final r in settingRows)
          r['key'] as String: (r['value'] as String? ?? ''),
      };
      final qrPath = settings[_raastQrImageKey] ?? '';
      final bankName = settings[_bankNameKey] ?? '';
      if (!mounted) return;
      if (results.isNotEmpty) {
        final row = results.first;
        final name = row['name'] as String? ?? '';
        final initials = name.length >= 2 ? name.substring(0, 2).toUpperCase() : 'AL';
        state = state.copyWith(
          name: name,
          phone: row['phone'] as String? ?? '',
          raastId: row['raast_id'] as String? ?? '',
          raastQrImagePath: qrPath,
          bankName: bankName,
          accountTitle: name,
          avatarInitials: initials,
        );
      } else if (qrPath.isNotEmpty || bankName.isNotEmpty) {
        state = state.copyWith(
          raastQrImagePath: qrPath,
          bankName: bankName,
        );
      }
    } catch (_) {}
  }

  Future<void> setRaastQrImagePath(String path) async {
    final trimmed = path.trim();
    state = state.copyWith(raastQrImagePath: trimmed);
    try {
      final db = await _db.database;
      await db.rawInsert(
        'INSERT OR REPLACE INTO "${DbTables.appSettings}" (key, value) VALUES (?, ?)',
        [_raastQrImageKey, trimmed],
      );
    } catch (_) {}
  }

  Future<void> updateProfile({
    required String name,
    required String phone,
    required String raastId,
    String bankName = '',
  }) async {
    final initials = name.length >= 2 ? name.substring(0, 2).toUpperCase() : 'AL';
    state = state.copyWith(
      name: name,
      phone: phone,
      raastId: raastId,
      accountTitle: name,
      bankName: bankName,
      avatarInitials: initials,
    );

    try {
      final db = await _db.database;
      await db.update(
        DbTables.contacts,
        {
          'name': name,
          'phone': phone,
          'raast_id': raastId,
          'avatar_initials': initials,
        },
        where: 'id = ?',
        whereArgs: ['user_self'],
      );
      await db.rawInsert(
        'INSERT OR REPLACE INTO "${DbTables.appSettings}" (key, value) VALUES (?, ?)',
        [_bankNameKey, bankName],
      );
    } catch (_) {}
  }
}

/// Convenience alias — used by settlement/profile screens as `profileProvider`.
final profileProvider = userProfileProvider;

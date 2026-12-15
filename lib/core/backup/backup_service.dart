import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../database/tables.dart';

/// Thrown when a backup can't be opened or restored. [message] is shown to
/// the user as-is.
class BackupException implements Exception {
  const BackupException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Password-protected backup of everything on this phone (PRD Module 21).
///
/// The file is JSON: a small header plus the data, encrypted with AES-256-GCM
/// using a key derived from the user's password (PBKDF2-HMAC-SHA256). Nothing
/// is uploaded: the user saves or shares the file wherever they like.
class BackupService {
  BackupService._();

  static const String format = 'dolo-backup';
  static const int version = 1;
  static const int _iterations = 150000;

  /// Tables copied into a backup, in an order that respects references.
  static const List<String> tables = [
    DbTables.contacts,
    DbTables.groups,
    DbTables.groupMembers,
    DbTables.expenses,
    DbTables.expenseSplits,
    DbTables.settlements,
    DbTables.syncJournal,
    DbTables.appSettings,
  ];

  /// Settings that belong to this phone's sign-in, not to the data.
  static const Set<String> _skipSettings = {'supabase_user_id'};

  static final _cipher = AesGcm.with256bits();

  static Pbkdf2 _kdf() => Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: _iterations,
        bits: 256,
      );

  // ── Plain data ───────────────────────────────────────────────────────────

  /// Reads every table into a JSON-friendly map.
  static Future<Map<String, dynamic>> collect() async {
    final db = await AppDatabase.instance.database;
    final data = <String, dynamic>{};
    for (final t in tables) {
      var rows = await db.query(t);
      if (t == DbTables.appSettings) {
        rows = rows.where((r) => !_skipSettings.contains(r['key'])).toList();
      }
      data[t] = rows;
    }
    return {
      'app': 'dolo',
      'version': version,
      'created_at': DateTime.now().toIso8601String(),
      'tables': data,
    };
  }

  /// Counts of the main things in a backup, for the confirmation dialog.
  static ({int people, int groups, int expenses}) summarize(Map<String, dynamic> backup) {
    final t = (backup['tables'] as Map).cast<String, dynamic>();
    int count(String table) => (t[table] as List?)?.length ?? 0;
    return (
      people: (t[DbTables.contacts] as List? ?? const [])
          .where((r) => (r as Map)['id'] != 'user_self')
          .length,
      groups: count(DbTables.groups),
      expenses: count(DbTables.expenses),
    );
  }

  /// Replaces everything on this phone with [backup], in one transaction:
  /// if anything fails, nothing changes.
  static Future<void> restore(Map<String, dynamic> backup) async {
    if (backup['app'] != 'dolo' || backup['tables'] is! Map) {
      throw const BackupException("This isn't a Dolo backup.");
    }
    if ((backup['version'] as num? ?? 0) > version) {
      throw const BackupException(
          'This backup was made by a newer version of Dolo. Update the app first.');
    }
    final data = (backup['tables'] as Map).cast<String, dynamic>();
    final db = await AppDatabase.instance.database;
    await db.transaction((txn) async {
      // Children first when deleting.
      for (final t in tables.reversed) {
        if (t == DbTables.appSettings) {
          await txn.delete(t,
              where: 'key NOT IN (${List.filled(_skipSettings.length, '?').join(',')})',
              whereArgs: _skipSettings.toList());
        } else {
          await txn.delete(t);
        }
      }
      for (final t in tables) {
        final rows = (data[t] as List?) ?? const [];
        for (final r in rows) {
          final row = Map<String, Object?>.from(r as Map);
          if (t == DbTables.appSettings && _skipSettings.contains(row['key'])) {
            continue;
          }
          await txn.insert(t, row, conflictAlgorithm: ConflictAlgorithm.replace);
        }
      }
    });
  }

  // ── Encryption ───────────────────────────────────────────────────────────

  /// Builds the encrypted backup file contents.
  static Future<Uint8List> encrypt(Map<String, dynamic> backup, String password) async {
    final salt = _cipher.newNonce() + _cipher.newNonce(); // 24 random bytes
    final key = await _kdf().deriveKeyFromPassword(password: password, nonce: salt);
    final box = await _cipher.encrypt(
      utf8.encode(jsonEncode(backup)),
      secretKey: key,
    );
    final file = {
      'format': format,
      'version': version,
      'kdf': {'name': 'pbkdf2-sha256', 'iterations': _iterations, 'salt': base64Encode(salt)},
      'cipher': 'aes-256-gcm',
      'nonce': base64Encode(box.nonce),
      'mac': base64Encode(box.mac.bytes),
      'data': base64Encode(box.cipherText),
    };
    return Uint8List.fromList(utf8.encode(jsonEncode(file)));
  }

  /// Opens an encrypted backup file. Throws [BackupException] with a
  /// user-facing message for a wrong password or a broken file.
  static Future<Map<String, dynamic>> decrypt(List<int> bytes, String password) async {
    Map<String, dynamic> file;
    try {
      file = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    } catch (_) {
      throw const BackupException("This file isn't a Dolo backup.");
    }
    if (file['format'] != format) {
      throw const BackupException("This file isn't a Dolo backup.");
    }
    try {
      final kdf = (file['kdf'] as Map).cast<String, dynamic>();
      final key = await Pbkdf2(
        macAlgorithm: Hmac.sha256(),
        iterations: (kdf['iterations'] as num).toInt(),
        bits: 256,
      ).deriveKeyFromPassword(
        password: password,
        nonce: base64Decode(kdf['salt'] as String),
      );
      final clear = await _cipher.decrypt(
        SecretBox(
          base64Decode(file['data'] as String),
          nonce: base64Decode(file['nonce'] as String),
          mac: Mac(base64Decode(file['mac'] as String)),
        ),
        secretKey: key,
      );
      return jsonDecode(utf8.decode(clear)) as Map<String, dynamic>;
    } on SecretBoxAuthenticationError {
      throw const BackupException('Wrong password, or the file is damaged.');
    } catch (_) {
      throw const BackupException("This backup couldn't be opened.");
    }
  }

  /// Suggested file name, e.g. dolo-backup-2026-12-03.dolo
  static String fileName([DateTime? at]) {
    final d = at ?? DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'dolo-backup-${d.year}-${two(d.month)}-${two(d.day)}.dolo';
  }
}

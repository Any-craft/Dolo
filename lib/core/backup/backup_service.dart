import 'dart:convert';
import 'dart:isolate';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart' show kIsWeb, Uint8List;
import 'package:sqflite/sqflite.dart';

import '../contacts/contact_merge.dart';
import '../database/app_database.dart';
import '../database/tables.dart';
import '../notifications/notification_store.dart';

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
  static const int maxKdfIterations = 500000;
  static const int _minKdfIterations = 10000;
  static const String _kdfName = 'pbkdf2-sha256';
  static const String _cipherName = 'aes-256-gcm';

  /// Tables copied into a backup, in an order that respects references.
  static const List<String> tables = [
    DbTables.contacts,
    ContactMerge.aliasTable,
    DbTables.groups,
    DbTables.groupMembers,
    DbTables.expenses,
    DbTables.expenseSplits,
    DbTables.settlements,
    DbTables.syncJournal,
    NotificationStore.table,
    DbTables.appSettings,
  ];

  /// Settings that belong to this phone's sign-in, not to the data.
  static const Set<String> _skipSettings = {
    'supabase_user_id',
    'last_supabase_user_id',
  };

  static Future<void> _ensureOptionalTables(DatabaseExecutor db) async {
    await ContactMerge.ensureAliasTable(db);
    await NotificationStore.ensureTable(db);
  }

  // ── Plain data ───────────────────────────────────────────────────────────

  /// Reads every table into a JSON-friendly map inside a single transaction
  /// so the snapshot is consistent.
  static Future<Map<String, dynamic>> collect() async {
    final db = await AppDatabase.instance.database;
    await _ensureOptionalTables(db);
    final data = await db.transaction((txn) async {
      final out = <String, dynamic>{};
      for (final t in tables) {
        var rows = await txn.query(t);
        if (t == DbTables.appSettings) {
          rows = rows.where((r) => !_skipSettings.contains(r['key'])).toList();
        }
        out[t] = rows;
      }
      return out;
    });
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
    await _ensureOptionalTables(db);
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

  /// Builds the encrypted backup file contents (PBKDF2 runs off the UI isolate
  /// on native platforms).
  static Future<Uint8List> encrypt(Map<String, dynamic> backup, String password) async {
    final plainJson = jsonEncode(backup);
    if (kIsWeb) {
      return _encryptPayload(plainJson, password);
    }
    return Isolate.run(() => _encryptPayload(plainJson, password));
  }

  static Future<Uint8List> _encryptPayload(String plainJson, String password) async {
    final cipher = AesGcm.with256bits();
    final salt = cipher.newNonce() + cipher.newNonce(); // 24 random bytes
    final key = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _iterations,
      bits: 256,
    ).deriveKeyFromPassword(password: password, nonce: salt);
    final box = await cipher.encrypt(
      utf8.encode(plainJson),
      secretKey: key,
    );
    final file = {
      'format': format,
      'version': version,
      'kdf': {'name': _kdfName, 'iterations': _iterations, 'salt': base64Encode(salt)},
      'cipher': _cipherName,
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
    final fileVersion = file['version'];
    if (fileVersion is! int || fileVersion < 1) {
      throw const BackupException("This backup couldn't be opened.");
    }
    if (fileVersion > version) {
      throw const BackupException(
          'This backup was made by a newer version of Dolo. Update the app first.');
    }
    if (file['cipher'] != _cipherName) {
      throw const BackupException("This backup uses an unsupported encryption format.");
    }
    final rawKdf = file['kdf'];
    if (rawKdf is! Map) {
      throw const BackupException("This backup couldn't be opened.");
    }
    final kdf = rawKdf.cast<String, dynamic>();
    if (kdf['name'] != _kdfName) {
      throw const BackupException("This backup uses an unsupported key format.");
    }
    final rawIterations = kdf['iterations'];
    if (rawIterations is! int ||
        rawIterations < _minKdfIterations ||
        rawIterations > maxKdfIterations) {
      throw const BackupException("This backup has an invalid key configuration.");
    }

    final saltB64 = kdf['salt'];
    final nonceB64 = file['nonce'];
    final macB64 = file['mac'];
    final dataB64 = file['data'];
    if (saltB64 is! String ||
        nonceB64 is! String ||
        macB64 is! String ||
        dataB64 is! String) {
      throw const BackupException("This backup couldn't be opened.");
    }

    try {
      final clearJson = kIsWeb
          ? await _decryptPayload(
              password: password,
              iterations: rawIterations,
              saltB64: saltB64,
              nonceB64: nonceB64,
              macB64: macB64,
              dataB64: dataB64,
            )
          : await Isolate.run(() => _decryptPayload(
                password: password,
                iterations: rawIterations,
                saltB64: saltB64,
                nonceB64: nonceB64,
                macB64: macB64,
                dataB64: dataB64,
              ));
      return jsonDecode(clearJson) as Map<String, dynamic>;
    } on SecretBoxAuthenticationError {
      throw const BackupException('Wrong password, or the file is damaged.');
    } on BackupException {
      rethrow;
    } catch (_) {
      throw const BackupException("This backup couldn't be opened.");
    }
  }

  static Future<String> _decryptPayload({
    required String password,
    required int iterations,
    required String saltB64,
    required String nonceB64,
    required String macB64,
    required String dataB64,
  }) async {
    final cipher = AesGcm.with256bits();
    final key = await Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    ).deriveKeyFromPassword(
      password: password,
      nonce: base64Decode(saltB64),
    );
    final clear = await cipher.decrypt(
      SecretBox(
        base64Decode(dataB64),
        nonce: base64Decode(nonceB64),
        mac: Mac(base64Decode(macB64)),
      ),
      secretKey: key,
    );
    return utf8.decode(clear);
  }

  /// Suggested file name, e.g. dolo-backup-2026-12-03.dolo
  static String fileName([DateTime? at]) {
    final d = at ?? DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    return 'dolo-backup-${d.year}-${two(d.month)}-${two(d.day)}.dolo';
  }
}

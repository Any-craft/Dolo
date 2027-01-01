import 'dart:convert';
import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';
import '../config/app_config.dart';
import '../database/app_database.dart';
import '../database/tables.dart';
import '../contacts/contact_merge.dart';
import 'group_cloud.dart';

class SyncResult {
  final bool success;
  final String message;
  final int syncedCount;

  const SyncResult({
    required this.success,
    required this.message,
    this.syncedCount = 0,
  });
}

class SyncService {
  static final SyncService _instance = SyncService._();
  factory SyncService() => _instance;
  static SyncService get instance => _instance;
  SyncService._();

  static const String supabaseUserIdKey = 'supabase_user_id';

  /// Retained across sign-out so offline group edits still translate
  /// `user_self` to the user's real Supabase UID instead of queuing literal
  /// `'user_self'` into `sync_journal`.
  static const String lastSupabaseUserIdKey = 'last_supabase_user_id';

  Future<GoogleSignInResult>? _inFlight;
  Future<SyncResult>? _syncInFlight;
  int _syncGeneration = 0;
  int _activeSyncGeneration = 0;
  bool _googleReady = false;

  bool get isConfigured {
    final url = AppConfig.supabaseUrl;
    final key = AppConfig.supabaseAnonKey;
    return url.isNotEmpty &&
        !url.contains('your-project-id') &&
        !url.contains('placeholder') &&
        key.isNotEmpty &&
        !key.contains('placeholder');
  }

  SupabaseClient? get _client {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  // ── Google sign-in (only for shared groups) ─────────────────────────────
  //
  // Personal khatas never need an account. Sign-in is asked for only when
  // someone shares or joins a group. The account is a Google account, so it
  // comes back after reinstalling or changing phones.

  /// The signed-in Supabase user, if any.
  String? get currentUserId => _client?.auth.currentUser?.id;

  /// The signed-in Google email, for display.
  String? get currentEmail => _client?.auth.currentUser?.email;

  /// Keeps the saved user id in step with Supabase's session (including the
  /// web flow, which finishes after Google redirects back). Call once at
  /// startup, after Supabase.initialize.
  void listenForAuthChanges() {
    final client = _client;
    if (client == null) return;
    final existing = client.auth.currentUser;
    if (existing != null) _saveUserId(existing.id);
    client.auth.onAuthStateChange.listen((data) {
      final user = data.session?.user;
      if (user != null) {
        _saveUserId(user.id);
      } else if (data.event == AuthChangeEvent.signedOut) {
        _clearUserId();
      }
    });
  }

  /// Signs in with Google. Call ONLY when the user shares or joins a group;
  /// private 1-on-1 khata flows must never call this.
  Future<GoogleSignInResult> signInWithGoogle() {
    return _inFlight ??= _signIn().whenComplete(() => _inFlight = null);
  }

  Future<GoogleSignInResult> _signIn() async {
    final client = _client;
    if (client == null || !isConfigured) {
      return const GoogleSignInResult.failed('Group sync is not set up in this build.');
    }
    final existing = client.auth.currentUser;
    if (existing != null && !existing.isAnonymous) {
      await _saveUserId(existing.id);
      return GoogleSignInResult.signedIn(existing.id);
    }

    try {
      if (kIsWeb) {
        // Web: Google's page opens, then sends the browser back to Dolo,
        // where listenForAuthChanges picks up the session.
        await client.auth.signInWithOAuth(
          OAuthProvider.google,
          redirectTo: Uri.base.origin,
        );
        return const GoogleSignInResult.redirecting();
      }

      if (!Platform.isAndroid && !Platform.isIOS) {
        return const GoogleSignInResult.failed(
            'Google sign-in is only supported on Android, iOS, and Web.');
      }

      final webClientId = AppConfig.googleWebClientId;
      if (webClientId.isEmpty) {
        return const GoogleSignInResult.failed(
            'Google sign-in is not set up in this build yet.');
      }
      if (!_googleReady) {
        await GoogleSignIn.instance.initialize(
          serverClientId: webClientId,
          clientId: AppConfig.googleIosClientId.isEmpty
              ? null
              : AppConfig.googleIosClientId,
        );
        _googleReady = true;
      }
      final account = await GoogleSignIn.instance.authenticate();
      final idToken = account.authentication.idToken;
      if (idToken == null) {
        return const GoogleSignInResult.failed("Google didn't confirm the account. Try again.");
      }
      final res = await client.auth.signInWithIdToken(
        provider: OAuthProvider.google,
        idToken: idToken,
      );
      final user = res.user;
      if (user == null) {
        return const GoogleSignInResult.failed("Couldn't sign in. Try again.");
      }
      await _saveUserId(user.id);
      return GoogleSignInResult.signedIn(user.id);
    } on GoogleSignInException catch (e) {
      if (e.code == GoogleSignInExceptionCode.canceled) {
        return const GoogleSignInResult.cancelled();
      }
      debugPrint('Google sign-in failed: ${e.code} ${e.description}');
      final detail = (e.description ?? '').trim();
      final hint = detail.isEmpty ? e.code.name : '${e.code.name}: $detail';
      return GoogleSignInResult.failed(
        "Couldn't sign in with Google ($hint). Try again.",
      );
    } on AuthException catch (e) {
      debugPrint('Supabase sign-in failed: ${e.message}');
      return const GoogleSignInResult.failed("Couldn't sign in. Check your internet and try again.");
    } catch (e) {
      debugPrint('Sign-in failed: $e');
      return const GoogleSignInResult.failed("Couldn't sign in. Check your internet and try again.");
    }
  }

  /// Signs out of group sync. Shared groups stay on this phone but stop
  /// syncing until you sign in again.
  Future<void> signOut() async {
    try {
      await _client?.auth.signOut();
    } catch (_) {}
    if (!kIsWeb && _googleReady) {
      try {
        await GoogleSignIn.instance.signOut();
      } catch (_) {}
    }
    await _clearUserId();
  }

  Future<void> _clearUserId() async {
    try {
      final db = await AppDatabase.instance.database;
      await db.delete(DbTables.appSettings,
          where: 'key = ?', whereArgs: [supabaseUserIdKey]);
    } catch (_) {}
  }

  /// Local-only check. Returns the saved Supabase user id if available,
  /// or falls back to the last signed-in id when [includeLastKnown] is true
  /// (used for translating `user_self` on offline edits after sign-out).
  Future<String?> storedUserId({bool includeLastKnown = false}) async {
    try {
      final db = await AppDatabase.instance.database;
      final rows = await db.rawQuery(
        'SELECT value FROM "${DbTables.appSettings}" WHERE key = ? LIMIT 1',
        [supabaseUserIdKey],
      );
      if (rows.isNotEmpty) {
        final v = rows.first['value'] as String?;
        if (v != null && v.isNotEmpty) return v;
      }
      if (!includeLastKnown) return null;
      final last = await db.rawQuery(
        'SELECT value FROM "${DbTables.appSettings}" WHERE key = ? LIMIT 1',
        [lastSupabaseUserIdKey],
      );
      if (last.isEmpty) return null;
      final v = last.first['value'] as String?;
      return (v != null && v.isNotEmpty) ? v : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _saveUserId(String userId) async {
    try {
      final db = await AppDatabase.instance.database;
      await db.rawInsert(
        'INSERT OR REPLACE INTO "${DbTables.appSettings}" (key, value) VALUES (?, ?)',
        [supabaseUserIdKey, userId],
      );
      await db.rawInsert(
        'INSERT OR REPLACE INTO "${DbTables.appSettings}" (key, value) VALUES (?, ?)',
        [lastSupabaseUserIdKey, userId],
      );
    } catch (_) {}
  }

  /// Synchronize pending local group changes to Supabase and pull remote changes.
  ///
  /// If called while another sync is already in flight, waits for the active
  /// run and triggers a follow-up sync so groups or events added mid-sync
  /// (e.g. via `GroupCloud.join`) are never skipped.
  Future<SyncResult> syncAll() async {
    final neededGeneration = ++_syncGeneration;
    while (true) {
      final inFlight = _syncInFlight;
      if (inFlight != null) {
        if (_activeSyncGeneration >= neededGeneration) {
          return inFlight;
        }
        await inFlight;
        continue;
      }
      final runGeneration = _syncGeneration;
      _activeSyncGeneration = runGeneration;
      final run = _syncAllImpl();
      _syncInFlight = run;
      try {
        return await run;
      } finally {
        if (identical(_syncInFlight, run)) {
          _syncInFlight = null;
        }
      }
    }
  }

  Future<SyncResult> _syncAllImpl() async {
    if (!isConfigured) {
      return const SyncResult(
        success: false,
        message: 'Cloud relay is not configured yet. Add credentials in .env',
        syncedCount: 0,
      );
    }

    final client = _client;
    if (client == null) {
      return const SyncResult(
        success: false,
        message: 'Supabase client is not connected.',
        syncedCount: 0,
      );
    }

    final userId = await storedUserId();
    if (userId == null) {
      return const SyncResult(
        success: false,
        message: 'Sign in required. Cloud sync is only for shared groups.',
        syncedCount: 0,
      );
    }

    try {
      final db = await AppDatabase.instance.database;

      // 1. Fetch all unsynced journal rows (Group changes only)
      final unsyncedRows = await db.query(
        DbTables.syncJournal,
        where: 'is_synced = ?',
        whereArgs: [0],
        orderBy: 'id ASC',
      );

      int syncedCount = 0;

      // 2. Push each change event to Supabase cloud_sync_journal
      for (final row in unsyncedRows) {
        final id = row['id'];
        final eventId = row['event_id'] as String;
        final groupId = row['group_id'] as String;
        final eventType = row['event_type'] as String;
        final payloadRaw = row['payload'] as String;
        final createdAt = row['created_at'] as String;

        Map<String, dynamic> payload;
        try {
          payload = jsonDecode(payloadRaw) as Map<String, dynamic>;
        } catch (_) {
          payload = {'raw': payloadRaw};
        }

        // Belt-and-suspenders: if an event was recorded before sign-in (or
        // after sign-out without a cached UID), translate literal 'user_self'
        // to the signed-in Supabase UID before pushing.
        if (eventType == 'expense_created') {
          payload = _mapPayloadIds(payload, from: _selfId, to: userId);
        } else if (eventType == 'contact_merged' && payload['to'] == _selfId) {
          payload = {...payload, 'to': userId};
        }

        // Insert, skipping events the server already has. A plain upsert
        // would need update permission, which the members-only rules
        // deliberately don't give (the journal is append-only).
        await client.from(remoteTable).upsert({
          'event_id': eventId,
          'group_id': groupId,
          'event_type': eventType,
          'payload': payload,
          'created_at': createdAt,
        }, onConflict: 'event_id', ignoreDuplicates: true);

        // Mark local entry as synced
        await db.update(
          DbTables.syncJournal,
          {'is_synced': 1},
          where: 'id = ?',
          whereArgs: [id],
        );

        syncedCount++;
      }

      // 3. Keep member lists in step: upload friends without Dolo that were
      //    added here, then download everyone's names. Best effort, so a
      //    missing Phase 2 function never blocks expenses from syncing.
      try {
        final shared = await db.query(DbTables.groups,
            columns: ['id'], where: 'cloud_synced = 1');
        for (final g in shared) {
          await GroupCloud.pushOfflineMembers(g['id'] as String);
        }
        await GroupCloud.pullMembers();
      } catch (e) {
        debugPrint('Member sync skipped: $e');
      }

      // 4. Pull other members' events for the shared groups on this device.
      final pulledCount = await _pullRemoteEvents(client, db);

      if (syncedCount == 0 && pulledCount == 0) {
        return const SyncResult(
          success: true,
          message: 'All group changes are in sync',
          syncedCount: 0,
        );
      }

      String plural(int n, String word) => '$n $word${n == 1 ? '' : 's'}';
      final parts = [
        if (syncedCount > 0) 'sent ${plural(syncedCount, 'change')}',
        if (pulledCount > 0) 'received ${plural(pulledCount, 'update')}',
      ];
      return SyncResult(
        success: true,
        message: 'Synced: ${parts.join(', ')}',
        syncedCount: syncedCount,
      );
    } catch (e) {
      debugPrint('SyncService error: $e');
      return const SyncResult(
        success: false,
        message: "Couldn't complete sync. Check your internet and try again.",
        syncedCount: 0,
      );
    }
  }

  /// Supabase table holding the shared append-only event journal.
  static const String remoteTable = 'cloud_sync_journal';
  static const int _pullPageSize = 1000;

  /// Fetches events for every cloud-synced group in paginated chunks and stores
  /// the new ones. Returns how many events were new to this device.
  ///
  /// Fetches the full journal for those groups rather than using a
  /// "since" cursor: `created_at` is client-side, so an event pushed late by
  /// a member who was offline can carry an older timestamp and would be
  /// skipped by a cursor. Duplicates are dropped by the UNIQUE event_id.
  Future<int> _pullRemoteEvents(SupabaseClient client, Database db) async {
    final groupRows = await db.rawQuery(
      'SELECT id FROM "${DbTables.groups}" WHERE cloud_synced = 1',
    );
    if (groupRows.isEmpty) return 0;
    final groupIds = groupRows.map((r) => r['id'] as String).toList();

    var totalInserted = 0;
    var offset = 0;
    while (true) {
      final remote = await client
          .from(remoteTable)
          .select('event_id, group_id, event_type, payload, created_at')
          .inFilter('group_id', groupIds)
          .order('created_at', ascending: true)
          .order('id', ascending: true)
          .range(offset, offset + _pullPageSize - 1);

      final batch = List<Map<String, dynamic>>.from(remote);
      if (batch.isEmpty) break;
      totalInserted += await ingestRemoteEvents(batch);
      if (batch.length < _pullPageSize) break;
      offset += _pullPageSize;
    }

    return totalInserted;
  }

  static const String _selfId = 'user_self';

  /// Stores remote events in the local journal, already marked as synced so
  /// they are never pushed back. For 'expense_created', applies it to local
  /// SQLite expenses and expense_splits tables.
  static Future<int> ingestRemoteEvents(
    List<Map<String, dynamic>> events,
  ) async {
    final db = await AppDatabase.instance.database;
    final ownUid = await instance.storedUserId();
    var inserted = 0;

    for (final e in events) {
      final eventId = (e['event_id'] ?? e['id'])?.toString();
      final groupId = e['group_id']?.toString();
      final type = e['event_type']?.toString();
      if (eventId == null || groupId == null || type == null) continue;

      try {
        final isNew = await db.transaction<bool>((txn) async {
          final dup = await txn.query(
            DbTables.syncJournal,
            columns: ['event_id'],
            where: 'event_id = ?',
            whereArgs: [eventId],
            limit: 1,
          );
          if (dup.isNotEmpty) return false;

          final rawPayload = e['payload'];
          final payload = rawPayload is String
              ? (jsonDecode(rawPayload) as Map<String, dynamic>)
              : Map<String, dynamic>.from(rawPayload as Map);

          await txn.insert(
            DbTables.syncJournal,
            {
              'event_id': eventId,
              'group_id': groupId,
              'event_type': type,
              'payload': jsonEncode(payload),
              'created_at': e['created_at']?.toString() ??
                  DateTime.now().toUtc().toIso8601String(),
              'is_synced': 1,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );

          if (type == 'expense_created') {
            await _applyRemoteExpense(txn, groupId, payload, ownUid);
          } else if (type == 'contact_merged') {
            // Another member merged an offline friend into a real account.
            final from = payload['from']?.toString();
            var to = payload['to']?.toString();
            if (from != null && to != null && from != ownUid) {
              if (ownUid != null && to == ownUid) to = _selfId;
              await ContactMerge.mergeLocal(txn, from: from, to: to);
            }
          }
          return true;
        });

        if (isNew) inserted++;
      } catch (err) {
        debugPrint('Error applying remote event $eventId: $err');
      }
    }
    return inserted;
  }

  static Future<void> _applyRemoteExpense(
    Transaction txn,
    String groupId,
    Map<String, dynamic> wirePayload,
    String? ownUid,
  ) async {
    final p = _mapPayloadIds(wirePayload, from: ownUid, to: _selfId);
    final expenseId = p['expense_id']?.toString() ?? p['id']?.toString();
    final rawPayer = p['payer_id']?.toString();
    final total = (p['total_amount'] as num?)?.toInt();
    if (expenseId == null || rawPayer == null || total == null) return;

    // Offline friends that were merged into a real account count as that
    // account. Two shares that now belong to the same person are added up.
    final payerId = await ContactMerge.resolve(txn, rawPayer);
    final merged = <String, Map<String, dynamic>>{};
    for (final raw in (p['splits'] as List? ?? const [])) {
      final s = Map<String, dynamic>.from(raw as Map);
      final cid = s['contact_id']?.toString();
      if (cid == null) continue;
      final id = await ContactMerge.resolve(txn, cid);
      final prev = merged[id];
      if (prev == null) {
        merged[id] = {...s, 'contact_id': id};
      } else {
        prev['share_amount'] = ((prev['share_amount'] as num?)?.toInt() ?? 0) +
            ((s['share_amount'] as num?)?.toInt() ?? 0);
        prev['is_paid'] = ((prev['is_paid'] as num?)?.toInt() ?? 0) == 1 &&
                ((s['is_paid'] as num?)?.toInt() ?? 0) == 1
            ? 1
            : 0;
      }
    }
    final splits = merged.values.toList();

    for (final id in {payerId, ...splits.map((s) => s['contact_id']?.toString())}) {
      if (id == null || id == _selfId) continue;
      await txn.rawInsert(
        // avatar_color is required; without it INSERT OR IGNORE silently
        // skipped the row. The member sync replaces this placeholder name.
        'INSERT OR IGNORE INTO contacts '
        '(id, name, phone, raast_id, avatar_initials, avatar_color, is_shadow, created_at) '
        "VALUES (?, ?, '', '', ?, '#94A89D', 0, ?)",
        [id, 'Group member', 'GM', DateTime.now().toIso8601String()],
      );
    }

    await txn.insert(
      DbTables.expenses,
      {
        'id': expenseId,
        'group_id': groupId,
        'payer_id': payerId,
        'title': (p['title'] as String?) ?? 'Group Expense',
        'category': (p['category'] as String?) ?? 'Other',
        'total_amount': total,
        'split_mode': (p['split_mode'] as String?) ?? 'equal',
        'payment_method': (p['payment_method'] as String?) ?? 'Cash',
        'is_settled': 0,
        'is_trashed': 0,
        'created_at': (p['created_at'] as String?) ?? DateTime.now().toIso8601String(),
        'receipt_image_path': null,
      },
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );

    for (final s in splits) {
      final contactId = s['contact_id']?.toString();
      if (contactId == null) continue;
      await txn.insert(
        DbTables.expenseSplits,
        {
          'id': s['id']?.toString() ?? '${expenseId}_$contactId',
          'expense_id': expenseId,
          'contact_id': contactId,
          'share_amount': (s['share_amount'] as num?)?.toInt() ?? 0,
          'is_paid': (s['is_paid'] as num?)?.toInt() ?? 0,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    }
  }

  static Map<String, dynamic> _mapPayloadIds(
    Map<String, dynamic> payload, {
    required String? from,
    required String? to,
  }) {
    if (from == null || to == null) return payload;
    String swap(Object? v) => v.toString() == from ? to : v.toString();

    final out = Map<String, dynamic>.from(payload);
    if (out['payer_id'] != null) out['payer_id'] = swap(out['payer_id']);
    if (out['splits'] is List) {
      out['splits'] = [
        for (final s in out['splits'] as List)
          if (s is Map)
            {
              ...Map<String, dynamic>.from(s),
              if (s['contact_id'] != null)
                'contact_id': swap(s['contact_id']),
            },
      ];
    }
    return out;
  }

  /// Record a local group modification in the sync journal for background or manual sync.
  /// (Strict Rule: Private 1-on-1 expenses must NEVER be recorded in sync_journal)
  static Future<void> recordGroupEvent({
    String? eventId,
    required String groupId,
    required String eventType,
    required Map<String, dynamic> payload,
  }) async {
    final cleanGroupId = groupId.trim();
    if (cleanGroupId.isEmpty) {
      throw ArgumentError.value(
        groupId,
        'groupId',
        'A non-empty groupId is required for group sync events.',
      );
    }

    try {
      final db = await AppDatabase.instance.database;
      final now = DateTime.now().toUtc().toIso8601String();
      final ownUid = await instance.storedUserId(includeLastKnown: true);

      final wire = eventType == 'expense_created'
          ? _mapPayloadIds(payload, from: _selfId, to: ownUid)
          : payload;

      final eid = (eventId != null && eventId.trim().isNotEmpty)
          ? eventId.trim()
          : const Uuid().v4();

      await db.insert(
        DbTables.syncJournal,
        {
          'event_id': eid,
          'group_id': cleanGroupId,
          'event_type': eventType,
          'payload': jsonEncode(wire),
          'created_at': now,
          'is_synced': 0,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
    } catch (e) {
      debugPrint('Error recording group sync event: $e');
    }
  }
}

/// Outcome of [SyncService.signInWithGoogle].
class GoogleSignInResult {
  const GoogleSignInResult.signedIn(this.userId)
      : error = null,
        cancelled = false,
        redirecting = false;
  const GoogleSignInResult.failed(this.error)
      : userId = null,
        cancelled = false,
        redirecting = false;
  const GoogleSignInResult.cancelled()
      : userId = null,
        error = null,
        cancelled = true,
        redirecting = false;

  /// Web only: the browser is going to Google and will come back signed in.
  const GoogleSignInResult.redirecting()
      : userId = null,
        error = null,
        cancelled = false,
        redirecting = true;

  final String? userId;
  final String? error;
  final bool cancelled;
  final bool redirecting;
  bool get ok => userId != null;
}

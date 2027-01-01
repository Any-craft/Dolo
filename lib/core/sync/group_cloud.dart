import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../contacts/contact_merge.dart';
import '../database/app_database.dart';
import '../database/tables.dart';
import 'sync_service.dart';

/// Result of joining a group with an invite code.
class JoinResult {
  const JoinResult.ok(this.groupId) : error = null;
  const JoinResult.failed(this.error) : groupId = null;
  final String? groupId;
  final String? error;
  bool get ok => groupId != null;
}

/// Shared-group operations against Supabase: turning a local group into a
/// shared one, invite codes, joining, and keeping member names in step.
///
/// Needs the Phase 2 Supabase setup: an invite_code default on cloud_groups
/// and the add_shadow_member() function (run in the Supabase SQL Editor).
class GroupCloud {
  GroupCloud._();

  static const String _self = 'user_self';
  static const List<String> _palette = [
    '#12B76A', '#818CF8', '#F43F5E', '#F59E0B', '#38BDF8', '#A855F7',
  ];

  static SupabaseClient? get _client {
    try {
      return Supabase.instance.client;
    } catch (_) {
      return null;
    }
  }

  /// Your name as other members see it.
  static Future<String> _myNick(DatabaseExecutor db) async {
    final rows = await db.query(DbTables.contacts,
        columns: ['name'], where: 'id = ?', whereArgs: [_self], limit: 1);
    final name = rows.isEmpty ? '' : (rows.first['name'] as String? ?? '').trim();
    return (name.isEmpty || name.toLowerCase() == 'you') ? 'Friend' : name;
  }

  /// Shown when an action needs Google sign-in first.
  static const String signInNeeded = 'Sign in with Google to share groups.';

  /// Makes a local group shared: creates it in the cloud and uploads its
  /// offline members. You must be signed in with Google first.
  /// Returns an error message, or null.
  static Future<String?> ensureShared(String groupId) async {
    final client = _client;
    if (client == null || !SyncService.instance.isConfigured) {
      return 'Group sync is not set up in this build.';
    }
    if (SyncService.instance.currentUserId == null) return signInNeeded;

    try {
      final db = await AppDatabase.instance.database;
      final g = await db.query(DbTables.groups,
          where: 'id = ?', whereArgs: [groupId], limit: 1);
      if (g.isEmpty) return 'Group not found.';

      if ((g.first['cloud_synced'] as num? ?? 0) != 1) {
        await client.rpc('create_group', params: {
          'gid': groupId,
          'gname': g.first['name'],
          'gicon': g.first['icon'] ?? 'group_work',
          'nick': await _myNick(db),
        });
        await db.update(DbTables.groups, {'cloud_synced': 1},
            where: 'id = ?', whereArgs: [groupId]);
      }
      await pushOfflineMembers(groupId);
      return null;
    } catch (e) {
      debugPrint('ensureShared failed: $e');
      return "Couldn't share this group. Try again.";
    }
  }

  /// Uploads members that only exist on this phone (friends without Dolo),
  /// so everyone in the group sees their names.
  static Future<void> pushOfflineMembers(String groupId) async {
    final client = _client;
    if (client == null) return;
    final db = await AppDatabase.instance.database;
    final rows = await db.rawQuery('''
      SELECT gm.contact_id, gm.nickname, c.is_shadow
      FROM "${DbTables.groupMembers}" gm
      LEFT JOIN "${DbTables.contacts}" c ON c.id = gm.contact_id
      WHERE gm.group_id = ? AND gm.contact_id != ?
    ''', [groupId, _self]);
    for (final r in rows) {
      // Real Dolo users added themselves through join_group.
      if ((r['is_shadow'] as num? ?? 1) != 1) continue;
      try {
        await client.rpc('add_shadow_member', params: {
          'gid': groupId,
          'cid': r['contact_id'],
          'nick': r['nickname'],
        });
      } catch (e) {
        debugPrint('add_shadow_member failed: $e');
      }
    }
  }

  /// The group's invite code, or null if it can't be read (offline, or the
  /// Phase 2 SQL hasn't been run yet).
  static Future<String?> inviteCode(String groupId) async {
    final client = _client;
    if (client == null) return null;
    try {
      final row = await client
          .from('cloud_groups')
          .select('invite_code')
          .eq('id', groupId)
          .maybeSingle();
      final code = row?['invite_code'] as String?;
      return (code == null || code.isEmpty) ? null : code;
    } catch (e) {
      debugPrint('inviteCode failed: $e');
      return null;
    }
  }

  /// Normalizes and validates a group invite code (supports legacy 8-hex,
  /// hardened 12-hex, and 6+ alphanumeric codes). Returns null if invalid.
  static String? normalizeInviteCode(String raw) {
    final clean = raw.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]'), '');
    if (clean.length < 6 || clean.length > 32) return null;
    return clean;
  }

  /// Joins a friend's group with their invite code, then downloads the
  /// group, its members and its expenses.
  static Future<JoinResult> join(String code) async {
    final clean = normalizeInviteCode(code);
    if (clean == null) return const JoinResult.failed('Enter the full invite code');
    final client = _client;
    if (client == null || !SyncService.instance.isConfigured) {
      return const JoinResult.failed('Group sync is not set up in this build.');
    }
    if (SyncService.instance.currentUserId == null) {
      return const JoinResult.failed(signInNeeded);
    }

    try {
      final db = await AppDatabase.instance.database;
      final gid = await client.rpc('join_group', params: {
        'code': clean,
        'nick': await _myNick(db),
      }) as String?;

      if (gid == null || gid.trim().isEmpty) {
        return const JoinResult.failed(
            "That code doesn't match any group. Check it and try again.");
      }

      final g = await client
          .from('cloud_groups')
          .select('id, name, icon, created_at')
          .eq('id', gid)
          .single();
      await db.insert(
        DbTables.groups,
        {
          'id': gid,
          'name': g['name'],
          'icon': g['icon'],
          'created_at': g['created_at']?.toString() ?? DateTime.now().toIso8601String(),
          'cloud_synced': 1,
        },
        conflictAlgorithm: ConflictAlgorithm.ignore,
      );
      await db.update(DbTables.groups, {'cloud_synced': 1},
          where: 'id = ?', whereArgs: [gid]);

      await pullMembers(groupIds: [gid]);
      final syncRes = await SyncService.instance.syncAll();
      if (!syncRes.success) {
        return const JoinResult.failed(
            "Joined the group, but couldn't download its expenses yet. Sync again to load them.");
      }
      return JoinResult.ok(gid);
    } on PostgrestException catch (e) {
      if (e.message.contains('Too many join attempts')) {
        return const JoinResult.failed('Too many join attempts. Try again later.');
      }
      if (e.message.contains('Invite not found')) {
        return const JoinResult.failed("That code doesn't match any group. Check it and try again.");
      }
      debugPrint('join failed: ${e.message}');
      return const JoinResult.failed("Couldn't join the group. Try again.");
    } catch (e) {
      debugPrint('join failed: $e');
      return const JoinResult.failed("Couldn't join the group. Try again.");
    }
  }

  /// Downloads the member list of shared groups and stores each member as a
  /// contact plus a group member, so their names show instead of "Friend".
  /// Your own row maps to "user_self". Returns how many members were new.
  static Future<int> pullMembers({List<String>? groupIds}) async {
    final client = _client;
    if (client == null) return 0;
    final db = await AppDatabase.instance.database;
    final ids = groupIds ??
        [
          for (final r in await db.query(DbTables.groups,
              columns: ['id'], where: 'cloud_synced = 1'))
            r['id'] as String,
        ];
    if (ids.isEmpty) return 0;

    final ownUid = await SyncService.instance.storedUserId();
    final rows = await client
        .from('cloud_group_members')
        .select('group_id, contact_id, nickname, user_id, joined_at')
        .inFilter('group_id', ids);
    return applyMembers(List<Map<String, dynamic>>.from(rows), ownUid: ownUid);
  }

  /// Stores downloaded member rows locally. Split out so it can be tested
  /// without Supabase.
  static Future<int> applyMembers(
    List<Map<String, dynamic>> rows, {
    required String? ownUid,
  }) async {
    final db = await AppDatabase.instance.database;
    var added = 0;
    await db.transaction((txn) async {
      // Offline friends already merged into a real account stay merged,
      // even though their old row is still in the cloud member list.
      final merged = await ContactMerge.mergedIds(txn);
      for (final m in rows) {
        final gid = m['group_id'] as String;
        final userId = m['user_id'] as String?;
        final rawId = m['contact_id'] as String;
        if (merged.contains(rawId)) continue;
        final contactId = (userId != null && userId == ownUid) ? _self : rawId;
        final nick = (m['nickname'] as String?)?.trim();
        final name = (nick == null || nick.isEmpty) ? 'Friend' : nick;

        if (contactId != _self) {
          final inserted = await txn.insert(
            DbTables.contacts,
            {
              'id': contactId,
              'name': name,
              'phone': '',
              'raast_id': '',
              'avatar_initials': _initials(name),
              'avatar_color': _palette[name.toLowerCase().hashCode.abs() % _palette.length],
              'is_shadow': userId == null ? 1 : 0,
              'created_at': DateTime.now().toIso8601String(),
            },
            conflictAlgorithm: ConflictAlgorithm.ignore,
          );
          if (inserted == 0) {
            final isShadow = userId == null ? 1 : 0;
            // Replace placeholder names left by earlier syncs and keep
            // shadow status accurate.
            await txn.update(
              DbTables.contacts,
              {
                'name': name,
                'avatar_initials': _initials(name),
                'is_shadow': isShadow,
              },
              where: "id = ? AND name IN ('Group member', 'Friend', 'Member')",
              whereArgs: [contactId],
            );
            // Refresh is_shadow even if the contact already had a real name.
            await txn.update(
              DbTables.contacts,
              {'is_shadow': isShadow},
              where: 'id = ?',
              whereArgs: [contactId],
            );
          }
        }

        final exists = await txn.query(DbTables.groupMembers,
            columns: ['id'],
            where: 'group_id = ? AND contact_id = ?',
            whereArgs: [gid, contactId],
            limit: 1);
        if (exists.isEmpty) {
          await txn.insert(DbTables.groupMembers, {
            'id': '${gid}_$contactId',
            'group_id': gid,
            'contact_id': contactId,
            'nickname': contactId == _self ? 'You' : name,
            'joined_at': m['joined_at']?.toString() ?? DateTime.now().toIso8601String(),
          });
          added++;
        } else if (contactId != _self) {
          await txn.update(DbTables.groupMembers, {'nickname': name},
              where: 'group_id = ? AND contact_id = ?', whereArgs: [gid, contactId]);
        }
      }
    });
    return added;
  }

  static String _initials(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
    if (parts.isEmpty) return '?';
    if (parts.length == 1) {
      final w = parts.first;
      return w.substring(0, w.length >= 2 ? 2 : 1).toUpperCase();
    }
    return (parts[0][0] + parts[1][0]).toUpperCase();
  }
}


/// Merges offline friend [from] into real member [to], then tells the other
/// phones in every shared group they were in. Sync is attempted right away;
/// if offline, the change goes out with the next sync.
Future<void> mergeContacts({required String from, required String to}) async {
  final groups = await ContactMerge.merge(from: from, to: to);
  if (groups.isEmpty) return;
  final ownUid = await SyncService.instance.storedUserId();
  final wireTo = (to == 'user_self' && ownUid != null) ? ownUid : to;
  for (final g in groups) {
    await SyncService.recordGroupEvent(
      groupId: g,
      eventType: 'contact_merged',
      payload: {'from': from, 'to': wireTo},
    );
  }
  try {
    await SyncService.instance.syncAll();
  } catch (_) {}
}

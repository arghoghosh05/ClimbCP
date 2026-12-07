import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';

abstract interface class AuthRepository {
  Future<bool> signInWithGoogle();
  Future<void> signOut();
  Future<bool> ensureProfile();
}

abstract interface class HandleRepository {
  Future<List<HandleRow>> listHandles();
  Future<void> addHandle(String handle);
  Future<void> removeHandle(String id);
  Future<bool> handleExists(String handle);
  Future<Map<String, dynamic>> startVerification(
    String handleId, {
    String method = 'profile_field',
  });
  Future<Map<String, dynamic>> checkVerification(String handleId);
  Future<Map<String, dynamic>> getSyncStatus(String handleId);
  Future<Map<String, dynamic>> requestSync(String handleId);
  Future<int> submissionsCount(String handleId);
}

abstract interface class TodayRepository {
  Future<List<HandleRow>> verifiedHandles();
  Future<TodaySnapshot> load(String handleId);
  Future<Map<String, dynamic>> getSyncStatus(String handleId);
  Future<Map<String, dynamic>> requestSync(String handleId);
  Future<Map<String, dynamic>> requestLadder(String handleId);
  Future<void> markTodayOpened(String handleId);
  Future<void> touchLastSeen();
}

abstract interface class LookupRepository {
  Future<LookupResult> lookup(String handle);
  Future<List<String>> recentSearches();
  Future<void> rememberSearch(String handle);
}

class SupabaseAuthRepository implements AuthRepository {
  @override
  Future<bool> signInWithGoogle() async {
    return Supabase.instance.client.auth.signInWithOAuth(
      OAuthProvider.google,
      redirectTo: kIsWeb ? null : 'com.climbcp.app://login-callback',
    );
  }

  @override
  Future<void> signOut() => Supabase.instance.client.auth.signOut();

  @override
  Future<bool> ensureProfile() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return false;
    final client = Supabase.instance.client;
    final existing = await client
        .from('profiles')
        .select('id')
        .eq('id', user.id)
        .maybeSingle();
    if (existing != null) return false;
    final timezone = await FlutterTimezone.getLocalTimezone();
    await client.from('profiles').insert({
      'id': user.id,
      'display_name': user.userMetadata?['full_name'] ?? user.email,
      'avatar_url': user.userMetadata?['avatar_url'],
      'tz': timezone,
    });
    return true;
  }
}

class SupabaseHandleRepository implements HandleRepository {
  @override
  Future<List<HandleRow>> listHandles() async {
    final rows = await Supabase.instance.client
        .from('handles')
        .select('id,platform,handle,status')
        .order('created_at');
    return (rows as List<dynamic>)
        .map((row) => HandleRow.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();
  }

  @override
  Future<void> addHandle(String handle) async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) throw const AuthException('Not signed in');
    await Supabase.instance.client.from('handles').insert({
      'user_id': user.id,
      'platform': 'codeforces',
      'handle': handle,
      'status': 'unverified',
      'verified_at': null,
    });
  }

  @override
  Future<void> removeHandle(String id) async {
    final row = await Supabase.instance.client
        .from('handles')
        .select('status')
        .eq('id', id)
        .maybeSingle();
    if (row?['status'] == 'verified') {
      await Supabase.instance.client.rpc(
        'purge_verified_handle',
        params: {'handle_id': id},
      );
    } else {
      await Supabase.instance.client.from('handles').delete().eq('id', id);
    }
  }

  @override
  Future<bool> handleExists(String handle) async {
    final result = await Supabase.instance.client.functions.invoke(
      'lookup-handle',
      body: {'platform': 'codeforces', 'handle': handle},
    );
    final status = result.data is Map
        ? Map<String, dynamic>.from(result.data as Map)['status']
        : jsonDecode(jsonEncode(result.data))['status'];
    return status == 'ok';
  }

  @override
  Future<Map<String, dynamic>> startVerification(
    String handleId, {
    String method = 'profile_field',
  }) async {
    final result = await Supabase.instance.client.functions.invoke(
      'start-verification',
      body: {'handle_id': handleId, 'method': method},
    );
    return Map<String, dynamic>.from(result.data as Map);
  }

  @override
  Future<Map<String, dynamic>> checkVerification(String handleId) async {
    final result = await Supabase.instance.client.functions.invoke(
      'check-verification',
      body: {'handle_id': handleId},
    );
    return Map<String, dynamic>.from(result.data as Map);
  }

  @override
  Future<Map<String, dynamic>> getSyncStatus(String handleId) async {
    final data = await Supabase.instance.client.rpc(
      'get_sync_status',
      params: {'handle_id': handleId},
    );
    return Map<String, dynamic>.from(data as Map);
  }

  @override
  Future<Map<String, dynamic>> requestSync(String handleId) async {
    final data = await Supabase.instance.client.rpc(
      'request_sync',
      params: {'handle_id': handleId},
    );
    return Map<String, dynamic>.from(data as Map);
  }

  @override
  Future<int> submissionsCount(String handleId) async {
    final result = await Supabase.instance.client
        .from('submissions')
        .select('id')
        .eq('handle_id', handleId)
        .count();
    return result.count;
  }
}

class SupabaseTodayRepository implements TodayRepository {
  @override
  Future<List<HandleRow>> verifiedHandles() async {
    final rows = await Supabase.instance.client
        .from('handles')
        .select('id,platform,handle,status')
        .eq('status', 'verified')
        .order('created_at');
    return (rows as List<dynamic>)
        .map((row) => HandleRow.fromJson(Map<String, dynamic>.from(row as Map)))
        .toList();
  }

  @override
  Future<TodaySnapshot> load(String handleId) async {
    final client = Supabase.instance.client;
    final user = client.auth.currentUser;
    if (user == null) throw const AuthException('Not signed in');

    final summary = Map<String, dynamic>.from(
      await client.rpc('get_today_summary', params: {'p_handle_id': handleId})
          as Map,
    );
    final localDate = summary['local_date'] as String;
    final solvedAtLocal = Map<String, dynamic>.from(
      summary['ladder_solved_at_local'] as Map? ?? const {},
    );
    final ladderRows = await client
        .from('daily_ladders')
        .select(
          'slot,problem_key,target_tag,tag2,rating_lo,rating_hi,justification,justification_src,status',
        )
        .eq('handle_id', handleId)
        .eq('day', localDate)
        .order('slot');
    final tagRows = await client
        .from('tag_scores')
        .select(
          'tag,status,attempts,solved,ac_rate,weakness,wa,tle,mle,re,friction14',
        )
        .eq('handle_id', handleId)
        .order('weakness', ascending: false);
    final solveRows = await client
        .from('solves')
        .select('time_to_ac_s')
        .eq('handle_id', handleId);

    final ladders = ladderRows as List<dynamic>;
    final problemKeys = ladders
        .map((row) => (row as Map<String, dynamic>)['problem_key'] as String?)
        .whereType<String>()
        .toSet()
        .toList();
    final problemRows = problemKeys.isEmpty
        ? <dynamic>[]
        : await client
              .from('problems')
              .select('problem_key,name,idx,rating')
              .eq('platform', 'codeforces')
              .inFilter('problem_key', problemKeys);
    final problemByKey = <String, Map<String, dynamic>>{
      for (final row in problemRows)
        (row as Map<String, dynamic>)['problem_key'] as String:
            Map<String, dynamic>.from(row),
    };
    final ladder = ladders.map((raw) {
      final row = Map<String, dynamic>.from(raw as Map);
      final details =
          problemByKey[row['problem_key']] ?? const <String, dynamic>{};
      return TodayLadderRow(
        slot: (row['slot'] as num).toInt(),
        status: row['status'] as String,
        problemKey: row['problem_key'] as String?,
        problemName: details['name'] as String?,
        problemIndex: details['idx'] as String?,
        rating: (details['rating'] as num?)?.toInt(),
        targetTag: row['target_tag'] as String?,
        tag2: row['tag2'] as String?,
        justification: row['justification'] as String?,
        justificationSource: row['justification_src'] as String?,
        solvedAtLocal: solvedAtLocal[row['slot'].toString()] as String?,
      );
    }).toList();
    final tags = (tagRows as List<dynamic>).map((raw) {
      final row = Map<String, dynamic>.from(raw as Map);
      return TodayTagScore(
        tag: row['tag'] as String,
        status: row['status'] as String,
        attempts: (row['attempts'] as num?)?.toInt() ?? 0,
        solved: (row['solved'] as num?)?.toInt() ?? 0,
        acRate: (row['ac_rate'] as num?)?.toDouble(),
        weakness: (row['weakness'] as num?)?.toDouble(),
        wa: (row['wa'] as num?)?.toInt() ?? 0,
        tle: (row['tle'] as num?)?.toInt() ?? 0,
        mle: (row['mle'] as num?)?.toInt() ?? 0,
        re: (row['re'] as num?)?.toInt() ?? 0,
        friction14: (row['friction14'] as num?)?.toInt() ?? 0,
      );
    }).toList();
    final solves = solveRows as List<dynamic>;

    return TodaySnapshot(
      localDate: localDate,
      timeZone: summary['tz'] as String,
      solvedToday: (summary['solved_today'] as num).toInt(),
      streak: (summary['streak_effective'] as num).toInt(),
      streakLongest: (summary['streak_longest'] as num).toInt(),
      ladderSolved: (summary['ladder_solved'] as num).toInt(),
      ladderTotal: (summary['ladder_total'] as num).toInt(),
      nextLocalMidnight: DateTime.tryParse(
        summary['next_local_midnight'] as String? ?? '',
      ),
      lastSyncedAt: DateTime.tryParse(
        summary['last_synced_at'] as String? ?? '',
      ),
      lastError: summary['last_error'] as String?,
      syncQueued: summary['sync_queued'] == true,
      syncJobStatus: summary['sync_job_status'] as String?,
      ladderMode: summary['ladder_mode'] as String? ?? 'normal',
      ladder: ladder,
      tagScores: tags,
      unexploredTags: tags
          .where((tag) => tag.status == 'unexplored')
          .map((tag) => tag.tag)
          .toList(),
      timeToAcSeconds: solves
          .map((row) => (row as Map<String, dynamic>)['time_to_ac_s'] as num?)
          .whereType<num>()
          .map((seconds) => seconds.toInt())
          .toList(),
    );
  }

  @override
  Future<Map<String, dynamic>> getSyncStatus(String handleId) async {
    final data = await Supabase.instance.client.rpc(
      'get_sync_status',
      params: {'handle_id': handleId},
    );
    return Map<String, dynamic>.from(data as Map);
  }

  @override
  Future<Map<String, dynamic>> requestSync(String handleId) async {
    final data = await Supabase.instance.client.rpc(
      'request_sync',
      params: {'handle_id': handleId},
    );
    return Map<String, dynamic>.from(data as Map);
  }

  @override
  Future<Map<String, dynamic>> requestLadder(String handleId) async {
    final data = await Supabase.instance.client.rpc(
      'request_ladder',
      params: {'handle_id': handleId},
    );
    return Map<String, dynamic>.from(data as Map);
  }

  @override
  Future<void> markTodayOpened(String handleId) async {
    await Supabase.instance.client.rpc(
      'mark_today_opened',
      params: {'p_handle_id': handleId},
    );
  }

  @override
  Future<void> touchLastSeen() async {
    await Supabase.instance.client.rpc('touch_last_seen');
  }
}

class SupabaseLookupRepository implements LookupRepository {
  static const recentKey = 'climbcp_recent_searches';

  @override
  Future<LookupResult> lookup(String handle) async {
    final result = await Supabase.instance.client.functions.invoke(
      'lookup-handle',
      body: {'platform': 'codeforces', 'handle': handle},
    );
    final data = result.data is Map
        ? Map<String, dynamic>.from(result.data as Map)
        : jsonDecode(jsonEncode(result.data)) as Map<String, dynamic>;
    return LookupResult.fromJson(data);
  }

  @override
  Future<List<String>> recentSearches() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(recentKey) ?? const [];
  }

  @override
  Future<void> rememberSearch(String handle) async {
    final prefs = await SharedPreferences.getInstance();
    final recent = prefs.getStringList(recentKey) ?? <String>[];
    final updated = [
      handle,
      ...recent.where((item) => item != handle),
    ].take(8).toList();
    await prefs.setStringList(recentKey, updated);
  }
}

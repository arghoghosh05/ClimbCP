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
  Future<Map<String, dynamic>> startVerification(String handleId, {String method = 'profile_field'});
  Future<Map<String, dynamic>> checkVerification(String handleId);
  Future<Map<String, dynamic>> getSyncStatus(String handleId);
  Future<Map<String, dynamic>> requestSync(String handleId);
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
    final existing = await client.from('profiles').select('id').eq('id', user.id).maybeSingle();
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
  Future<Map<String, dynamic>> startVerification(String handleId, {String method = 'profile_field'}) async {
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
    final updated = [handle, ...recent.where((item) => item != handle)].take(8).toList();
    await prefs.setStringList(recentKey, updated);
  }
}

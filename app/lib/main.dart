import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_timezone/flutter_timezone.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'features/sign_in_screen.dart';
import 'features/shell_screen.dart';
import 'features/placeholders_screen.dart';
import 'features/profile/profile_screen.dart';
import 'features/lookup/lookup_screen.dart';
import 'features/stats/stats_screen.dart';
import 'theme/app_theme.dart';

class AuthNotifier extends ChangeNotifier {
  AuthNotifier() {
    _subscription = Supabase.instance.client.auth.onAuthStateChange.listen((event) async {
      if (event.session != null) {
        await _ensureProfileOnFirstSignIn();
      }
      notifyListeners();
    });
  }
  late final StreamSubscription<AuthState> _subscription;
  bool openAddHandle = false;

  Future<void> _ensureProfileOnFirstSignIn() async {
    final user = Supabase.instance.client.auth.currentUser;
    if (user == null) return;
    final client = Supabase.instance.client;
    final existing = await client.from('profiles').select('id').eq('id', user.id).maybeSingle();
    if (existing != null) return;
    final timezone = await FlutterTimezone.getLocalTimezone();
    await client.from('profiles').insert({
      'id': user.id,
      'display_name': user.userMetadata?['full_name'] ?? user.email,
      'avatar_url': user.userMetadata?['avatar_url'],
      'tz': timezone,
    });
    openAddHandle = true;
  }

  bool get signedIn => Supabase.instance.client.auth.currentUser != null;

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  const url = String.fromEnvironment('SUPABASE_URL');
  const anonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  if (url.isEmpty || anonKey.isEmpty) {
    throw StateError('Missing SUPABASE_URL or SUPABASE_ANON_KEY');
  }
  await Supabase.initialize(url: url, anonKey: anonKey);
  runApp(const ProviderScope(child: ClimbCPApp()));
}

class ClimbCPApp extends StatelessWidget {
  const ClimbCPApp({super.key});

  @override
  Widget build(BuildContext context) {
    final auth = AuthNotifier();
    final router = GoRouter(
      initialLocation: '/today',
      refreshListenable: auth,
      redirect: (context, state) {
        final signedIn = auth.signedIn;
        final signingIn = state.matchedLocation == '/sign-in';
        if (!signedIn) return signingIn ? null : '/sign-in';
        if (signingIn) return '/today';
        if (auth.openAddHandle) {
          auth.openAddHandle = false;
          return '/profile?addHandle=1';
        }
        return null;
      },
      routes: [
        GoRoute(path: '/sign-in', builder: (context, state) => const SignInScreen()),
        ShellRoute(
          builder: (context, state, child) => ShellScreen(
            location: state.matchedLocation,
            child: child,
          ),
          routes: [
            GoRoute(path: '/today', builder: (context, state) => const PlaceholderScreen(title: 'TODAY', locked: true)),
            GoRoute(path: '/stats', builder: (context, state) => const StatsScreen()),
            GoRoute(path: '/lookup', builder: (context, state) => const LookupScreen()),
            GoRoute(
              path: '/profile',
              builder: (_, state) => ProfileScreen(openAddHandle: state.uri.queryParameters['addHandle'] == '1'),
            ),
          ],
        ),
      ],
    );
    return MaterialApp.router(
      title: 'ClimbCP',
      theme: buildAppTheme(),
      routerConfig: router,
    );
  }
}

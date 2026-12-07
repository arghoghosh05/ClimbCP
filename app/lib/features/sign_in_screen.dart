import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../data/repositories.dart';
import '../theme/app_theme.dart';
import '../widgets/primitives.dart';

final authRepositoryProvider = Provider<AuthRepository>((ref) => SupabaseAuthRepository());

class SignInScreen extends ConsumerStatefulWidget {
  const SignInScreen({super.key});

  @override
  ConsumerState<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends ConsumerState<SignInScreen> {
  bool loading = false;
  String? error;

  Future<void> signIn() async {
    setState(() { loading = true; error = null; });
    try {
      await ref.read(authRepositoryProvider).signInWithGoogle();
      final isNew = await ref.read(authRepositoryProvider).ensureProfile();
      if (mounted && isNew) context.go('/profile?addHandle=1');
    } catch (_) {
      setState(() { error = 'AUTH FAILED. TRY AGAIN.'; });
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('ClimbCP_', style: Theme.of(context).textTheme.displayLarge),
              const SizedBox(height: 8),
              const Text('PUBLIC SOLVE ANALYTICS'),
              const SizedBox(height: 24),
              if (error != null)
                Text(error!, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.wa)),
              const SizedBox(height: 8),
              AppButton(label: 'CONTINUE WITH GOOGLE', onPressed: signIn, loading: loading),
              const SizedBox(height: 16),
              const Text('BY CONTINUING YOU ACCEPT THE TERMS.', textAlign: TextAlign.center),
            ],
          ),
          ),
        ),
      ),
    );
  }
}

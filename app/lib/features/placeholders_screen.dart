import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../widgets/primitives.dart';

class TodayGateScreen extends StatefulWidget {
  const TodayGateScreen({super.key, this.hasVerifiedHandle});

  final Future<bool> Function()? hasVerifiedHandle;

  @override
  State<TodayGateScreen> createState() => _TodayGateScreenState();
}

class _TodayGateScreenState extends State<TodayGateScreen> {
  late Future<bool> _verifiedHandle;

  @override
  void initState() {
    super.initState();
    _verifiedHandle = _loadVerifiedHandle();
  }

  Future<bool> _loadVerifiedHandle() {
    final loader = widget.hasVerifiedHandle;
    if (loader != null) return loader();
    return Supabase.instance.client
        .from('handles')
        .select('id')
        .eq('status', 'verified')
        .limit(1)
        .then((rows) => rows.isNotEmpty);
  }

  void _retry() {
    setState(() => _verifiedHandle = _loadVerifiedHandle());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<bool>(
      future: _verifiedHandle,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('TODAY', style: Theme.of(context).textTheme.headlineLarge),
                const SizedBox(height: 24),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('COULD NOT CHECK HANDLE STATUS'),
                      const SizedBox(height: 12),
                      AppButton(label: 'RETRY', onPressed: _retry),
                    ],
                  ),
                ),
              ],
            ),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        return PlaceholderScreen(title: 'TODAY', locked: !snapshot.data!);
      },
    );
  }
}

class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({
    super.key,
    required this.title,
    required this.locked,
  });
  final String title;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 24),
          if (locked)
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title == 'TODAY' ? 'VERIFY A HANDLE' : 'ADD A HANDLE',
                    style: Theme.of(context).textTheme.headlineSmall,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    title == 'TODAY'
                        ? 'VERIFY A HANDLE TO UNLOCK FULL ANALYTICS.'
                        : 'ADD A HANDLE TO START YOUR STATS.',
                  ),
                  const SizedBox(height: 16),
                  AppButton(
                    label: title == 'TODAY'
                        ? 'VERIFY A HANDLE'
                        : 'ADD A HANDLE',
                    onPressed: () => context.go('/profile'),
                  ),
                ],
              ),
            )
          else
            AppCard(
              child: Text(
                title == 'TODAY'
                    ? 'VERIFIED HANDLE CONNECTED. SEE STATS FOR SYNCED PROGRESS.'
                    : 'EMPTY',
              ),
            ),
        ],
      ),
    );
  }
}

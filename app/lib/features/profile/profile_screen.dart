import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../theme/app_theme.dart';
import '../../widgets/primitives.dart';
import '../sign_in_screen.dart';
import 'verification_sheet.dart';

final handleRepositoryProvider = Provider<HandleRepository>((ref) => SupabaseHandleRepository());

class ProfileScreen extends ConsumerStatefulWidget {
  const ProfileScreen({super.key, this.openAddHandle = false});
  final bool openAddHandle;

  @override
  ConsumerState<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends ConsumerState<ProfileScreen> {
  List<HandleRow> handles = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    load();
    if (widget.openAddHandle) {
      WidgetsBinding.instance.addPostFrameCallback((_) => showAddHandle());
    }
  }

  Future<void> load() async {
    setState(() => loading = true);
    try {
      handles = await ref.read(handleRepositoryProvider).listHandles();
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> showAddHandle() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (_) => AddHandleSheet(
        repository: ref.read(handleRepositoryProvider),
        onAdded: load,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = Supabase.instance.client.auth.currentUser;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('PROFILE', style: Theme.of(context).textTheme.headlineLarge),
        const SizedBox(height: 16),
        AppCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(user?.userMetadata?['full_name']?.toString() ?? 'ACCOUNT',
                  style: Theme.of(context).textTheme.headlineSmall),
              const SizedBox(height: 4),
              Text(user?.email ?? ''),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('HANDLES', style: Theme.of(context).textTheme.headlineSmall),
            AppButton(label: 'ADD HANDLE', onPressed: showAddHandle),
          ],
        ),
        const SizedBox(height: 8),
        if (loading)
          const AppCard(child: Text('LOADING'))
        else
          ...handles.map((handle) => AppCard(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(handle.platform.toUpperCase()),
                      Text(handle.handle, style: Theme.of(context).textTheme.headlineSmall),
                    ],
                  ),
                ),
                AppChip(label: handle.status.toUpperCase(), active: handle.status == 'verified'),
                if (handle.status != 'verified')
                  TextButton(
                    onPressed: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: AppColors.surface,
                      builder: (_) => VerificationSheet(handle: handle, repository: ref.read(handleRepositoryProvider)),
                    ),
                    child: const Text('VERIFY'),
                  ),
                IconButton(
                  onPressed: () async {
                    await ref.read(handleRepositoryProvider).removeHandle(handle.id);
                    await load();
                  },
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Remove handle',
                ),
              ],
            ),
          )),
        const SizedBox(height: 16),
        const AppButton(label: 'VERIFY ACTION — COMING SOON', onPressed: null),
        const SizedBox(height: 16),
        AppButton(
          label: 'SIGN OUT',
          onPressed: () async {
            await ref.read(authRepositoryProvider).signOut();
          },
        ),
      ],
    );
  }
}

class AddHandleSheet extends StatefulWidget {
  const AddHandleSheet({super.key, required this.repository, required this.onAdded});
  final HandleRepository repository;
  final Future<void> Function() onAdded;

  @override
  State<AddHandleSheet> createState() => _AddHandleSheetState();
}

class _AddHandleSheetState extends State<AddHandleSheet> {
  final controller = TextEditingController();
  String? error;
  bool loading = false;

  bool valid(String value) => RegExp(r'^[A-Za-z0-9_.-]{3,24}$').hasMatch(value.trim());

  Future<void> add() async {
    final handle = controller.text.trim();
    if (!valid(handle)) {
      setState(() => error = 'HANDLE MUST MATCH 3-24 LETTERS, DIGITS, _, ., OR -.');
      return;
    }
    setState(() { loading = true; error = null; });
    try {
      final exists = await widget.repository.handleExists(handle);
      if (!exists) {
        setState(() => error = 'HANDLE NOT FOUND.');
        return;
      }
      await widget.repository.addHandle(handle);
      await widget.onAdded();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      setState(() => error = 'COULD NOT ADD HANDLE.');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 24,
        right: 24,
        top: 24,
        bottom: MediaQuery.viewInsetsOf(context).bottom + 24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('ADD HANDLE', style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 16),
          TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'CODEFORCES HANDLE',
              border: OutlineInputBorder(),
            ),
          ),
          if (error != null) ...[
            const SizedBox(height: 8),
            Text(error!, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: AppColors.wa)),
          ],
          const SizedBox(height: 16),
          AppButton(label: 'ADD UNVERIFIED', onPressed: add, loading: loading),
        ],
      ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/models.dart';
import '../../data/repositories.dart';
import '../../theme/app_theme.dart';
import '../../widgets/primitives.dart';

class VerificationSheet extends StatefulWidget {
  const VerificationSheet({super.key, required this.handle, required this.repository});
  final HandleRow handle;
  final HandleRepository repository;

  @override
  State<VerificationSheet> createState() => _VerificationSheetState();
}

class _VerificationSheetState extends State<VerificationSheet> {
  String state = 'waiting';
  String method = 'profile_field';
  String? code;
  String? problemKey;
  DateTime? expiresAt;
  int attemptsLeft = 5;
  int secondsLeft = 0;
  Timer? timer;
  Map<String, dynamic> syncStatus = const {};
  int submissionsCount = 0;

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  void startTimer() {
    timer?.cancel();
    secondsLeft = expiresAt == null
        ? 0
        : expiresAt!.difference(DateTime.now()).inSeconds.clamp(0, 300);
    timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final next = expiresAt == null
          ? 0
          : expiresAt!.difference(DateTime.now()).inSeconds.clamp(0, 300);
      setState(() => secondsLeft = next);
      if (next == 0) setState(() => state = 'expired');
    });
  }

  Future<void> start({bool restart = false}) async {
    setState(() => state = 'waiting');
    try {
      final data = await widget.repository.startVerification(
        widget.handle.id,
        method: method,
      );
      if (data['status'] == 'pending') {
        setState(() {
          code = data['code'] as String?;
          problemKey = data['problem_key'] as String?;
          expiresAt = DateTime.tryParse(data['expires_at'] as String? ?? '');
          attemptsLeft = 5;
          state = 'waiting';
        });
        startTimer();
      } else if (data['status'] == 'rate_limited') {
        setState(() => state = 'busy');
      } else if (data['status'] == 'already_verified') {
        setState(() => state = 'success');
      } else {
        setState(() => state = 'error');
      }
    } catch (_) {
      setState(() => state = 'error');
    }
  }

  Future<void> check() async {
    setState(() => state = 'checking');
    try {
      final data = await widget.repository.checkVerification(widget.handle.id);
      switch (data['status']) {
        case 'busy':
          setState(() => state = 'busy');
          break;
        case 'mismatch':
          setState(() {
            attemptsLeft = data['attempts_left'] as int? ?? attemptsLeft - 1;
            state = 'mismatch';
          });
          break;
        case 'expired':
          setState(() => state = 'expired');
          break;
        case 'not_found':
          setState(() => state = 'not_found');
          break;
        case 'verified':
          syncStatus = await widget.repository.getSyncStatus(widget.handle.id);
          submissionsCount =
              await widget.repository.submissionsCount(widget.handle.id);
          setState(() => state = 'success');
          break;
        default:
          setState(() => state = 'error');
      }
    } catch (_) {
      setState(() => state = 'error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final minutes = (secondsLeft ~/ 60).toString().padLeft(2, '0');
    final seconds = (secondsLeft % 60).toString().padLeft(2, '0');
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
          Text('VERIFY ${widget.handle.handle}', style: Theme.of(context).textTheme.headlineLarge),
          const SizedBox(height: 16),
          if (state == 'waiting' && code == null)
            ...[
              ..._methodSelection(context),
              const SizedBox(height: 12),
              const Text('1. CHOOSE A VERIFICATION METHOD.'),
              const SizedBox(height: 4),
              const Text('2. PLACE THE CODE ON YOUR CODEFORCES PROFILE OR SUBMIT THE ASSIGNED COMPILE ERROR.'),
            ],
          if (code != null) ...[
            Text(code!, style: Theme.of(context).textTheme.displayLarge),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(
                onPressed: () => Clipboard.setData(ClipboardData(text: code!)),
                child: const Text('COPY'),
              ),
            ),
            Text('$minutes:$seconds', style: Theme.of(context).textTheme.headlineSmall?.copyWith(color: AppColors.aqua)),
            const SizedBox(height: 8),
            if (method == 'profile_field') ...[
              const Text('1. OPEN CODEFORCES SETTINGS / SOCIAL.'),
              const Text('2. PUT THE CODE IN FIRST NAME, LAST NAME, OR ORGANIZATION.'),
              const Text('3. SAVE, THEN TAP CHECK NOW.'),
            ] else ...[
              Text('1. SUBMIT NON-COMPILING CODE TO ${problemKey ?? ''}.'),
              const Text('2. SUBMIT FROM THIS HANDLE BEFORE THE TIMER EXPIRES.'),
              const Text('3. TAP CHECK NOW.'),
            ],
          ],
          const SizedBox(height: 8),
          if (state == 'busy')
            const Text('CF IS BUSY. RETRY IN 10S', style: TextStyle(color: AppColors.wa)),
          if (state == 'mismatch')
            Text('CODE NOT FOUND. ATTEMPTS LEFT $attemptsLeft', style: const TextStyle(color: AppColors.wa)),
          if (state == 'expired')
            const Text('CHALLENGE EXPIRED.', style: TextStyle(color: AppColors.wa)),
          if (state == 'not_found')
            const Text('HANDLE NOT FOUND.', style: TextStyle(color: AppColors.wa)),
          if (state == 'checking')
            const Text('CHECKING'),
          if (state == 'error')
            const Text('COULD NOT CHECK VERIFICATION. TRY AGAIN.'),
          if (state == 'success')
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('VERIFIED', style: Theme.of(context).textTheme.displayLarge?.copyWith(color: AppColors.aqua)),
                const SizedBox(height: 8),
                Text(syncStatus['queued'] == true ? 'SYNC QUEUE: RUNNING' : 'SYNC COMPLETE'),
                Text('SUBMISSIONS: $submissionsCount'),
              ],
            ),
          const SizedBox(height: 16),
          if (state == 'waiting' && code == null)
            AppButton(label: 'START VERIFICATION', onPressed: start)
          else if (state == 'waiting')
            AppButton(label: 'CHECK NOW', onPressed: check)
          else if (state == 'mismatch')
            AppButton(label: 'CHECK NOW', onPressed: check)
          else if (state == 'expired')
            AppButton(label: 'RESTART', onPressed: () => start(restart: true))
          else if (state == 'busy')
            AppButton(label: 'CHECK NOW', onPressed: check)
          else if (state == 'not_found')
            AppButton(label: 'CANCEL', onPressed: () => Navigator.pop(context)),
          const SizedBox(height: 8),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('CANCEL')),
        ],
      ),
    );
  }

  List<Widget> _methodSelection(BuildContext context) {
    return [
      SegmentedButton<String>(
        segments: const [
          ButtonSegment(value: 'profile_field', label: Text('PROFILE FIELD')),
          ButtonSegment(value: 'compile_error', label: Text('COMPILE ERROR')),
        ],
        selected: {method},
        onSelectionChanged: (value) => setState(() => method = value.first),
      ),
    ];
  }
}

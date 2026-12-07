import 'package:flutter/material.dart';

import '../widgets/primitives.dart';

class PlaceholderScreen extends StatelessWidget {
  const PlaceholderScreen({super.key, required this.title, required this.locked});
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
                  Text(title == 'TODAY' ? 'VERIFY A HANDLE' : 'ADD A HANDLE',
                      style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 8),
                  Text(title == 'TODAY'
                      ? 'VERIFY A HANDLE TO UNLOCK FULL ANALYTICS.'
                      : 'ADD A HANDLE TO START YOUR STATS.'),
                  const SizedBox(height: 16),
                  AppButton(
                    label: title == 'TODAY' ? 'VERIFY A HANDLE' : 'ADD A HANDLE',
                    onPressed: () {},
                  ),
                ],
              ),
            )
          else
            const AppCard(child: Text('EMPTY')),
        ],
      ),
    );
  }
}

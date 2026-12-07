import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../theme/app_theme.dart';

class ShellScreen extends ConsumerWidget {
  const ShellScreen({super.key, required this.child, required this.location});
  final Widget child;
  final String location;

  int getIndex() {
    if (location.startsWith('/stats')) return 1;
    if (location.startsWith('/lookup')) return 2;
    if (location.startsWith('/profile')) return 3;
    return 0;
  }

  void goIndex(BuildContext context, int index) {
    switch (index) {
      case 0: context.go('/today');
      case 1: context.go('/stats');
      case 2: context.go('/lookup');
      case 3: context.go('/profile');
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final destinations = const [
      NavigationDestination(icon: Icon(Icons.today), label: 'TODAY'),
      NavigationDestination(icon: Icon(Icons.bar_chart), label: 'STATS'),
      NavigationDestination(icon: Icon(Icons.search), label: 'LOOKUP'),
      NavigationDestination(icon: Icon(Icons.person), label: 'PROFILE'),
    ];
    final index = getIndex();
    return Scaffold(
      body: Row(
        children: [
          if (MediaQuery.sizeOf(context).width >= 900)
            NavigationRail(
              selectedIndex: index,
              onDestinationSelected: (value) => goIndex(context, value),
              labelType: NavigationRailLabelType.all,
              indicatorColor: AppColors.aquaFill,
              destinations: destinations.map((item) => NavigationRailDestination(
                icon: item.icon,
                label: Text(item.label),
              )).toList(),
            ),
          Expanded(child: SafeArea(child: child)),
        ],
      ),
      bottomNavigationBar: MediaQuery.sizeOf(context).width < 900
          ? NavigationBar(
              selectedIndex: index,
              onDestinationSelected: (value) => goIndex(context, value),
              indicatorColor: AppColors.aquaFill,
              destinations: destinations,
            )
          : null,
    );
  }
}

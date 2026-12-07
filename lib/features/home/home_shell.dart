import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/providers.dart';

/// App shell: redirects to onboarding when no account exists,
/// shows the bottom navigation otherwise.
class HomeShell extends ConsumerWidget {
  final Widget child;
  const HomeShell({super.key, required this.child});

  static const _tabs = ['/home', '/movies', '/series', '/settings'];

  int _indexOf(String location) {
    if (location.startsWith('/movies')) return 1;
    if (location.startsWith('/series')) return 2;
    if (location.startsWith('/settings')) return 3;
    return 0;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountsProvider);

    return accounts.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => Scaffold(body: Center(child: Text('Erreur: $e'))),
      data: (list) {
        if (list.isEmpty) {
          // No account — go to onboarding once built.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (context.mounted) context.go('/onboarding');
          });
          return const Scaffold(
            body: Center(child: CircularProgressIndicator()),
          );
        }
        ref.watch(autoSyncProvider);
        final location = GoRouterState.of(context).uri.path;
        final index = _indexOf(location);
        final wide = MediaQuery.sizeOf(context).width >= 840;

        const destinations = [
          (icon: Icons.live_tv_outlined, selected: Icons.live_tv, label: 'TV en direct'),
          (icon: Icons.movie_outlined, selected: Icons.movie, label: 'Films'),
          (icon: Icons.video_library_outlined, selected: Icons.video_library, label: 'Séries'),
          (icon: Icons.settings_outlined, selected: Icons.settings, label: 'Réglages'),
        ];

        if (wide) {
          // TV / tablet: side rail — reachable with the D-pad from the
          // left edge, the standard Android TV navigation pattern.
          return Scaffold(
            body: Row(
              children: [
                NavigationRail(
                  selectedIndex: index,
                  onDestinationSelected: (i) => context.go(_tabs[i]),
                  labelType: NavigationRailLabelType.all,
                  destinations: [
                    for (final d in destinations)
                      NavigationRailDestination(
                        icon: Icon(d.icon),
                        selectedIcon: Icon(d.selected),
                        label: Text(d.label),
                      ),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: child),
              ],
            ),
          );
        }

        return Scaffold(
          body: child,
          bottomNavigationBar: NavigationBar(
            selectedIndex: index,
            onDestinationSelected: (i) => context.go(_tabs[i]),
            destinations: [
              for (final d in destinations)
                NavigationDestination(
                  icon: Icon(d.icon),
                  selectedIcon: Icon(d.selected),
                  label: d.label,
                ),
            ],
          ),
        );
      },
    );
  }
}

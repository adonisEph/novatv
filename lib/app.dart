import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'features/home/home_shell.dart';
import 'features/live/live_screen.dart';
import 'features/movies/movies_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/player/player_screen.dart';
import 'features/series/series_screen.dart';
import 'features/settings/settings_screen.dart';

final appRouter = GoRouter(
  initialLocation: '/home',
  routes: [
    GoRoute(
      path: '/onboarding',
      builder: (context, state) => const OnboardingScreen(),
    ),
    ShellRoute(
      builder: (context, state, child) => HomeShell(child: child),
      routes: [
        GoRoute(
          path: '/home',
          builder: (context, state) => const LiveScreen(),
        ),
        GoRoute(
          path: '/movies',
          builder: (context, state) => const MoviesScreen(),
        ),
        GoRoute(
          path: '/series',
          builder: (context, state) => const SeriesScreen(),
        ),
        GoRoute(
          path: '/settings',
          builder: (context, state) => const SettingsScreen(),
        ),
      ],
    ),
    GoRoute(
      path: '/player',
      builder: (context, state) {
        final args = state.extra as PlayerArgs;
        return PlayerScreen(args: args);
      },
    ),
  ],
);

class NovaTvApp extends StatelessWidget {
  const NovaTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    final base = ThemeData.dark(useMaterial3: true);
    return MaterialApp.router(
      title: 'NovaTV',
      debugShowCheckedModeBanner: false,
      routerConfig: appRouter,
      theme: base.copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF4C8DFF),
          brightness: Brightness.dark,
        ),
        scaffoldBackgroundColor: const Color(0xFF0E1116),
        cardTheme: const CardThemeData(
          color: Color(0xFF171C24),
          clipBehavior: Clip.antiAlias,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0E1116),
          surfaceTintColor: Colors.transparent,
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import 'core/input/dpad_text_field_escape.dart';
import 'core/theme.dart';
import 'features/home/home_shell.dart';
import 'features/live/live_screen.dart';
import 'features/movies/movies_screen.dart';
import 'features/onboarding/onboarding_screen.dart';
import 'features/player/player_screen.dart';
import 'features/series/series_screen.dart';
import 'features/settings/settings_screen.dart';

/// Strong, couch-visible state overlay for every button type — see the
/// TV-critical note in the theme below.
final _tvButtonStyle = ButtonStyle(
  overlayColor: WidgetStateProperty.resolveWith((states) {
    if (states.contains(WidgetState.focused)) {
      return const Color(0xFF9D6CFF).withValues(alpha: 0.45);
    }
    if (states.contains(WidgetState.pressed)) {
      return const Color(0xFF9D6CFF).withValues(alpha: 0.25);
    }
    if (states.contains(WidgetState.hovered)) {
      return Colors.white.withValues(alpha: 0.08);
    }
    return null;
  }),
);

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

class NovaTvApp extends StatefulWidget {
  const NovaTvApp({super.key});

  @override
  State<NovaTvApp> createState() => _NovaTvAppState();
}

class _NovaTvAppState extends State<NovaTvApp> {
  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(dpadTextFieldEscapeHandler);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(dpadTextFieldEscapeHandler);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = ThemeData.dark(useMaterial3: true);
    return MaterialApp.router(
      title: 'Léo IPTV',
      debugShowCheckedModeBanner: false,
      routerConfig: appRouter,
      theme: base.copyWith(
        colorScheme: ColorScheme.fromSeed(
          seedColor: LeoColors.violet,
          brightness: Brightness.dark,
        ).copyWith(
          primary: LeoColors.violetBright,
          secondary: LeoColors.amber,
          surface: LeoColors.surface,
          onSurface: LeoColors.textPrimary,
        ),
        scaffoldBackgroundColor: LeoColors.background,
        // TV-critical: the default focus indication is a whisper-quiet
        // overlay that is invisible from a couch. Every focused control
        // must be *obvious* — this is the difference between an app that
        // works with a remote and one that feels broken.
        focusColor: const Color(0xFF9D6CFF).withValues(alpha: 0.30),
        filledButtonTheme: FilledButtonThemeData(style: _tvButtonStyle),
        outlinedButtonTheme: OutlinedButtonThemeData(style: _tvButtonStyle),
        textButtonTheme: TextButtonThemeData(style: _tvButtonStyle),
        elevatedButtonTheme: ElevatedButtonThemeData(style: _tvButtonStyle),
        cardTheme: const CardThemeData(
          color: LeoColors.surface,
          clipBehavior: Clip.antiAlias,
        ),
        appBarTheme: const AppBarTheme(
          backgroundColor: LeoColors.background,
          surfaceTintColor: Colors.transparent,
        ),
      ),
    );
  }
}

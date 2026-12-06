import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';

import 'app.dart';
import 'core/storage/database.dart';

void main() {
  runZonedGuarded(() {
    runApp(const DiagnosticBootstrap());
  }, (error, stack) {
    DiagnosticLog.add('ERREUR ZONE: $error', isError: true);
  });
}

/// Journal visible à l'écran pour diagnostiquer les crashs de démarrage
/// sur du vrai matériel sans accès adb.
class DiagnosticLog {
  static final entries = <String>[];
  static final errors = <String>[];
  static void add(String message, {bool isError = false}) {
    entries.add(message);
    if (isError) errors.add(message);
    debugPrint(message);
  }
}

class DiagnosticBootstrap extends StatefulWidget {
  const DiagnosticBootstrap({super.key});

  @override
  State<DiagnosticBootstrap> createState() => _DiagnosticBootstrapState();
}

class _DiagnosticBootstrapState extends State<DiagnosticBootstrap> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    FlutterError.onError = (details) {
      DiagnosticLog.add('ERREUR FLUTTER: ${details.exceptionAsString()}',
          isError: true);
      _refresh();
    };
    unawaited(_runDiagnostics());
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _step(String label, FutureOr<void> Function() action) async {
    DiagnosticLog.add('▶ $label…');
    _refresh();
    try {
      await action();
      DiagnosticLog.add('✔ $label OK');
    } catch (e, st) {
      DiagnosticLog.add('✘ ÉCHEC $label : $e', isError: true);
      DiagnosticLog.add(st.toString().split('\n').take(4).join('\n'),
          isError: true);
    }
    _refresh();
  }

  Future<void> _runDiagnostics() async {
    await _step('Initialisation Flutter', () {
      WidgetsFlutterBinding.ensureInitialized();
    });
    await _step('Initialisation MediaKit', () {
      MediaKit.ensureInitialized();
    });
    await _step('Chargement libmpv (moteur vidéo)', () async {
      final player = Player();
      await Future<void>.delayed(const Duration(milliseconds: 800));
      await player.dispose();
    });
    await _step('Ouverture base de données', () async {
      await AppDatabase.instance();
    });
    if (DiagnosticLog.errors.isEmpty) {
      DiagnosticLog.add('▶ Démarrage de Léo IPTV…');
      _refresh();
      await Future<void>.delayed(const Duration(milliseconds: 400));
      if (mounted) setState(() => _ready = true);
    } else {
      DiagnosticLog.add('⛔ Arrêt volontaire : erreurs ci-dessus.');
      _refresh();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) {
      return const ProviderScope(child: NovaTvApp());
    }
    return MaterialApp(
      home: Scaffold(
        backgroundColor: const Color(0xFF0D1117),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Léo IPTV — diagnostic de démarrage',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.bold)),
                const SizedBox(height: 16),
                Expanded(
                  child: ListView(
                    children: [
                      for (final line in DiagnosticLog.entries)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text(
                            line,
                            style: TextStyle(
                              color: line.startsWith('✘') ||
                                      line.startsWith('ERREUR') ||
                                      line.startsWith('⛔')
                                  ? const Color(0xFFFF6B6B)
                                  : line.startsWith('✔')
                                      ? const Color(0xFF6BCB77)
                                      : Colors.white70,
                              fontSize: 15,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

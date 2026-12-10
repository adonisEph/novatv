import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/storage/database.dart';

/// Jalon de démarrage côté Dart, écrit dans le MÊME fichier que la trace
/// native BootTracer — l'ordre des lignes révèle exactement où un démarrage
/// se fige, y compris avant la première frame (invisible côté natif).
void bootMark(String label) {
  try {
    final f = File('/data/data/com.novatv.novatv/files/leo-boot.txt');
    if (f.existsSync()) {
      f.writeAsStringSync('dart: $label\n', mode: FileMode.append);
    }
  } catch (_) {
    // diagnostic best-effort — ne jamais casser le démarrage pour ça
  }
}

void main() {
  bootMark('main démarré');
  WidgetsFlutterBinding.ensureInitialized();
  bootMark('widgets binding initialisé');
  MediaKit.ensureInitialized();
  bootMark('mediakit initialisé');
  runZonedGuarded(() {
    bootMark('runApp appelé');
    // Lancement direct : la trace de démarrage native (BootTracer, côté
    // Kotlin) couvre le diagnostic passivement — le menu de diagnostic
    // interactif de l'ère des crashs box n'est plus nécessaire.
    runApp(const ProviderScope(child: NovaTvApp()));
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
  String? _running;

  @override
  void initState() {
    super.initState();
    FlutterError.onError = (details) {
      DiagnosticLog.add('ERREUR FLUTTER: ${details.exceptionAsString()}',
          isError: true);
      _refresh();
    };
    final d = Platform.operatingSystemVersion;
    DiagnosticLog.add('Menu de diagnostic prêt. OS: $d');
    DiagnosticLog.add('Choisis un test avec la télécommande.');
    unawaited(_loadCrashReport());
    unawaited(_autoLaunchIfHealthy());
  }

  /// Une fois l'app lancée avec succès une première fois, le menu de
  /// diagnostic se masque tout seul aux ouvertures suivantes.
  Future<void> _autoLaunchIfHealthy() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if ((prefs.getBool('leo_app_launched') ?? false) && mounted) {
        setState(() => _ready = true);
      }
    } catch (_) {}
  }

  Future<void> _loadCrashReport() async {
    try {
      final dir = Directory('/data/data/com.novatv.novatv/files');
      final f = File('${dir.path}/leo-crash.txt');
      if (!f.existsSync()) return;
      final content = await f.readAsString();
      await f.rename('${f.path}.vu');
      DiagnosticLog.add('⚠ CRASH PRÉCÉDENT DÉTECTÉ ⚠', isError: true);
      final sigMatch = RegExp(r'signal: (\d+)').firstMatch(content);
      final pcMatch = RegExp(r'pc: (0x[0-9a-f]+)').firstMatch(content);
      final addrMatch = RegExp(r'fault_addr: (0x[0-9a-f]+)').firstMatch(content);
      if (sigMatch != null) {
        DiagnosticLog.add('signal: ${sigMatch.group(1)}', isError: true);
      }
      if (addrMatch != null) {
        DiagnosticLog.add('adresse fautive: ${addrMatch.group(1)}', isError: true);
      }
      final pcStr = pcMatch?.group(1);
      if (pcStr != null) {
        final pc = int.tryParse(pcStr.replaceFirst('0x', ''), radix: 16) ?? 0;
        DiagnosticLog.add('pc: $pcStr', isError: true);
        for (final line in content.split('\n')) {
          final m = RegExp(r'^([0-9a-f]+)-([0-9a-f]+) ').firstMatch(line);
          if (m != null) {
            final start = int.tryParse(m.group(1)!, radix: 16) ?? 0;
            final end = int.tryParse(m.group(2)!, radix: 16) ?? 0;
            if (pc >= start && pc < end) {
              DiagnosticLog.add('COUPABLE: $line', isError: true);
              break;
            }
          }
        }
      }
      DiagnosticLog.add('Photo de cet écran = diagnostic complet !', isError: true);
    } catch (e) {
      DiagnosticLog.add('lecture crash impossible: $e');
    }
    _refresh();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  /// Affiche le statut, force la présentation d'une frame, puis exécute.
  /// Si l'app meurt pendant l'action, la ligne visible désigne le coupable.
  Future<void> _runTest(String label, FutureOr<void> Function() action) async {
    setState(() => _running = label);
    DiagnosticLog.add('▶ TEST: $label — en cours…');
    _refresh();
    // Laisse le temps à plusieurs frames d'être présentées à l'écran.
    await Future<void>.delayed(const Duration(milliseconds: 600));
    try {
      await action();
      DiagnosticLog.add('✔ $label : OK');
    } catch (e, st) {
      DiagnosticLog.add('✘ ÉCHEC $label : $e', isError: true);
      DiagnosticLog.add(st.toString().split('\n').take(3).join('\n'),
          isError: true);
    }
    if (mounted) setState(() => _running = null);
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) {
      return const ProviderScope(child: NovaTvApp());
    }
    final tests = <String, FutureOr<void> Function()>{
      '1. Base de données SQLite': () async {
        await AppDatabase.instance();
      },
      '2. Chargement libmpv (FFI)': () {
        DynamicLibrary.open('libmpv.so');
      },
      '3. Création lecteur vidéo': () async {
        final player = Player();
        await Future<void>.delayed(const Duration(milliseconds: 800));
        await player.dispose();
      },
      '4. Réseau (téléchargement test)': () async {
        final client = HttpClient();
        final req = await client.getUrl(
            Uri.parse('https://leo-iptv.pages.dev/'));
        final res = await req.close().timeout(const Duration(seconds: 10));
        if (res.statusCode != 200) {
          throw Exception('HTTP ${res.statusCode}');
        }
        client.close();
      },
      '5. Test capture crash (tue l\'app)': () {
        // Provoque volontairement un SIGSEGV natif pour valider la capture.
        Pointer<Uint8>.fromAddress(1).value = 42;
      },
      '6. LANCER LÉO IPTV': () {
        unawaited(SharedPreferences.getInstance().then(
            (p) => p.setBool('leo_app_launched', true)));
        setState(() => _ready = true);
      },
    };
    return MaterialApp(
      home: Scaffold(
        backgroundColor: const Color(0xFF0D1117),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: 2,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Léo IPTV — diagnostic',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      for (final (index, entry) in tests.entries.indexed)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: DiagMenuButton(
                            label: entry.key,
                            autofocus: index == 0,
                            running: _running == entry.key,
                            enabled: _running == null,
                            onPressed: () => _runTest(entry.key, entry.value),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  flex: 3,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.black45,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: ListView(
                      children: [
                        for (final line in DiagnosticLog.entries)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 2),
                            child: Text(
                              line,
                              style: TextStyle(
                                color: line.startsWith('✘') ||
                                        line.startsWith('ERREUR')
                                    ? const Color(0xFFFF6B6B)
                                    : line.startsWith('✔')
                                        ? const Color(0xFF6BCB77)
                                        : Colors.white70,
                                fontSize: 13,
                              ),
                            ),
                          ),
                      ],
                    ),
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


/// Bouton du menu diagnostic pensé pour la télécommande : focus très
/// visible (bordure ambre + fond clair), activation au bouton central,
/// autofocus sur le premier — sinon l'utilisateur TV navigue à l'aveugle.
class DiagMenuButton extends StatefulWidget {
  final String label;
  final bool autofocus;
  final bool running;
  final bool enabled;
  final VoidCallback onPressed;

  const DiagMenuButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.autofocus = false,
    this.running = false,
    this.enabled = true,
  });

  @override
  State<DiagMenuButton> createState() => _DiagMenuButtonState();
}

class _DiagMenuButtonState extends State<DiagMenuButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bg = widget.running
        ? const Color(0xFFFF9800)
        : _focused
            ? const Color(0xFF4C8DFF)
            : const Color(0xFF1F6FEB);
    return SizedBox(
      width: double.infinity,
      child: InkWell(
        autofocus: widget.autofocus,
        canRequestFocus: widget.enabled,
        onTap: widget.enabled ? widget.onPressed : null,
        onFocusChange: (f) => setState(() => _focused = f),
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _focused ? const Color(0xFFFFD60A) : Colors.transparent,
              width: 3,
            ),
          ),
          child: Text(
            widget.label,
            style: const TextStyle(color: Colors.white, fontSize: 15),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/input/tv_text_field.dart';
import '../../core/models/account.dart';
import '../../core/xtream/xtream_client.dart';
import '../../state/providers.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  AccountType _type = AccountType.xtream;
  final _formKey = GlobalKey<FormState>();

  final _nameCtrl = TextEditingController();
  final _serverCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _playlistCtrl = TextEditingController();
  final _epgCtrl = TextEditingController();

  bool _testing = false;
  String? _testResult;
  bool _testOk = false;
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [
      _nameCtrl,
      _serverCtrl,
      _userCtrl,
      _passCtrl,
      _playlistCtrl,
      _epgCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _testConnection() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _testing = true;
      _testResult = null;
      _testOk = false;
    });
    try {
      if (_type == AccountType.xtream) {
        final server = XtreamClient.normalizeServerUrl(_serverCtrl.text);
        final client = XtreamClient(
          serverUrl: server,
          username: _userCtrl.text.trim(),
          password: _passCtrl.text,
        );
        final info = await client.authenticate();
        final expiry = info.expiresAt != null
            ? ' — expire le ${info.expiresAt!.day}/${info.expiresAt!.month}/${info.expiresAt!.year}'
            : '';
        setState(() {
          _testOk = true;
          _testResult = 'Connexion réussie (compte ${info.status ?? 'actif'}$expiry)';
        });
      } else {
        // For M3U we validate the URL shape; full download happens at sync.
        final url = _playlistCtrl.text.trim();
        final uri = Uri.tryParse(url);
        if (uri == null ||
            !(url.startsWith('http://') || url.startsWith('https://'))) {
          throw const FormatException('URL invalide');
        }
        setState(() {
          _testOk = true;
          _testResult = 'URL valide — la playlist sera chargée à la synchronisation';
        });
      }
    } catch (e) {
      setState(() {
        _testOk = false;
        _testResult = e.toString();
      });
    } finally {
      setState(() => _testing = false);
    }
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);
    try {
      final name = _nameCtrl.text.trim().isEmpty
          ? (_type == AccountType.xtream
              ? _serverCtrl.text.trim()
              : 'Ma playlist')
          : _nameCtrl.text.trim();

      final account = Account(
        name: name,
        type: _type,
        serverUrl: _type == AccountType.xtream
            ? XtreamClient.normalizeServerUrl(_serverCtrl.text)
            : null,
        username:
            _type == AccountType.xtream ? _userCtrl.text.trim() : null,
        password: _type == AccountType.xtream ? _passCtrl.text : null,
        playlistUrl: _type == AccountType.m3u
            ? _playlistCtrl.text.trim()
            : null,
        epgUrl: _epgCtrl.text.trim().isEmpty ? null : _epgCtrl.text.trim(),
        createdAt: DateTime.now(),
      );

      final saved =
          await ref.read(accountsProvider.notifier).addAccount(account);
      await ref
          .read(activeAccountIdProvider.notifier)
          .select(saved.id!);

      if (!mounted) return;

      // Kick off the first sync; onboarding waits for it so the user
      // lands on a populated home screen.
      final ok = await ref.read(syncStateProvider.notifier).sync(saved);
      if (!mounted) return;
      if (ok) {
        context.go('/home');
      } else {
        final err = ref.read(syncStateProvider).error;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Compte créé mais synchronisation échouée: $err'),
        ));
        context.go('/home');
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(syncStateProvider);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                const SizedBox(height: 16),
                Center(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.asset(
                      'assets/logo-lion.png',
                      width: 88,
                      height: 88,
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                Text('Léo IPTV',
                    style: Theme.of(context)
                        .textTheme
                        .headlineLarge
                        ?.copyWith(fontWeight: FontWeight.bold)),
                const SizedBox(height: 8),
                Text(
                  'Ajoutez votre fournisseur IPTV. Léo IPTV ne contient aucune '
                  'chaîne : vous utilisez vos propres accès.',
                  style: Theme.of(context)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: Colors.white70),
                ),
                const SizedBox(height: 24),
                SegmentedButton<AccountType>(
                  segments: const [
                    ButtonSegment(
                      value: AccountType.xtream,
                      label: Text('Xtream Codes'),
                      icon: Icon(Icons.dns_outlined),
                    ),
                    ButtonSegment(
                      value: AccountType.m3u,
                      label: Text('Playlist M3U'),
                      icon: Icon(Icons.playlist_play),
                    ),
                  ],
                  selected: {_type},
                  onSelectionChanged: (s) =>
                      setState(() => _type = s.first),
                ),
                const SizedBox(height: 24),
                Form(
                  key: _formKey,
                  child: Column(
                    children: [
                      TvTextField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Nom du profil (optionnel)',
                          hintText: 'Ex: Famille, Salon…',
                          border: OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 16),
                      if (_type == AccountType.xtream) ...[
                        TvTextField(
                          controller: _serverCtrl,
                          focusOnStart: true,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'Adresse du serveur',
                            hintText: 'ex: monserveur.tv:8080',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) {
                              return 'Adresse requise';
                            }
                            try {
                              XtreamClient.normalizeServerUrl(v);
                              return null;
                            } catch (_) {
                              return 'Adresse invalide';
                            }
                          },
                        ),
                        const SizedBox(height: 16),
                        TvTextField(
                          controller: _userCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Nom d\'utilisateur',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) =>
                              v == null || v.trim().isEmpty
                                  ? 'Requis'
                                  : null,
                        ),
                        const SizedBox(height: 16),
                        TvTextField(
                          controller: _passCtrl,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Mot de passe',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) =>
                              v == null || v.isEmpty ? 'Requis' : null,
                        ),
                      ] else ...[
                        TvTextField(
                          controller: _playlistCtrl,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'URL de la playlist M3U',
                            hintText: 'http(s)://…/playlist.m3u',
                            border: OutlineInputBorder(),
                          ),
                          validator: (v) {
                            if (v == null || v.trim().isEmpty) {
                              return 'URL requise';
                            }
                            final t = v.trim();
                            if (!t.startsWith('http://') &&
                                !t.startsWith('https://')) {
                              return 'Doit commencer par http:// ou https://';
                            }
                            return null;
                          },
                        ),
                        const SizedBox(height: 16),
                        TvTextField(
                          controller: _epgCtrl,
                          keyboardType: TextInputType.url,
                          decoration: const InputDecoration(
                            labelText: 'URL du guide TV XMLTV (optionnel)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                if (_testResult != null)
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 16),
                    decoration: BoxDecoration(
                      color: (_testOk ? Colors.green : Colors.red)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: (_testOk ? Colors.green : Colors.red)
                            .withValues(alpha: 0.4),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          _testOk ? Icons.check_circle : Icons.error,
                          color: _testOk ? Colors.green : Colors.red,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(_testResult!,
                              style: const TextStyle(fontSize: 13)),
                        ),
                      ],
                    ),
                  ),
                if (sync.running)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 18,
                          height: 18,
                          child:
                              CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                            child:
                                Text(sync.step ?? 'Synchronisation…')),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed:
                            _testing || _saving ? null : _testConnection,
                        icon: _testing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2))
                            : const Icon(Icons.wifi_tethering),
                        label: const Text('Tester la connexion'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _saving ? null : _save,
                        icon: _saving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white))
                            : const Icon(Icons.check),
                        label: Text(_saving
                            ? 'Chargement…'
                            : 'Ajouter et charger'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

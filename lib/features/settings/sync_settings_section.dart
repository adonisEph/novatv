import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/sync/sync_client.dart';
import '../../state/providers.dart';

/// Family sync section of the settings screen.
///
/// Design principles:
/// - The feature is opt-in and explained in plain French before asking
///   for anything. No account, no email — the family key IS the credential.
/// - The key is meant to be shared between household devices, so it must
///   be easy to copy and easy to type on a TV.
class SyncSettingsSection extends ConsumerStatefulWidget {
  const SyncSettingsSection({super.key});

  @override
  ConsumerState<SyncSettingsSection> createState() =>
      _SyncSettingsSectionState();
}

class _SyncSettingsSectionState extends ConsumerState<SyncSettingsSection> {
  @override
  Widget build(BuildContext context) {
    final sync = ref.watch(familySyncProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Synchronisation familiale',
            style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          'Partagez favoris et progression de lecture entre les appareils '
          'de la famille (TV, téléphones). Optionnel — l\'app fonctionne '
          'sans. Aucun compte, aucun email : une simple clé à partager.',
          style: Theme.of(context)
              .textTheme
              .bodySmall
              ?.copyWith(color: Colors.white54),
        ),
        const SizedBox(height: 12),
        if (sync.busy)
          const ListTile(
            leading: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2)),
            title: Text('Connexion au serveur de sync…'),
          )
        else if (sync.enabled)
          _enabledView(sync)
        else
          _disabledView(sync),
      ],
    );
  }

  Widget _enabledView(FamilySyncState sync) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          color: Colors.green.withValues(alpha: 0.08),
          child: ListTile(
            leading: const Icon(Icons.cloud_done_outlined,
                color: Colors.greenAccent),
            title: const Text('Synchronisation active'),
            subtitle: Text(
              'Clé de famille : ${sync.familyKey}',
              style: const TextStyle(fontSize: 12),
            ),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  icon: const Icon(Icons.qr_code, size: 18),
                  tooltip: 'Afficher le QR code',
                  onPressed: () => _showQrDialog(sync),
                ),
                IconButton(
                  icon: const Icon(Icons.copy, size: 18),
                  tooltip: 'Copier la clé',
                  onPressed: () {
                    Clipboard.setData(
                        ClipboardData(text: sync.familyKey ?? ''));
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text(
                            'Clé copiée — partagez-la avec vos autres appareils')));
                  },
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final result = await ref
                      .read(familySyncProvider.notifier)
                      .syncNow();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(result == null
                        ? 'Rien à synchroniser'
                        : 'Synchronisé : ${result.$1} favoris, '
                            '${result.$2} progressions récupérés'),
                  ));
                },
                icon: const Icon(Icons.sync, size: 18),
                label: const Text('Synchroniser'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final confirmed = await showDialog<bool>(
                    context: context,
                    builder: (ctx) => AlertDialog(
                      title: const Text('Désactiver la sync ?'),
                      content: const Text(
                          'Cet appareil ne partagera plus rien. Les autres '
                          'appareils de la famille ne sont pas affectés.'),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('Annuler'),
                        ),
                        FilledButton(
                          onPressed: () => Navigator.pop(ctx, true),
                          child: const Text('Désactiver'),
                        ),
                      ],
                    ),
                  );
                  if (confirmed == true) {
                    await ref.read(familySyncProvider.notifier).disable();
                  }
                },
                icon: const Icon(Icons.link_off, size: 18),
                label: const Text('Désactiver'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  void _showQrDialog(FamilySyncState sync) {
    // The QR encodes both worker URL and key so a future mobile scanner
    // can join in one scan instead of typing 43 characters on a remote.
    final payload = 'novatv://sync?url=${Uri.encodeComponent(sync.workerUrl ?? '')}'
        '&key=${sync.familyKey}';
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rejoindre cet appareil'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: QrImageView(
                data: payload,
                version: QrVersions.auto,
                size: 220,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Scannez ce code avec l\'appareil à connecter, '
              'ou saisissez la clé manuellement.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.white70),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Fermer'),
          ),
        ],
      ),
    );
  }

  Widget _disabledView(FamilySyncState sync) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (sync.error != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(sync.error!,
                style: const TextStyle(color: Colors.redAccent, fontSize: 13)),
          ),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _showSetupDialog(createNew: true),
                icon: const Icon(Icons.group_add, size: 18),
                label: const Text('Créer une famille'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _showSetupDialog(createNew: false),
                icon: const Icon(Icons.key, size: 18),
                label: const Text('Rejoindre'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _showSetupDialog({required bool createNew}) async {
    final keyController = TextEditingController();
    final urlController =
        TextEditingController(text: SyncClient.defaultWorkerUrl);
    final result = await showDialog<({String url, String key})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(createNew
            ? 'Créer une famille'
            : 'Rejoindre une famille'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (createNew)
              const Text(
                'Une clé unique sera générée. Notez-la : c\'est elle que '
                'vous saisirez sur vos autres appareils.',
                style: TextStyle(fontSize: 13, color: Colors.white70),
              )
            else ...[
              const Text(
                'Saisissez la clé affichée sur un appareil déjà connecté '
                '(Réglages → Synchronisation familiale).',
                style: TextStyle(fontSize: 13, color: Colors.white70),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: keyController,
                decoration: const InputDecoration(
                  labelText: 'Clé de famille',
                  hintText: 'Collez ou tapez la clé',
                ),
                autocorrect: false,
              ),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: urlController,
              decoration: const InputDecoration(
                labelText: 'Serveur de sync',
                helperText: 'Ne modifier que si vous auto-hébergez',
              ),
              autocorrect: false,
              keyboardType: TextInputType.url,
              style: const TextStyle(fontSize: 13),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Annuler'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(
                ctx, (url: urlController.text.trim(), key: keyController.text.trim())),
            child: Text(createNew ? 'Créer' : 'Rejoindre'),
          ),
        ],
      ),
    );
    if (result == null || result.url.isEmpty) return;
    if (!mounted) return;
    final notifier = ref.read(familySyncProvider.notifier);
    if (createNew) {
      final ok = await notifier.createFamily(result.url);
      if (ok && mounted) {
        final key = ref.read(familySyncProvider).familyKey;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Famille créée — clé : $key'),
            duration: const Duration(seconds: 8)));
      }
    } else {
      if (result.key.length < 32) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('La clé semble trop courte — vérifiez-la.')));
        }
        return;
      }
      await notifier.joinFamily(result.url, result.key);
    }
  }
}

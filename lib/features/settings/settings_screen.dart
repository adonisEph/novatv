import 'cache_settings_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../state/providers.dart';
import '../../core/theme.dart';
import 'parental_settings_section.dart';
import 'sync_settings_section.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accounts = ref.watch(accountsProvider);
    final activeId = ref.watch(activeAccountIdProvider);
    final sync = ref.watch(syncStateProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Réglages')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Comptes', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          ...accounts.when(
            loading: () => [const LinearProgressIndicator()],
            error: (e, _) => [Text('Erreur: $e')],
            data: (list) => [
              for (final account in list)
                Card(
                  child: ListTile(
                    leading: Icon(
                      account.type.name == 'xtream'
                          ? Icons.dns_outlined
                          : Icons.playlist_play,
                    ),
                    title: Text(account.name),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          account.type.name == 'xtream'
                              ? account.serverUrl ?? ''
                              : account.playlistUrl ?? '',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        if (account.type.name == 'xtream' &&
                            account.id != null)
                          _XtreamAccountInfo(accountId: account.id!),
                      ],
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (account.id != activeId)
                          TextButton(
                            onPressed: () => ref
                                .read(activeAccountIdProvider.notifier)
                                .select(account.id!),
                            child: const Text('Activer'),
                          )
                        else
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 8),
                            child: Chip(
                              label: Text('Actif',
                                  style: TextStyle(fontSize: 11)),
                              visualDensity: VisualDensity.compact,
                            ),
                          ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.white38),
                          onPressed: () async {
                            final confirmed = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Supprimer ce compte ?'),
                                content: Text(
                                    '« ${account.name} » et son catalogue local seront supprimés.'),
                                actions: [
                                  TextButton(
                                    onPressed: () =>
                                        Navigator.pop(ctx, false),
                                    child: const Text('Annuler'),
                                  ),
                                  FilledButton(
                                    onPressed: () =>
                                        Navigator.pop(ctx, true),
                                    child: const Text('Supprimer'),
                                  ),
                                ],
                              ),
                            );
                            if (confirmed == true) {
                              await ref
                                  .read(accountsProvider.notifier)
                                  .removeAccount(account.id!);
                            }
                          },
                        ),
                      ],
                    ),
                    onTap: account.id == activeId
                        ? null
                        : () => ref
                            .read(activeAccountIdProvider.notifier)
                            .select(account.id!),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => context.push('/onboarding'),
            icon: const Icon(Icons.add),
            label: const Text('Ajouter un compte'),
          ),
          const SizedBox(height: 24),
          Text('Synchronisation',
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          if (sync.running)
            ListTile(
              leading: const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              title: Text(sync.step ?? 'En cours…'),
            )
          else ...[
            if (sync.lastResult != null)
              ListTile(
                leading: const Icon(Icons.check_circle_outline,
                    color: Colors.green),
                title: Text(
                    '${sync.lastResult!.liveCount} chaînes · ${sync.lastResult!.movieCount} films · ${sync.lastResult!.seriesCount} séries'),
                subtitle: sync.lastResult!.warnings.isNotEmpty
                    ? Text(
                        'Avertissements: ${sync.lastResult!.warnings.length}',
                        style: const TextStyle(color: Colors.orange),
                      )
                    : null,
              ),
            if (sync.error != null)
              ListTile(
                leading:
                    const Icon(Icons.error_outline, color: Colors.redAccent),
                title: Text(sync.error!,
                    style: const TextStyle(fontSize: 13)),
              ),
            FilledButton.icon(
              onPressed: () {
                final account = ref.read(activeAccountProvider);
                if (account != null) {
                  ref.read(syncStateProvider.notifier).sync(account);
                }
              },
              icon: const Icon(Icons.sync),
              label: const Text('Resynchroniser le catalogue'),
            ),
          ],
          const SizedBox(height: 24),
          const CacheSettingsSection(),
          const SizedBox(height: 24),
          const ParentalSettingsSection(),
          const SizedBox(height: 24),
          const SyncSettingsSection(),
          const SizedBox(height: 24),
          Text('À propos', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 8),
          const ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.all(Radius.circular(8)),
              child: Image(
                image: AssetImage('assets/logo-lion.png'),
                width: 40,
                height: 40,
              ),
            ),
            title: Text('Léo IPTV 1.0'),
            subtitle: Text(
              'Lecteur IPTV familial. Ne fournit aucun contenu — '
              'vous utilisez vos propres accès. Aucune donnée n\'est '
              'collectée ni partagée.',
            ),
          ),
        ],
      ),
    );
  }
}


/// Ligne d'infos d'abonnement Xtream sous chaque compte : statut,
/// date d'expiration en clair, limite de connexions.
class _XtreamAccountInfo extends ConsumerWidget {
  final int accountId;
  const _XtreamAccountInfo({required this.accountId});

  static const _months = [
    'janvier', 'février', 'mars', 'avril', 'mai', 'juin',
    'juillet', 'août', 'septembre', 'octobre', 'novembre', 'décembre',
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref.watch(accountInfoProvider(accountId)).asData?.value;
    if (info == null) return const SizedBox.shrink();
    final parts = <String>[];
    if (info.status.isNotEmpty && info.status != 'inconnu') {
      parts.add(info.status == 'Active' ? 'Abonnement actif' : info.status);
    }
    if (info.expiresAt != null) {
      final d = info.expiresAt!;
      parts.add('jusqu\'au ${d.day} ${_months[d.month - 1]} ${d.year}');
    }
    if (info.maxConnections != null) {
      parts.add('${info.maxConnections} connexion(s) max');
    }
    if (parts.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Text(
        parts.join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12, color: LeoColors.amber),
      ),
    );
  }
}

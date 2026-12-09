import '../../core/cache/leo_cache.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/data/catalog_repository.dart';
import '../../core/models/account.dart';
import '../../core/models/content.dart';
import '../../state/providers.dart';
import '../player/player_screen.dart';
import '../shared/poster_grid.dart';

class SeriesScreen extends ConsumerWidget {
  const SeriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(activeAccountProvider);
    return PosterBrowser(
      type: ContentType.series,
      title: 'Séries',
      onOpen: (item) {
        if (account == null) return;
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => SeriesDetailScreen(item: item, account: account),
        ));
      },
    );
  }
}

final _seriesInfoProvider = FutureProvider.autoDispose
    .family<SeriesInfo?, ({Account account, String streamId})>((ref, q) async {
  if (q.account.type != AccountType.xtream) return null;
  try {
    return await CatalogRepository(q.account).xtream.seriesInfo(q.streamId);
  } catch (_) {
    return null;
  }
});

class SeriesDetailScreen extends ConsumerWidget {
  final StreamItem item;
  final Account account;

  const SeriesDetailScreen(
      {super.key, required this.item, required this.account});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final infoAsync = ref.watch(
        _seriesInfoProvider((account: account, streamId: item.streamId)));

    return Scaffold(
      appBar: AppBar(title: Text(item.name)),
      body: infoAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Erreur: $e')),
        data: (info) {
          if (info == null) {
            if (account.type == AccountType.xtream) {
              // Xtream series are never directly playable — only episodes
              // are. A null here means the info fetch failed (surcharge
              // serveur, réseau…) : montrer une erreur honnête plutôt
              // qu'un bouton Regarder qui mènerait à un flux mort.
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                          'Impossible de charger les épisodes — le serveur ne répond pas. Réessaie dans un moment.',
                          textAlign: TextAlign.center),
                    ),
                    FilledButton.icon(
                      onPressed: () => ref.invalidate(_seriesInfoProvider(
                          (account: account, streamId: item.streamId))),
                      icon: const Icon(Icons.refresh),
                      label: const Text('Réessayer'),
                    ),
                  ],
                ),
              );
            }
            // M3U series entries play directly
            return Center(
              child: FilledButton.icon(
                onPressed: () => context.push('/player',
                    extra:
                        PlayerArgs(item: item, accountId: account.id!)),
                icon: const Icon(Icons.play_arrow),
                label: const Text('Regarder'),
              ),
            );
          }
          final seasons = <int, List<Episode>>{};
          for (final ep in info.episodes) {
            seasons.putIfAbsent(ep.seasonNumber, () => []).add(ep);
          }
          final sortedSeasons = seasons.keys.toList()..sort();

          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 110,
                      height: 160,
                      child: (info.coverUrl ?? item.logoUrl) != null
                          ? CachedNetworkImage(
                              cacheManager: LeoCacheManager.instance,
                              imageUrl: (info.coverUrl ?? item.logoUrl)!,
                              fit: BoxFit.cover,
                              errorWidget: (_, __, ___) => _fallback(),
                              placeholder: (_, __) => _fallback(),
                            )
                          : _fallback(),
                    ),
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(info.name.isEmpty ? item.name : info.name,
                            style:
                                Theme.of(context).textTheme.titleLarge),
                        if (info.genre != null)
                          Text(info.genre!,
                              style:
                                  const TextStyle(color: Colors.white54)),
                        if (info.rating != null)
                          Row(
                            children: [
                              const Icon(Icons.star,
                                  color: Colors.amber, size: 16),
                              Text(
                                  ' ${info.rating!.toStringAsFixed(1)}/5'),
                            ],
                          ),
                      ],
                    ),
                  ),
                ],
              ),
              if (info.plot != null && info.plot!.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(info.plot!,
                    style: const TextStyle(color: Colors.white70)),
              ],
              const SizedBox(height: 20),
              for (final season in sortedSeasons) ...[
                Text('Saison $season',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 8),
                for (final ep in seasons[season]!
                  ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber)))
                  ListTile(
                    dense: true,
                    leading: CircleAvatar(
                      radius: 14,
                      child: Text('${ep.episodeNumber}',
                          style: const TextStyle(fontSize: 11)),
                    ),
                    title: Text(ep.title,
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    subtitle: ep.durationSecs != null
                        ? Text('${(ep.durationSecs! / 60).round()} min',
                            style: const TextStyle(fontSize: 11))
                        : null,
                    trailing:
                        const Icon(Icons.play_circle_outline, size: 20),
                    onTap: () {
                      final url = CatalogRepository(account)
                          .episodeUrl(ep);
                      context.push('/player',
                          extra: PlayerArgs(
                            item: item,
                            accountId: account.id!,
                            overrideUrl: url,
                            title:
                                '${item.name} — S${ep.seasonNumber}E${ep.episodeNumber}',
                          ));
                    },
                  ),
                const SizedBox(height: 12),
              ],
              if (info.episodes.isEmpty)
                const Text('Aucun épisode trouvé',
                    style: TextStyle(color: Colors.white54)),
            ],
          );
        },
      ),
    );
  }

  Widget _fallback() => Container(
        color: const Color(0xFF1B2230),
        child: const Icon(Icons.video_library,
            color: Colors.white24, size: 40),
      );
}

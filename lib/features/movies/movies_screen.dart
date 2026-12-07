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

class MoviesScreen extends ConsumerWidget {
  const MoviesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(activeAccountProvider);
    return PosterBrowser(
      type: ContentType.movie,
      title: 'Films',
      onOpen: (item) {
        if (account == null) return;
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => MovieDetailScreen(item: item, account: account),
        ));
      },
    );
  }
}

final _vodInfoProvider = FutureProvider.autoDispose
    .family<VodInfo?, ({Account account, String streamId})>((ref, q) async {
  if (q.account.type != AccountType.xtream) return null;
  try {
    return await CatalogRepository(q.account).xtream.vodInfo(q.streamId);
  } catch (_) {
    return null; // details are best-effort; playback must still work
  }
});

class MovieDetailScreen extends ConsumerWidget {
  final StreamItem item;
  final Account account;

  const MovieDetailScreen(
      {super.key, required this.item, required this.account});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = ref
        .watch(_vodInfoProvider((account: account, streamId: item.streamId)))
        .asData?.value;

    final plot = info?.plot;
    final genre = info?.genre;
    final duration = info?.durationSecs;
    final rating = info?.rating ?? item.rating;
    final cover = info?.coverUrl ?? item.logoUrl;

    return Scaffold(
      appBar: AppBar(title: Text(item.name)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: SizedBox(
                  width: 130,
                  height: 190,
                  child: cover != null && cover.isNotEmpty
                      ? CachedNetworkImage(
                          cacheManager: LeoCacheManager.instance,
                          imageUrl: cover,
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
                    Text(item.name,
                        style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 8),
                    if (genre != null && genre.isNotEmpty)
                      Text(genre,
                          style: const TextStyle(color: Colors.white54)),
                    if (duration != null)
                      Text('${(duration / 60).round()} min',
                          style: const TextStyle(color: Colors.white54)),
                    if (rating != null)
                      Row(
                        children: [
                          const Icon(Icons.star,
                              color: Colors.amber, size: 16),
                          Text(' ${rating.toStringAsFixed(1)}/5'),
                        ],
                      ),
                    const SizedBox(height: 16),
                    FilledButton.icon(
                      onPressed: () {
                        context.push('/player',
                            extra: PlayerArgs(
                                item: item, accountId: account.id!));
                      },
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Regarder'),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (plot != null && plot.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text(plot, style: const TextStyle(color: Colors.white70)),
          ],
        ],
      ),
    );
  }

  Widget _fallback() => Container(
        color: const Color(0xFF1B2230),
        child: const Icon(Icons.movie, color: Colors.white24, size: 40),
      );
}

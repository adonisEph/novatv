import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/cache/leo_cache.dart';
import '../../core/models/content.dart';
import '../../core/storage/database.dart';
import '../../state/providers.dart';
import '../../core/theme.dart';

/// Rangée horizontale « Continuer à regarder » — affichée en haut des
/// onglets Films et Séries. Les contenus terminés à plus de 95 % ou à
/// peine commencés (moins de 2 %) sont masqués : ils n'apportent rien.
class ContinueWatchingRow extends ConsumerWidget {
  final int accountId;
  final ContentType type;
  final void Function(StreamItem item) onOpen;

  const ContinueWatchingRow({
    super.key,
    required this.accountId,
    required this.type,
    required this.onOpen,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entries = ref.watch(continueWatchingProvider(accountId));
    final list = entries.asData?.value
            .where((e) =>
                e.item.type == type &&
                e.progress.fraction > 0.02 &&
                e.progress.fraction < 0.95)
            .toList() ??
        const [];
    if (list.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Text(
            'Continuer à regarder',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: LeoColors.textSecondary,
            ),
          ),
        ),
        SizedBox(
          height: 178,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            itemCount: list.length,
            separatorBuilder: (_, __) => const SizedBox(width: 10),
            itemBuilder: (context, index) {
              final e = list[index];
              return _ContinueCard(
                item: e.item,
                fraction: e.progress.fraction,
                onTap: () => onOpen(e.item),
              );
            },
          ),
        ),
      ],
    );
  }
}

class _ContinueCard extends StatefulWidget {
  final StreamItem item;
  final double fraction;
  final VoidCallback onTap;

  const _ContinueCard({
    required this.item,
    required this.fraction,
    required this.onTap,
  });

  @override
  State<_ContinueCard> createState() => _ContinueCardState();
}

class _ContinueCardState extends State<_ContinueCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: 104,
      child: InkWell(
        onTap: widget.onTap,
        onFocusChange: (f) => setState(() => _focused = f),
        borderRadius: BorderRadius.circular(10),
        focusColor: scheme.primary.withValues(alpha: 0.25),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _focused ? scheme.primary : Colors.transparent,
              width: 2.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      Container(
                        color: LeoColors.surfaceHigh,
                        child: widget.item.logoUrl != null &&
                                widget.item.logoUrl!.isNotEmpty
                            ? CachedNetworkImage(
                                cacheManager: LeoCacheManager.instance,
                                imageUrl: widget.item.logoUrl!,
                                fit: BoxFit.cover,
                                errorWidget: (_, __, ___) => const Icon(
                                    Icons.movie_outlined,
                                    color: Colors.white24),
                                placeholder: (_, __) => const SizedBox(),
                              )
                            : const Icon(Icons.movie_outlined,
                                color: Colors.white24, size: 32),
                      ),
                      // voile pour lisibilité de la barre de progression
                      const Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        height: 14,
                        child: ColoredBox(color: Colors.black54),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 5,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: widget.fraction,
                              minHeight: 4,
                              backgroundColor: Colors.white24,
                              valueColor: const AlwaysStoppedAnimation(
                                  LeoColors.amber),
                            ),
                          ),
                        ),
                      ),
                      const Positioned(
                        right: 4,
                        top: 4,
                        child: Icon(Icons.play_circle_fill,
                            color: Colors.white70, size: 20),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Text(
                  widget.item.name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, height: 1.15),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

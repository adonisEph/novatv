import '../../core/cache/leo_cache.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/input/tv_text_field.dart';
import 'continue_watching_row.dart';
import '../../core/models/content.dart';
import '../../core/storage/database.dart';
import '../../state/providers.dart';

/// Shared browsing UI for movies and series: category rail + poster grid
/// with search and favorites.
class PosterBrowser extends ConsumerStatefulWidget {
  final ContentType type;
  final String title;
  final void Function(StreamItem item) onOpen;

  const PosterBrowser({
    super.key,
    required this.type,
    required this.title,
    required this.onOpen,
  });

  @override
  ConsumerState<PosterBrowser> createState() => _PosterBrowserState();
}

class _PosterBrowserState extends ConsumerState<PosterBrowser> {
  String? _category;
  String _search = '';
  bool _searching = false;
  bool _favoritesOnly = false;
  final _searchCtrl = TextEditingController();

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(activeAccountProvider);
    if (account == null) {
      return Scaffold(body: Center(child: Text('Aucun compte actif')));
    }
    final accountId = account.id!;

    final categories = ref.watch(
        categoriesProvider((accountId: accountId, type: widget.type)));
    final items = ref.watch(streamsProvider((
      accountId: accountId,
      type: widget.type,
      categoryId: _category,
      search: _search.isEmpty ? null : _search,
    )));
    final favorites = ref.watch(
        favoritesProvider((accountId: accountId, type: widget.type)));

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TvTextField(
                controller: _searchCtrl,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Rechercher (${widget.title.toLowerCase()})…',
                  border: InputBorder.none,
                ),
                onChanged: (v) => setState(() => _search = v),
              )
            : Text(widget.title),
        actions: [
          IconButton(
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () => setState(() {
              _searching = !_searching;
              if (!_searching) {
                _searchCtrl.clear();
                _search = '';
              }
            }),
          ),
          IconButton(
            icon: Icon(
              _favoritesOnly ? Icons.star : Icons.star_border,
              color: _favoritesOnly ? Colors.amber : null,
            ),
            tooltip: 'Favoris',
            onPressed: () =>
                setState(() => _favoritesOnly = !_favoritesOnly),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 640;
          final categorySelector = categories.when(
            loading: () =>
                const Center(child: LinearProgressIndicator()),
            error: (e, _) => Center(child: Text('$e')),
            data: (cats) {
              final labels = <(String?, String)>[
                (null, 'Toutes'),
                for (final c in cats) (c.id, c.name),
              ];
              if (!wide) {
                return ListView(
                  scrollDirection: Axis.horizontal,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                  children: [
                    for (final (id, label) in labels)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(label),
                          selected: _category == id,
                          onSelected: (_) =>
                              setState(() => _category = id),
                          visualDensity: VisualDensity.compact,
                        ),
                      ),
                  ],
                );
              }
              return ListView(
                children: [
                  for (final (id, label) in labels)
                    ListTile(
                      dense: true,
                      selected: _category == id,
                      selectedTileColor:
                          Colors.white.withValues(alpha: 0.08),
                      title: Text(label,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      onTap: () => setState(() => _category = id),
                    ),
                ],
              );
            },
          );

          final grid = items.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => Center(child: Text('$e')),
              data: (list) {
                final favIds = favorites.asData?.value ?? {};
                final visible = _favoritesOnly
                    ? list.where((i) => favIds.contains(i.streamId)).toList()
                    : list;
                if (visible.isEmpty) {
                  return const Center(
                    child: Text('Rien à afficher',
                        style: TextStyle(color: Colors.white54)),
                  );
                }
                return GridView.builder(
                  padding: const EdgeInsets.all(12),
                  gridDelegate:
                      const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 140,
                    childAspectRatio: 0.66,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 10,
                  ),
                  itemCount: visible.length,
                  itemBuilder: (context, index) {
                    final item = visible[index];
                    return _PosterCard(
                      item: item,
                      isFavorite: favIds.contains(item.streamId),
                      onTap: () => widget.onOpen(item),
                      onToggleFavorite: () async {
                        final added = await AppDatabase.toggleFavorite(
                            accountId, widget.type, item.streamId);
                        pushFavoriteIfSynced(
                            accountId, widget.type, item.streamId, added);
                        ref.invalidate(favoritesProvider((
                          accountId: accountId,
                          type: widget.type,
                        )));
                      },
                    );
                  },
                );
              },
            );

          final gridWithContinue = Column(
            children: [
              ContinueWatchingRow(
                accountId: accountId,
                type: widget.type,
                onOpen: widget.onOpen,
              ),
              Expanded(child: grid),
            ],
          );

          if (wide) {
            return Row(
              children: [
                SizedBox(width: 190, child: categorySelector),
                const VerticalDivider(width: 1),
                Expanded(child: gridWithContinue),
              ],
            );
          }
          return Column(
            children: [
              SizedBox(height: 52, child: categorySelector),
              const Divider(height: 1),
              Expanded(child: gridWithContinue),
            ],
          );
        },
      ),
    );
  }
}

class _PosterCard extends StatefulWidget {
  final StreamItem item;
  final bool isFavorite;
  final VoidCallback onTap;
  final VoidCallback onToggleFavorite;

  const _PosterCard({
    required this.item,
    required this.isFavorite,
    required this.onTap,
    required this.onToggleFavorite,
  });

  @override
  State<_PosterCard> createState() => _PosterCardState();
}

class _PosterCardState extends State<_PosterCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: _focused ? scheme.primary : Colors.transparent,
          width: 3,
        ),
      ),
      child: InkWell(
        onTap: widget.onTap,
        onFocusChange: (f) => setState(() => _focused = f),
        focusColor: scheme.primary.withValues(alpha: 0.25),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (widget.item.logoUrl != null &&
                      widget.item.logoUrl!.isNotEmpty)
                    CachedNetworkImage(
                      cacheManager: LeoCacheManager.instance,
                      imageUrl: widget.item.logoUrl!,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) => const _PosterFallback(),
                      placeholder: (_, __) => const _PosterFallback(),
                    )
                  else
                    const _PosterFallback(),
                  Positioned(
                    top: 2,
                    right: 2,
                    child: InkWell(
                      onTap: widget.onToggleFavorite,
                      child: Padding(
                        padding: const EdgeInsets.all(4),
                        child: Icon(
                          widget.isFavorite
                              ? Icons.star
                              : Icons.star_border,
                          size: 18,
                          color: widget.isFavorite
                              ? Colors.amber
                              : Colors.white54,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(6),
              child: Text(
                widget.item.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback();

  @override
  Widget build(BuildContext context) {
    return Container(
      color: const Color(0xFF1B2230),
      child: const Icon(Icons.movie, color: Colors.white24, size: 40),
    );
  }
}

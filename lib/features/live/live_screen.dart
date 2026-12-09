import '../../core/cache/leo_cache.dart';
import '../../core/theme.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/input/tv_text_field.dart';
import '../../core/models/content.dart';
import '../../core/storage/database.dart';
import '../../state/providers.dart';
import '../player/player_screen.dart';
import 'epg_grid_screen.dart';

final _categoryProvider =
    NotifierProvider.autoDispose<_CategorySelection, String?>(
        _CategorySelection.new);

class _CategorySelection extends Notifier<String?> {
  @override
  String? build() => null;
  void select(String? id) => state = id;
}

final _searchProvider =
    NotifierProvider.autoDispose<_Search, String>(_Search.new);

class _Search extends Notifier<String> {
  @override
  String build() => '';
  void set(String v) => state = v;
}

class LiveScreen extends ConsumerStatefulWidget {
  const LiveScreen({super.key});

  @override
  ConsumerState<LiveScreen> createState() => _LiveScreenState();
}

class _LiveScreenState extends ConsumerState<LiveScreen> {
  bool _searching = false;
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
      return const Scaffold(body: Center(child: Text('Aucun compte actif')));
    }
    final accountId = account.id!;
    final selectedCat = ref.watch(_categoryProvider);
    final search = ref.watch(_searchProvider);

    final categories = ref.watch(
        categoriesProvider((accountId: accountId, type: ContentType.live)));
    final streams = ref.watch(streamsProvider((
      accountId: accountId,
      type: ContentType.live,
      categoryId: selectedCat == '__fav__' ? null : selectedCat,
      search: search.isEmpty ? null : search,
    )));
    final count = ref.watch(
        streamCountProvider((accountId: accountId, type: ContentType.live)));

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TvTextField(
                controller: _searchCtrl,
                autofocus: true,
                decoration: const InputDecoration(
                  hintText: 'Rechercher une chaîne…',
                  border: InputBorder.none,
                ),
                onChanged: (v) => ref.read(_searchProvider.notifier).set(v),
              )
            : const Text('TV en direct'),
        actions: [
          IconButton(
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () {
              setState(() {
                _searching = !_searching;
                if (!_searching) {
                  _searchCtrl.clear();
                  ref.read(_searchProvider.notifier).set('');
                }
              });
            },
          ),
          IconButton(
            icon: const Icon(Icons.grid_view_rounded),
            tooltip: 'Guide TV',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const EpgGridScreen()),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: 'Resynchroniser',
            onPressed: () =>
                ref.read(syncStateProvider.notifier).sync(account),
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
            data: (cats) => _CategorySelector(
              cats: cats,
              selectedCat: selectedCat,
              horizontal: !wide,
              onSelect: (id) =>
                  ref.read(_categoryProvider.notifier).select(id),
            ),
          );

          final channelList = streams.when(
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Center(child: Text('$e')),
            data: (items) {
              if (items.isEmpty && selectedCat != '__fav__') {
                final total = count.asData?.value ?? 0;
                return Center(
                  child: Text(
                    total == 0
                        ? 'Catalogue vide — synchronisez depuis les réglages'
                        : 'Aucune chaîne dans cette vue',
                    style: const TextStyle(color: Colors.white54),
                  ),
                );
              }
              return _ChannelListView(
                items: items,
                accountId: accountId,
                favoritesOnly: selectedCat == '__fav__',
              );
            },
          );

          if (wide) {
            return Row(
              children: [
                SizedBox(width: 190, child: categorySelector),
                const VerticalDivider(width: 1),
                Expanded(child: channelList),
              ],
            );
          }
          // Phone: horizontal chips above the list, full width for channels.
          return Column(
            children: [
              SizedBox(height: 52, child: categorySelector),
              const Divider(height: 1),
              Expanded(child: channelList),
            ],
          );
        },
      ),
    );
  }
}

class _CategorySelector extends StatelessWidget {
  final List<Category> cats;
  final String? selectedCat;
  final bool horizontal;
  final void Function(String? id) onSelect;

  const _CategorySelector({
    required this.cats,
    required this.selectedCat,
    required this.horizontal,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context) {
    final labels = <(String?, String)>[
      (null, 'Toutes'),
      ('__fav__', '★ Favoris'),
      for (final c in cats) (c.id, c.name),
    ];

    if (horizontal) {
      return ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        children: [
          for (final (id, label) in labels)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(label),
                selected: selectedCat == id,
                onSelected: (_) => onSelect(id),
                visualDensity: VisualDensity.compact,
              ),
            ),
        ],
      );
    }

    return ListView(
      children: [
        for (final (id, label) in labels)
          _CategoryTile(
            label: label,
            selected: selectedCat == id,
            onTap: () => onSelect(id),
          ),
      ],
    );
  }
}

class _CategoryTile extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;
  const _CategoryTile(
      {required this.label, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      selected: selected,
      selectedTileColor: Colors.white.withValues(alpha: 0.08),
      title: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onTap,
    );
  }
}

class _ChannelListView extends ConsumerWidget {
  final List<StreamItem> items;
  final int accountId;
  final bool favoritesOnly;

  const _ChannelListView({
    required this.items,
    required this.accountId,
    required this.favoritesOnly,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final favorites = ref.watch(
        favoritesProvider((accountId: accountId, type: ContentType.live)));

    final favIds = favorites.asData?.value ?? {};
    final visible = favoritesOnly
        ? items.where((i) => favIds.contains(i.streamId)).toList()
        : items;

    if (visible.isEmpty) {
      return const Center(
        child: Text('Aucun favori — touchez ★ sur une chaîne',
            style: TextStyle(color: Colors.white54)),
      );
    }

    return ListView.builder(
      itemCount: visible.length,
      itemBuilder: (context, index) {
        final item = visible[index];
        final isFav = favIds.contains(item.streamId);
        return _ChannelTile(
          item: item,
          accountId: accountId,
          isFavorite: isFav,
          zapList: visible,
          zapIndex: index,
        );
      },
    );
  }
}

/// Channel row with strong TV focus feedback (border + background flash).
class _ChannelTile extends StatefulWidget {
  final StreamItem item;
  final int accountId;
  final bool isFavorite;
  final List<StreamItem> zapList;
  final int zapIndex;

  const _ChannelTile({
    required this.item,
    required this.accountId,
    required this.isFavorite,
    required this.zapList,
    required this.zapIndex,
  });

  @override
  State<_ChannelTile> createState() => _ChannelTileState();
}

class _ChannelTileState extends State<_ChannelTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final item = widget.item;
    final isFav = widget.isFavorite;
    final accountId = widget.accountId;
    return Container(
      decoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: _focused ? scheme.primary : Colors.transparent,
            width: 4,
          ),
        ),
        color: _focused
            ? scheme.primary.withValues(alpha: 0.18)
            : Colors.transparent,
      ),
      child: Consumer(
        builder: (context, ref, _) => InkWell(
          onFocusChange: (f) => setState(() => _focused = f),
          onTap: () {
            context.push('/player',
                extra: PlayerArgs(
                  item: item,
                  accountId: accountId,
                  zapList: widget.zapList,
                  zapIndex: widget.zapIndex,
                ));
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                Container(
                  width: 56,
                  height: 38,
                  decoration: BoxDecoration(
                    color: LeoColors.surfaceHigh,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  padding: const EdgeInsets.all(3),
                  child: item.logoUrl != null && item.logoUrl!.isNotEmpty
                      ? CachedNetworkImage(
                          cacheManager: LeoCacheManager.instance,
                          imageUrl: item.logoUrl!,
                          fit: BoxFit.contain,
                          errorWidget: (_, __, ___) => const Icon(
                              Icons.tv,
                              color: Colors.white38,
                              size: 20),
                          placeholder: (_, __) => const Icon(Icons.tv,
                              color: Colors.white24, size: 20),
                        )
                      : const Icon(Icons.tv, color: Colors.white38, size: 20),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      _NowPlaying(accountId: accountId, item: item),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: Icon(isFav ? Icons.star : Icons.star_border,
                      color: isFav ? LeoColors.amber : Colors.white38,
                      size: 22),
                  onPressed: () async {
                    final added = await AppDatabase.toggleFavorite(
                        accountId, ContentType.live, item.streamId);
                    pushFavoriteIfSynced(
                        accountId, ContentType.live, item.streamId, added);
                    ref.invalidate(favoritesProvider(
                        (accountId: accountId, type: ContentType.live)));
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NowPlaying extends ConsumerWidget {
  final int accountId;
  final StreamItem item;
  const _NowPlaying({required this.accountId, required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = item.epgChannelId ?? item.streamId;
    final program = ref.watch(
        currentProgramProvider((accountId: accountId, channelKey: key)));
    final p = program.asData?.value;
    if (p == null) {
      return const SizedBox.shrink();
    }
    return Text(
      p.title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 12, color: Colors.white54),
    );
  }
}

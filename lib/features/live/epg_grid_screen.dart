import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../core/models/content.dart';
import '../../core/storage/database.dart';
import '../../state/providers.dart';
import '../player/player_screen.dart';

/// TV guide: one row per channel, programs over the next hours,
/// horizontally scrollable. Channels without EPG data still appear.
class EpgGridScreen extends ConsumerWidget {
  const EpgGridScreen({super.key});

  static const _hourWidth = 220.0;
  static const _rowHeight = 64.0;
  static const _channelColWidth = 160.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(activeAccountProvider);
    if (account == null) {
      return const Scaffold(body: Center(child: Text('Aucun compte')));
    }
    final accountId = account.id!;
    final channels = ref.watch(streamsProvider((
      accountId: accountId,
      type: ContentType.live,
      categoryId: null,
      search: null,
    )));

    final windowStart = DateTime.now().subtract(const Duration(minutes: 30));
    final hours = 6;
    final windowEnd = windowStart.add(Duration(hours: hours));

    return Scaffold(
      appBar: AppBar(title: const Text('Guide TV')),
      body: channels.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('$e')),
        data: (items) {
          if (items.isEmpty) {
            return const Center(
              child: Text('Aucune chaîne synchronisée',
                  style: TextStyle(color: Colors.white54)),
            );
          }
          return Column(
            children: [
              // Time ruler
              Row(
                children: [
                  const SizedBox(width: _channelColWidth),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      physics: const ClampingScrollPhysics(),
                      child: Row(
                        children: [
                          for (var h = 0; h < hours; h++)
                            SizedBox(
                              width: _hourWidth,
                              child: Text(
                                DateFormat.Hm().format(windowStart.add(
                                    Duration(
                                        minutes: (h * 60) -
                                            windowStart.minute % 60))),
                                style: const TextStyle(
                                    fontSize: 12, color: Colors.white54),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  itemCount: items.length > 200 ? 200 : items.length,
                  itemBuilder: (context, index) {
                    final channel = items[index];
                    return _EpgRow(
                      accountId: accountId,
                      channel: channel,
                      windowStart: windowStart,
                      windowEnd: windowEnd,
                      hourWidth: _hourWidth,
                      channelColWidth: _channelColWidth,
                      rowHeight: _rowHeight,
                    );
                  },
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _EpgRow extends ConsumerWidget {
  final int accountId;
  final StreamItem channel;
  final DateTime windowStart;
  final DateTime windowEnd;
  final double hourWidth;
  final double channelColWidth;
  final double rowHeight;

  const _EpgRow({
    required this.accountId,
    required this.channel,
    required this.windowStart,
    required this.windowEnd,
    required this.hourWidth,
    required this.channelColWidth,
    required this.rowHeight,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = channel.epgChannelId ?? channel.streamId;
    final programsAsync = ref.watch(_channelEpgProvider(
        (accountId: accountId, channelKey: key)));

    return SizedBox(
      height: rowHeight,
      child: Row(
        children: [
          InkWell(
            onTap: () => context.push('/player',
                extra: PlayerArgs(item: channel, accountId: accountId)),
            child: SizedBox(
              width: channelColWidth,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    channel.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: programsAsync.when(
              loading: () => const SizedBox.shrink(),
              error: (_, __) => const SizedBox.shrink(),
              data: (programs) {
                if (programs.isEmpty) {
                  return const Align(
                    alignment: Alignment.centerLeft,
                    child: Text('Pas de programme',
                        style:
                            TextStyle(fontSize: 11, color: Colors.white24)),
                  );
                }
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final p in programs)
                        _ProgramTile(
                          program: p,
                          width: _widthFor(p, windowStart, hourWidth),
                          onTap: () => context.push('/player',
                              extra: PlayerArgs(
                                  item: channel, accountId: accountId)),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  double _widthFor(EpgProgram p, DateTime windowStart, double hourWidth) {
    final start =
        p.start.isBefore(windowStart) ? windowStart : p.start;
    final minutes = p.stop.difference(start).inMinutes.clamp(5, 600);
    return minutes / 60 * hourWidth;
  }
}

final _channelEpgProvider = FutureProvider.autoDispose
    .family<List<EpgProgram>, ({int accountId, String channelKey})>(
        (ref, q) async {
  ref.watch(epgRefreshProvider);
  return AppDatabase.epgForChannel(q.accountId, q.channelKey);
});

class _ProgramTile extends StatelessWidget {
  final EpgProgram program;
  final double width;
  final VoidCallback onTap;

  const _ProgramTile(
      {required this.program, required this.width, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final live = program.isLive;
    return InkWell(
      onTap: onTap,
      child: Container(
        width: width,
        height: 56,
        margin: const EdgeInsets.symmetric(vertical: 4, horizontal: 1),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: live
              ? const Color(0xFF24405F)
              : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(4),
          border: live
              ? Border.all(color: const Color(0xFF4C8DFF), width: 1)
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              program.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11),
            ),
            Text(
              '${DateFormat.Hm().format(program.start)} – ${DateFormat.Hm().format(program.stop)}',
              style: const TextStyle(fontSize: 9, color: Colors.white38),
            ),
          ],
        ),
      ),
    );
  }
}

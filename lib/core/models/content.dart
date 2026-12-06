enum ContentType { live, movie, series }

class Category {
  final String id;
  final String name;
  final ContentType type;

  const Category({required this.id, required this.name, required this.type});
}

/// One playable or browsable catalog entry: a live channel, a movie,
/// or a series (whose episodes are fetched separately).
class StreamItem {
  final String streamId;
  final ContentType type;
  final String name;
  final String? logoUrl;
  final String? categoryId;

  /// Direct URL for M3U accounts. Null for Xtream accounts — the URL is
  /// built on demand from server + credentials + id.
  final String? directUrl;

  final String? containerExtension;
  final double? rating;
  final String? epgChannelId;

  const StreamItem({
    required this.streamId,
    required this.type,
    required this.name,
    this.logoUrl,
    this.categoryId,
    this.directUrl,
    this.containerExtension,
    this.rating,
    this.epgChannelId,
  });

  Map<String, Object?> toMap(int accountId) => {
        'account_id': accountId,
        'stream_id': streamId,
        'type': type.name,
        'name': name,
        'logo': logoUrl,
        'category_id': categoryId,
        'direct_url': directUrl,
        'container_ext': containerExtension,
        'rating': rating,
        'epg_channel_id': epgChannelId,
      };

  static StreamItem fromMap(Map<String, Object?> m) => StreamItem(
        streamId: m['stream_id'] as String,
        type: ContentType.values.byName(m['type'] as String),
        name: m['name'] as String,
        logoUrl: m['logo'] as String?,
        categoryId: m['category_id'] as String?,
        directUrl: m['direct_url'] as String?,
        containerExtension: m['container_ext'] as String?,
        rating: m['rating'] as double?,
        epgChannelId: m['epg_channel_id'] as String?,
      );
}

class Episode {
  final String episodeId;
  final int seasonNumber;
  final int episodeNumber;
  final String title;
  final String? plot;
  final String? stillUrl;
  final int? durationSecs;
  final String? containerExtension;

  const Episode({
    required this.episodeId,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.title,
    this.plot,
    this.stillUrl,
    this.durationSecs,
    this.containerExtension,
  });
}

class SeriesInfo {
  final String seriesId;
  final String name;
  final String? coverUrl;
  final String? plot;
  final String? genre;
  final double? rating;
  final List<Episode> episodes;

  const SeriesInfo({
    required this.seriesId,
    required this.name,
    this.coverUrl,
    this.plot,
    this.genre,
    this.rating,
    required this.episodes,
  });
}

class VodInfo {
  final String streamId;
  final String name;
  final String? coverUrl;
  final String? plot;
  final String? genre;
  final String? director;
  final String? cast;
  final double? rating;
  final int? durationSecs;
  final String? containerExtension;

  const VodInfo({
    required this.streamId,
    required this.name,
    this.coverUrl,
    this.plot,
    this.genre,
    this.director,
    this.cast,
    this.rating,
    this.durationSecs,
    this.containerExtension,
  });
}

class EpgProgram {
  final String channelKey; // epg channel id or stream id
  final DateTime start;
  final DateTime stop;
  final String title;
  final String? description;

  const EpgProgram({
    required this.channelKey,
    required this.start,
    required this.stop,
    required this.title,
    this.description,
  });

  bool get isLive {
    final now = DateTime.now();
    return !now.isBefore(start) && now.isBefore(stop);
  }
}

class WatchProgress {
  final ContentType type;
  final String streamId;
  final int positionMs;
  final int durationMs;
  final DateTime updatedAt;

  const WatchProgress({
    required this.type,
    required this.streamId,
    required this.positionMs,
    required this.durationMs,
    required this.updatedAt,
  });

  double get fraction =>
      durationMs > 0 ? (positionMs / durationMs).clamp(0.0, 1.0) : 0.0;
}

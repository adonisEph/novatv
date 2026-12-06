import '../models/content.dart';

class M3uEntry {
  final String name;
  final String url;
  final String? logoUrl;
  final String? groupTitle;
  final String? tvgId;
  final String? tvgName;

  const M3uEntry({
    required this.name,
    required this.url,
    this.logoUrl,
    this.groupTitle,
    this.tvgId,
    this.tvgName,
  });
}

/// Tolerant M3U/M3U8 parser.
///
/// Where WESOPRO rejects valid playlists as "invalid", this parser:
///  - accepts \n, \r\n and \r line endings
///  - does not require the #EXTM3U header (many providers omit it)
///  - tolerates malformed attribute quoting and extra unknown attributes
///  - skips entries without a URL instead of failing the whole file
///  - handles #EXTGRP as a fallback group and tvg-logo url-encoded variants
class M3uParser {
  static final _attrRe = RegExp(r'([\w-]+)="([^"]*)"');
  static final _extinfRe = RegExp(r'^#EXTINF\s*:\s*-?\d*[^,]*,\s*(.*)$');

  static List<M3uEntry> parse(String content) {
    final entries = <M3uEntry>[];
    final lines = content.split(RegExp(r'\r\n|\r|\n'));

    String? pendingName;
    Map<String, String>? pendingAttrs;

    for (var rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTINF')) {
        final attrs = <String, String>{};
        for (final m in _attrRe.allMatches(line)) {
          attrs[m.group(1)!.toLowerCase()] = m.group(2)!;
        }
        final nameMatch = _extinfRe.firstMatch(line);
        pendingName = nameMatch?.group(1)?.trim();
        pendingAttrs = attrs;
      } else if (line.startsWith('#EXTGRP:')) {
        final group = line.substring(8).trim();
        pendingAttrs ??= {};
        pendingAttrs!['group-title'] = pendingAttrs!['group-title'] ?? group;
      } else if (line.startsWith('#')) {
        // other directive — ignore
        continue;
      } else {
        // URL line
        final url = line;
        if (!_looksLikeUrl(url)) {
          pendingName = null;
          pendingAttrs = null;
          continue;
        }
        var name = pendingName ?? '';
        if (name.isEmpty) {
          // derive from URL last segment
          final segs = url.split('/');
          name = segs.isNotEmpty ? segs.last : url;
        }
        entries.add(M3uEntry(
          name: name,
          url: url,
          logoUrl: pendingAttrs?['tvg-logo'],
          groupTitle: pendingAttrs?['group-title'],
          tvgId: pendingAttrs?['tvg-id'],
          tvgName: pendingAttrs?['tvg-name'],
        ));
        pendingName = null;
        pendingAttrs = null;
      }
    }
    return entries;
  }

  static bool _looksLikeUrl(String s) =>
      s.startsWith('http://') ||
      s.startsWith('https://') ||
      s.startsWith('rtmp://') ||
      s.startsWith('rtsp://');

  /// Groups flat entries into categories + live channel items.
  /// Movies/series heuristics (VOD in M3U playlists) are left to the caller;
  /// by convention entries whose group contains "VOD"/"movie"/"film" or whose
  /// URL path contains /movie/ are VOD, /series/ are series.
  static List<StreamItem> toStreamItems(List<M3uEntry> entries) {
    return [
      for (final e in entries)
        StreamItem(
          streamId: e.url.hashCode.toRadixString(16),
          type: _typeOf(e),
          name: e.name,
          logoUrl: e.logoUrl,
          categoryId: e.groupTitle ?? 'Autres',
          directUrl: e.url,
          epgChannelId: e.tvgId,
        ),
    ];
  }

  static ContentType _typeOf(M3uEntry e) {
    final haystack = '${e.groupTitle ?? ''} ${e.url}'.toLowerCase();
    if (haystack.contains('/series/') || haystack.contains('série') ||
        haystack.contains('serie') || haystack.contains('series')) {
      return ContentType.series;
    }
    if (haystack.contains('/movie/') || haystack.contains('vod') ||
        haystack.contains('film') || haystack.contains('movie')) {
      return ContentType.movie;
    }
    return ContentType.live;
  }
}

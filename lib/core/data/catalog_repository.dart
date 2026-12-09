import 'dart:io';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../m3u/m3u_parser.dart';
import '../net/iptv_headers.dart';
import '../m3u/xmltv_parser.dart';
import '../models/account.dart';
import '../models/content.dart';
import '../storage/database.dart';
import '../xtream/xtream_client.dart';

class CatalogSyncResult {
  final int liveCount;
  final int movieCount;
  final int seriesCount;
  final List<String> warnings;

  const CatalogSyncResult({
    required this.liveCount,
    required this.movieCount,
    required this.seriesCount,
    this.warnings = const [],
  });

  int get total => liveCount + movieCount + seriesCount;
}

/// Orchestrates fetching a provider's catalog (Xtream or M3U) and
/// persisting it in the local cache.
class CatalogRepository {
  final Account account;
  final Dio _dio;

  CatalogRepository(this.account, {Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              // Première sync d'un gros catalogue sur Wi-Fi lent :
              // les JSON fournisseurs atteignent 20-30 Mo.
              receiveTimeout: const Duration(minutes: 3),
              headers: iptvHttpHeaders(),
            ));

  XtreamClient get xtream => XtreamClient(
        serverUrl: account.serverUrl!,
        username: account.username!,
        password: account.password!,
      );

  /// Full refresh: categories + streams for live, VOD and series.
  /// Partial failures (e.g. series endpoint down) become warnings
  /// instead of failing the whole sync — the user keeps what works.
  Future<CatalogSyncResult> syncCatalog({
    void Function(String step)? onProgress,
  }) async {
    if (account.type == AccountType.xtream) {
      return _syncXtream(onProgress: onProgress);
    }
    return _syncM3u(onProgress: onProgress);
  }

  Future<CatalogSyncResult> _syncXtream({
    void Function(String step)? onProgress,
  }) async {
    final client = xtream;
    // Authentification d'abord : valide les identifiants et capture les
    // infos d'abonnement (expiration, connexions max) pour les Réglages.
    try {
      final info = await client.authenticate();
      final id = account.id;
      if (id != null) {
        await AppDatabase.setMeta(
            'xtream_status_$id', info.status ?? 'inconnu');
        await AppDatabase.setMeta('xtream_exp_$id',
            info.expiresAt?.millisecondsSinceEpoch.toString() ?? '');
        await AppDatabase.setMeta('xtream_maxconn_$id',
            info.maxConnections?.toString() ?? '');
      }
    } catch (_) {
      // on laisse la suite décider — les endpoints contenus répondront ou non
    }
    final warnings = <String>[];
    final categories = <Category>[];
    final items = <StreamItem>[];

    var liveCount = 0, movieCount = 0, seriesCount = 0;

    onProgress?.call('Chaînes en direct…');
    try {
      final cats = await client.liveCategories();
      final streams = await client.liveStreams();
      categories.addAll(cats);
      items.addAll(streams);
      liveCount = streams.length;
    } catch (e) {
      warnings.add('Live TV: $e');
    }

    onProgress?.call('Films…');
    try {
      final cats = await client.vodCategories();
      final streams = await client.vodStreams();
      categories.addAll(cats);
      items.addAll(streams);
      movieCount = streams.length;
    } catch (e) {
      warnings.add('Films: $e');
    }

    onProgress?.call('Séries…');
    try {
      final cats = await client.seriesCategories();
      final streams = await client.seriesList();
      categories.addAll(cats);
      items.addAll(streams);
      seriesCount = streams.length;
    } catch (e) {
      warnings.add('Séries: $e');
    }

    if (items.isEmpty) {
      throw XtreamConnectionException(
          'Aucun contenu récupéré — le serveur ne répond pas correctement');
    }

    onProgress?.call('Enregistrement local…');
    await AppDatabase.replaceCatalog(account.id!, categories, items);

    return CatalogSyncResult(
      liveCount: liveCount,
      movieCount: movieCount,
      seriesCount: seriesCount,
      warnings: warnings,
    );
  }

  Future<CatalogSyncResult> _syncM3u({
    void Function(String step)? onProgress,
  }) async {
    final url = account.playlistUrl;
    if (url == null || url.isEmpty) {
      throw XtreamConnectionException('URL de playlist manquante');
    }

    onProgress?.call('Téléchargement de la playlist…');
    String content;
    if (url.startsWith('http://') || url.startsWith('https://')) {
      final response = await _dio.get(url,
          options: Options(responseType: ResponseType.plain));
      content = response.data?.toString() ?? '';
    } else {
      throw XtreamConnectionException(
          'Seules les playlists en ligne (http/https) sont supportées pour le moment');
    }

    if (content.trim().isEmpty) {
      throw XtreamConnectionException('La playlist téléchargée est vide');
    }

    onProgress?.call('Analyse de la playlist…');
    final entries = M3uParser.parse(content);
    if (entries.isEmpty) {
      throw XtreamConnectionException(
          'Aucune chaîne trouvée dans la playlist');
    }

    final items = M3uParser.toStreamItems(entries);
    final groups = <String, ContentType>{};
    for (final item in items) {
      groups.putIfAbsent(item.categoryId ?? 'Autres', () => item.type);
    }
    final categories = [
      for (final g in groups.entries)
        Category(id: g.key, name: g.key, type: g.value),
    ];

    onProgress?.call('Enregistrement local…');
    await AppDatabase.replaceCatalog(account.id!, categories, items);

    return CatalogSyncResult(
      liveCount:
          items.where((i) => i.type == ContentType.live).length,
      movieCount:
          items.where((i) => i.type == ContentType.movie).length,
      seriesCount:
          items.where((i) => i.type == ContentType.series).length,
    );
  }

  /// Downloads and caches the XMLTV EPG (Xtream or custom URL).
  /// Large files — failures here must never block the rest of the app.
  Future<int> syncEpg({void Function(String step)? onProgress}) async {
    String? url;
    if (account.type == AccountType.xtream) {
      url = xtream.xmltvUrl;
    } else {
      url = account.epgUrl;
    }
    if (url == null || url.isEmpty) return 0;

    onProgress?.call('Téléchargement du guide TV…');
    File? tmp;
    try {
      // Téléchargement sur disque, jamais en mémoire : les XMLTV des
      // fournisseurs atteignent couramment 50-300 Mo — en RAM ils
      // tueraient l'app sur les box à faible mémoire.
      final dir = await getTemporaryDirectory();
      tmp = File('${dir.path}/leo-epg-download.xml');
      await _dio.download(
        url,
        tmp.path,
        options: Options(receiveTimeout: const Duration(minutes: 5)),
      );
      if (!await tmp.exists() || await tmp.length() == 0) return 0;

      onProgress?.call('Analyse du guide TV…');
      final content = await tmp.readAsString();
      // Parsing streaming (pas de DOM) + insertion batchée au fil de l'eau.
      final programs = XmltvParser.parseStream(content);
      await AppDatabase.replaceEpg(account.id!, programs);
      return 1; // succès — le décompte exact serait coûteux à produire
    } catch (_) {
      return 0; // EPG is best-effort
    } finally {
      try {
        await tmp?.delete();
      } catch (_) {}
    }
  }

  /// Builds the playable URL for a catalog item.
  String playableUrl(StreamItem item) {
    if (item.directUrl != null) return item.directUrl!;
    final client = xtream;
    switch (item.type) {
      case ContentType.live:
        return client.liveUrl(item.streamId);
      case ContentType.movie:
        return client.vodUrl(item.streamId,
            extension: item.containerExtension ?? 'mp4');
      case ContentType.series:
        return client.episodeUrl(item.streamId,
            extension: item.containerExtension ?? 'mp4');
    }
  }

  String episodeUrl(Episode ep) => xtream.episodeUrl(ep.episodeId,
      extension: ep.containerExtension ?? 'mp4');
}

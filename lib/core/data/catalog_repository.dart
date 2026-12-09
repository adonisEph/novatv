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

    var liveCount = 0, movieCount = 0, seriesCount = 0;

    // Sync streaming : les catalogues fournisseurs dépassent couramment
    // 100 000 contenus (50-100 Mo de JSON par type). Les éléments sont insérés
    // par lots au fil du téléchargement — la mémoire reste constante même sur
    // une box TV à 1 Go de RAM. Le type n'est vidé qu'à l'arrivée du premier
    // élément valide : un téléchargement vide ne détruit jamais l'existant.
    Future<int> syncType(
      String label,
      ContentType type,
      Future<List<Category>> Function() fetchCats,
      Stream<StreamItem> Function() items,
    ) async {
      onProgress?.call(label);
      final cats = await fetchCats();
      final buf = <StreamItem>[];
      var count = 0;
      var cleared = false;
      await for (final item in items()) {
        if (!cleared) {
          await AppDatabase.deleteStreamsOfType(account.id!, type.name);
          await AppDatabase.insertCategoriesBatch(account.id!, cats);
          cleared = true;
        }
        buf.add(item);
        count++;
        if (buf.length >= 400) {
          await AppDatabase.insertStreamBatch(account.id!, buf);
          buf.clear();
          onProgress?.call('$label ($count)…');
        }
      }
      if (buf.isNotEmpty) {
        await AppDatabase.insertStreamBatch(account.id!, buf);
      }
      return count;
    }

    // Les trois types sont téléchargés en parallèle : les panels génèrent ces
    // réponses très lentement (plusieurs minutes chacune) mais acceptent les
    // requêtes concurrentes — la sync complète prend ainsi le temps du plus
    // lent des trois au lieu de la somme.
    Future<int> guard(String label, Future<int> future) async {
      try {
        return await future;
      } catch (e) {
        warnings.add('$label: $e');
        return 0;
      }
    }

    final results = await Future.wait([
      guard(
          'Live TV',
          syncType('Chaînes en direct…', ContentType.live,
              client.liveCategories, client.liveStreamItems)),
      guard(
          'Films',
          syncType('Films…', ContentType.movie, client.vodCategories,
              client.vodStreamItems)),
      guard(
          'Séries',
          syncType('Séries…', ContentType.series, client.seriesCategories,
              client.seriesStreamItems)),
    ]);
    liveCount = results[0];
    movieCount = results[1];
    seriesCount = results[2];

    if (liveCount + movieCount + seriesCount == 0) {
      throw XtreamConnectionException(
          'Aucun contenu récupéré — le serveur ne répond pas correctement');
    }

    onProgress?.call('Enregistrement local…');
    await AppDatabase.markCatalogSynced(account.id!);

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
      // Parsing directement depuis le fichier, bloc par bloc : contrairement
      // à readAsString, la mémoire reste bornée à quelques Mo quelle que
      // soit la taille du flux — vital sur les box à 1-2 Go de RAM.
      final programs = XmltvParser.parseFile(tmp.path);
      await AppDatabase.replaceEpg(account.id!, programs);
      onProgress?.call('Association des programmes aux chaînes…');
      final matched = await AppDatabase.matchEpgByName(account.id!);
      // ignore: avoid_print
      print('[LEO-EPG] $matched chaînes appariées au guide par nom');
      return 1; // succès — le décompte exact serait coûteux à produire
    } catch (e) {
      // ignore: avoid_print
      print('[LEO-EPG] échec sync guide TV: $e');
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

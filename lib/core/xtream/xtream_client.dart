import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../models/content.dart';
import '../net/iptv_headers.dart';

/// Thrown when the panel rejects the credentials or the account expired.
class XtreamAuthException implements Exception {
  final String message;
  XtreamAuthException(this.message);
  @override
  String toString() => message;
}

/// Thrown when the server cannot be reached or answers garbage.
class XtreamConnectionException implements Exception {
  final String message;
  XtreamConnectionException(this.message);
  @override
  String toString() => message;
}

class XtreamServerInfo {
  final String baseUrl;
  final int? maxConnections;
  final String? status;
  final DateTime? expiresAt;
  final String? timezone;

  const XtreamServerInfo({
    required this.baseUrl,
    this.maxConnections,
    this.status,
    this.expiresAt,
    this.timezone,
  });
}

/// Robust Xtream Codes API client.
///
/// Unlike most IPTV apps, this client is strict about what it accepts and
/// forgiving about what panels return:
///  - server URLs are normalized (scheme, port, trailing path garbage)
///  - every payload field is parsed tolerantly (panels mix ints and strings)
///  - requests time out fast and retry idempotent GETs with backoff.
class XtreamClient {
  final String serverUrl; // normalized scheme://host[:port]
  final String username;
  final String password;
  final Dio _dio;

  XtreamClient({
    required this.serverUrl,
    required this.username,
    required this.password,
    Dio? dio,
  }) : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 30),
              headers: iptvHttpHeaders(),
              validateStatus: (_) => true,
            ));

  /// Normalizes a user-typed server URL into `scheme://host[:port]`.
  ///
  /// Accepts inputs like:
  ///   example.com              -> http://example.com
  ///   example.com:8080         -> http://example.com:8080
  ///   http://example.com/c/    -> http://example.com
  ///   https://example.com/player_api.php -> https://example.com
  ///
  /// Throws [FormatException] when nothing usable can be extracted.
  static String normalizeServerUrl(String raw) {
    var input = raw.trim();
    if (input.isEmpty) throw const FormatException('URL serveur vide');

    // Add scheme when missing so Uri.parse treats the host as a host.
    if (!input.contains('://')) input = 'http://$input';

    final uri = Uri.tryParse(input);
    if (uri == null || uri.host.isEmpty) {
      throw FormatException('URL serveur invalide: $raw');
    }

    final scheme = (uri.scheme == 'http' || uri.scheme == 'https')
        ? uri.scheme
        : 'http';
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '$scheme://${uri.host}$port';
  }

  String get _api =>
      '$serverUrl/player_api.php?username=${Uri.encodeQueryComponent(username)}&password=${Uri.encodeQueryComponent(password)}';

  Future<Response<dynamic>> _get(String url, {int retries = 2}) async {
    Object? lastError;
    for (var attempt = 0; attempt <= retries; attempt++) {
      try {
        return await _dio.get(url);
      } on DioException catch (e) {
        lastError = e;
        final transient = e.type == DioExceptionType.connectionTimeout ||
            e.type == DioExceptionType.receiveTimeout ||
            e.type == DioExceptionType.connectionError;
        if (!transient || attempt == retries) rethrow;
        await Future.delayed(Duration(milliseconds: 400 * (1 << attempt)));
      }
    }
    throw XtreamConnectionException('Échec réseau: $lastError');
  }

  dynamic _decode(Response<dynamic> response) {
    final data = response.data;
    if (data is Map || data is List) return data;
    if (data is String) {
      if (data.trim().isEmpty) return null;
      try {
        return jsonDecode(data);
      } catch (_) {
        throw XtreamConnectionException(
            'Réponse illisible du serveur (pas du JSON)');
      }
    }
    return null;
  }

  /// Les erreurs réseau peuvent contenir l'URL complète de la requête,
  /// identifiants inclus — on les masque systématiquement avant affichage.
  String _redact(String text) {
    var out = text.replaceAll(password, '***');
    out = out.replaceAll(username, '***');
    return out.replaceAllMapped(
        RegExp(r'(username|password)=[^&\s]+'), (m) => '${m[1]}=***');
  }

  /// Validates the credentials. Returns server/account info on success.
  Future<XtreamServerInfo> authenticate() async {
    Response<dynamic> raw;
    try {
      raw = await _get(_api);
    } on DioException catch (e) {
      final detail = e.error?.toString() ?? e.message ?? '';
      final short = detail.length > 180 ? detail.substring(0, 180) : detail;
      throw XtreamConnectionException(
          'Impossible de joindre le serveur (${e.type.name}: ${_redact(short)})');
    }
    final code = raw.statusCode ?? 0;
    if (code != 200) {
      final body = raw.data?.toString() ?? '';
      final excerpt = body.length > 150 ? body.substring(0, 150) : body;
      throw XtreamConnectionException(
          'Le serveur a répondu HTTP $code'
          '${excerpt.trim().isEmpty ? ' (page vide — filtrage IP probable, le serveur ne reconnaît pas cette connexion)' : ' : $excerpt'}');
    }
    dynamic decoded;
    try {
      decoded = _decode(raw);
    } on XtreamConnectionException {
      final body = raw.data?.toString() ?? '';
      final excerpt = body.length > 150 ? body.substring(0, 150) : body;
      throw XtreamConnectionException(
          'Réponse non-JSON du serveur : $excerpt');
    }
    if (decoded is! Map) {
      throw XtreamAuthException('Réponse inattendue du serveur');
    }
    final userInfo = decoded['user_info'];
    if (userInfo == null || userInfo is! Map) {
      throw XtreamAuthException(
          'Identifiants refusés — vérifiez utilisateur et mot de passe');
    }
    // Xtream renvoie user_info.auth = 0 pour de mauvais identifiants, dans
    // une structure par ailleurs valide — sans ce contrôle on afficherait
    // « Connexion réussie » à tort.
    final auth = userInfo['auth'];
    if (auth == 0 || auth == '0' || auth == false) {
      throw XtreamAuthException(
          'Identifiants refusés — vérifiez utilisateur et mot de passe');
    }
    final status = userInfo['status']?.toString();
    if (status != null && status != 'Active') {
      throw XtreamAuthException('Compte $status');
    }
    DateTime? expires;
    final expRaw = userInfo['exp_date']?.toString();
    if (expRaw != null && expRaw.isNotEmpty && expRaw != 'null') {
      final ts = int.tryParse(expRaw);
      if (ts != null) {
        expires = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
      }
    }
    return XtreamServerInfo(
      baseUrl: serverUrl,
      maxConnections: int.tryParse(userInfo['max_connections']?.toString() ?? ''),
      status: status,
      expiresAt: expires,
      timezone: (decoded['server_info'] as Map?)?['timezone']?.toString(),
    );
  }

  Future<dynamic> _action(String action, [String extra = '']) async {
    try {
      return _decode(await _get('$_api&action=$action$extra'));
    } on DioException catch (e) {
      throw XtreamConnectionException('Erreur réseau: ${e.message ?? e.type.name}');
    }
  }

  static String _s(dynamic v) => v?.toString() ?? '';
  static double? _rating(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toDouble();
    return double.tryParse(v.toString());
  }

  List<Category> _categories(dynamic decoded, ContentType type) {
    if (decoded is! List) return [];
    return [
      for (final c in decoded)
        if (c is Map && c['category_id'] != null)
          Category(
            id: _s(c['category_id']),
            name: _s(c['category_name']),
            type: type,
          ),
    ];
  }

  Future<List<Category>> liveCategories() async =>
      _categories(await _action('get_live_categories'), ContentType.live);

  Future<List<Category>> vodCategories() async =>
      _categories(await _action('get_vod_categories'), ContentType.movie);

  Future<List<Category>> seriesCategories() async =>
      _categories(await _action('get_series_categories'), ContentType.series);

  List<StreamItem> _streams(dynamic decoded, ContentType type) {
    if (decoded is! List) return [];
    final out = <StreamItem>[];
    for (final s in decoded) {
      final item = _streamItemFromJson(s, type);
      if (item != null) out.add(item);
    }
    return out;
  }

  StreamItem? _streamItemFromJson(dynamic s, ContentType type) {
    if (s is! Map) return null;
    final id = s['stream_id'] ?? s['series_id'];
    final name = s['name'];
    if (id == null || name == null || name.toString().trim().isEmpty) {
      return null; // skip corrupt entries instead of failing the whole list
    }
    return StreamItem(
      streamId: _s(id),
      type: type,
      name: _s(name),
      logoUrl: (s['stream_icon'] ?? s['cover'])?.toString(),
      categoryId: s['category_id']?.toString(),
      containerExtension: s['container_extension']?.toString(),
      rating: _rating(s['rating_5based'] ?? s['rating']),
      epgChannelId: s['epg_channel_id']?.toString(),
    );
  }

  /// Émet un à un les objets d'une réponse JSON de type tableau, au fil de
  /// l'arrivée des octets — sans jamais matérialiser la réponse entière.
  ///
  /// Vital ici : les catalogues fournisseurs pèsent 50 à 100+ Mo de JSON par
  /// endpoint (160 000+ films…), de quoi saturer la mémoire d'une box TV si
  /// on décodait tout d'un coup. Le parseur suit la profondeur d'accolades en
  /// tenant compte des chaînes de caractères et des échappements.
  Stream<dynamic> _streamJsonArray(String url) async* {
    Response<ResponseBody> raw;
    try {
      raw = await _dio.get<ResponseBody>(
        url,
        options: Options(
          responseType: ResponseType.stream,
          // les catalogues pèsent jusqu'à 100 Mo — le serveur met des minutes
          receiveTimeout: const Duration(minutes: 10),
        ),
      );
    } on DioException catch (e) {
      throw XtreamConnectionException(
          'Erreur réseau: ${e.message ?? e.type.name}');
    }
    final code = raw.statusCode ?? 0;
    if (code != 200) {
      throw XtreamConnectionException('Le serveur a répondu HTTP $code');
    }
    final bodyStream = raw.data?.stream;
    if (bodyStream == null) return;

    var depth = 0;
    var inString = false;
    var escape = false;
    var inObject = false;
    final buf = StringBuffer();

    await for (final chunk
        in bodyStream.cast<List<int>>().transform(utf8.decoder)) {
      for (var i = 0; i < chunk.length; i++) {
        final ch = chunk[i];
        if (!inObject) {
          // Tout ce qui précède le premier '{' (crochet d'ouverture,
          // virgules, espaces) est ignoré.
          if (ch == '{') {
            inObject = true;
            depth = 1;
            buf.write(ch);
          }
          continue;
        }
        if (inString) {
          buf.write(ch);
          if (escape) {
            escape = false;
          } else if (ch == '\\') {
            escape = true;
          } else if (ch == '"') {
            inString = false;
          }
          continue;
        }
        if (ch == '"') {
          inString = true;
          buf.write(ch);
        } else if (ch == '{' || ch == '[') {
          depth++;
          buf.write(ch);
        } else if (ch == '}' || ch == ']') {
          depth--;
          buf.write(ch);
          if (depth == 0) {
            final text = buf.toString();
            buf.clear();
            inObject = false;
            try {
              yield jsonDecode(text);
            } catch (_) {
              // élément corrompu : on le saute, pas la liste entière
            }
          }
        } else {
          buf.write(ch);
        }
      }
    }
  }

  Stream<StreamItem> _streamItems(String action, ContentType type) async* {
    await for (final obj in _streamJsonArray('$_api&action=$action')) {
      final item = _streamItemFromJson(obj, type);
      if (item != null) yield item;
    }
  }

  /// Versions streaming des listes de contenus — à privilégier pour la sync
  /// des catalogues volumineux.
  Stream<StreamItem> liveStreamItems() =>
      _streamItems('get_live_streams', ContentType.live);

  Stream<StreamItem> vodStreamItems() =>
      _streamItems('get_vod_streams', ContentType.movie);

  Stream<StreamItem> seriesStreamItems() =>
      _streamItems('get_series', ContentType.series);

  Future<List<StreamItem>> liveStreams() async =>
      _streams(await _action('get_live_streams'), ContentType.live);

  Future<List<StreamItem>> vodStreams() async =>
      _streams(await _action('get_vod_streams'), ContentType.movie);

  Future<List<StreamItem>> seriesList() async =>
      _streams(await _action('get_series'), ContentType.series);

  Future<VodInfo?> vodInfo(String vodId) async {
    final decoded = await _action('get_vod_info', '&vod_id=$vodId');
    if (decoded is! Map) return null;
    final info = decoded['info'];
    final movieData = decoded['movie_data'];
    if (info is! Map) return null;
    return VodInfo(
      streamId: vodId,
      name: _s(info['name'] ?? (movieData is Map ? movieData['name'] : '')),
      coverUrl: (info['cover_big'] ?? info['movie_image'])?.toString(),
      plot: info['plot']?.toString(),
      genre: info['genre']?.toString(),
      director: info['director']?.toString(),
      cast: info['cast'] ?? info['actors']?.toString(),
      rating: _rating(info['rating_5based'] ?? info['rating']),
      durationSecs: _parseDuration(info['duration']),
      containerExtension:
          (movieData is Map ? movieData['container_extension'] : null)
              ?.toString(),
    );
  }

  static int? _parseDuration(dynamic v) {
    if (v == null) return null;
    if (v is num) return v.toInt();
    final s = v.toString();
    final secs = int.tryParse(s);
    if (secs != null) return secs;
    // "01:45:00" or "1h 45min" style
    final parts = s.split(':');
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final sec = int.tryParse(parts[2]) ?? 0;
      return h * 3600 + m * 60 + sec;
    }
    return null;
  }

  Future<SeriesInfo?> seriesInfo(String seriesId) async {
    final decoded = await _action('get_series_info', '&series_id=$seriesId');
    if (decoded is! Map) return null;
    final info = decoded['info'];
    final episodesMap = decoded['episodes'];
    final episodes = <Episode>[];
    if (episodesMap is Map) {
      for (final entry in episodesMap.entries) {
        final seasonNo = int.tryParse(entry.key.toString()) ?? 0;
        if (entry.value is! List) continue;
        for (final e in entry.value as List) {
          if (e is! Map) continue;
          final epInfo = e['info'];
          episodes.add(Episode(
            episodeId: _s(e['id']),
            seasonNumber: seasonNo,
            episodeNumber:
                int.tryParse(_s(e['episode_num'])) ?? 0,
            title: _s(e['title']).isEmpty
                ? 'Épisode ${e['episode_num'] ?? '?'}'
                : _s(e['title']),
            plot: epInfo is Map ? epInfo['plot']?.toString() : null,
            stillUrl:
                epInfo is Map ? (epInfo['movie_image'] ?? epInfo['cover_big'])?.toString() : null,
            durationSecs: epInfo is Map ? _parseDuration(epInfo['duration']) : null,
            containerExtension: e['container_extension']?.toString(),
          ));
        }
      }
    }
    final i = info is Map ? info : const {};
    return SeriesInfo(
      seriesId: seriesId,
      name: _s(i['name']),
      coverUrl: (i['cover'] ?? i['backdrop_path'])?.toString(),
      plot: i['plot']?.toString(),
      genre: i['genre']?.toString(),
      rating: _rating(i['rating_5based'] ?? i['rating']),
      episodes: episodes,
    );
  }

  // ---- Stream URLs -------------------------------------------------------

  String liveUrl(String streamId, {String extension = 'm3u8'}) =>
      '$serverUrl/live/${Uri.encodeComponent(username)}/${Uri.encodeComponent(password)}/$streamId.$extension';

  String vodUrl(String streamId, {String extension = 'mp4'}) =>
      '$serverUrl/movie/${Uri.encodeComponent(username)}/${Uri.encodeComponent(password)}/$streamId.$extension';

  String episodeUrl(String episodeId, {String extension = 'mp4'}) =>
      '$serverUrl/series/${Uri.encodeComponent(username)}/${Uri.encodeComponent(password)}/$episodeId.$extension';

  String get xmltvUrl =>
      '$serverUrl/xmltv.php?username=${Uri.encodeComponent(username)}&password=${Uri.encodeComponent(password)}';

  // ---- EPG ---------------------------------------------------------------

  Future<List<EpgProgram>> shortEpg(String streamId, {int limit = 4}) async {
    final decoded =
        await _action('get_short_epg', '&stream_id=$streamId&limit=$limit');
    if (decoded is! Map) return [];
    final listings = decoded['epg_listings'];
    if (listings is! List) return [];
    return [
      for (final p in listings)
        if (p is Map)
          EpgProgram(
            channelKey: streamId,
            start: _epgTime(p['start_timestamp'] ?? p['start']),
            stop: _epgTime(p['stop_timestamp'] ?? p['end']),
            title: _decodeEpgText(p['title']),
            description: p['description'] != null
                ? _decodeEpgText(p['description'])
                : null,
          ),
    ];
  }

  static DateTime _epgTime(dynamic v) {
    if (v is num) return DateTime.fromMillisecondsSinceEpoch(v.toInt() * 1000);
    final ts = int.tryParse(v?.toString() ?? '');
    if (ts != null) return DateTime.fromMillisecondsSinceEpoch(ts * 1000);
    return DateTime.fromMillisecondsSinceEpoch(0);
  }

  /// Xtream panels base64-encode EPG text; decode when needed.
  static String _decodeEpgText(dynamic v) {
    final s = v?.toString() ?? '';
    if (s.isEmpty) return s;
    try {
      final bytes = base64Decode(s);
      return utf8.decode(bytes, allowMalformed: true);
    } catch (_) {
      return s;
    }
  }
}

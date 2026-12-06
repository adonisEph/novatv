import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/account.dart';
import '../models/content.dart';
import '../storage/database.dart';

/// Client for the Léo IPTV Cloudflare sync worker.
///
/// Sync is opt-in and family-scoped: the household shares one random key.
/// When no key is configured the app is 100% local — sync is a bonus,
/// never a requirement (offline-first by design).
class SyncClient {
  final Dio _dio;
  final String baseUrl;

  SyncClient(this.baseUrl, {Dio? dio})
      : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 20),
            ));

  static const _prefFamilyKey = 'sync_family_key';
  static const _prefWorkerUrl = 'sync_worker_url';

  /// Default worker URL once deployed; editable in settings for self-hosters.
  static const defaultWorkerUrl = 'https://leo-iptv-sync.jamesdjimby.workers.dev';

  static SyncClient? _cached;

  static Future<String?> familyKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefFamilyKey);
  }

  static Future<String?> workerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefWorkerUrl);
  }

  static Future<void> configure(String workerUrl, String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefWorkerUrl, workerUrl);
    await prefs.setString(_prefFamilyKey, key);
    _cached = SyncClient(workerUrl).._familyKey = key;
  }

  static Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefFamilyKey);
    await prefs.remove(_prefWorkerUrl);
    _cached = null;
  }

  /// Cached accessor — cheap enough to call on every favorite/progress event.
  static Future<SyncClient?> instance() async {
    if (_cached != null) return _cached;
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_prefWorkerUrl);
    final key = prefs.getString(_prefFamilyKey);
    if (url == null || key == null) return null;
    _cached = SyncClient(url).._familyKey = key;
    return _cached;
  }

  static Future<SyncClient?> restore() => instance();

  String? _familyKey;

  /// Stable, non-reversible reference for a provider account — the backend
  /// never sees the real server URL or credentials.
  static String accountRef(Account account) {
    final raw = account.type == AccountType.xtream
        ? 'xtream:${account.serverUrl}:${account.username}'
        : 'm3u:${account.playlistUrl}';
    return sha256.convert(utf8.encode(raw)).toString().substring(0, 24);
  }

  Future<void> pushFavorite(
      Account account, ContentType type, String streamId, bool added) async {
    final key = _familyKey;
    if (key == null) return;
    try {
      await _dio.put('$baseUrl/family/$key/favorites', data: {
        'changes': [
          {
            'accountRef': accountRef(account),
            'type': type.name,
            'streamId': streamId,
            'action': added ? 'add' : 'remove',
          },
        ],
      });
    } catch (_) {
      // sync failure must never break the local action
    }
  }

  Future<void> pushProgress(Account account, WatchProgress p) async {
    final key = _familyKey;
    if (key == null) return;
    try {
      await _dio.put('$baseUrl/family/$key/progress', data: {
        'items': [
          {
            'accountRef': accountRef(account),
            'type': p.type.name,
            'streamId': p.streamId,
            'positionMs': p.positionMs,
            'durationMs': p.durationMs,
            'updatedAt': p.updatedAt.millisecondsSinceEpoch,
          },
        ],
      });
    } catch (_) {}
  }

  /// Pulls remote favorites and merges them into the local database.
  Future<int> pullFavorites(Account account) async {
    final key = _familyKey;
    if (key == null) return 0;
    try {
      final response =
          await _dio.get('$baseUrl/family/$key/favorites');
      final list = response.data?['favorites'];
      if (list is! List) return 0;
      final ref = accountRef(account);
      var merged = 0;
      for (final f in list) {
        if (f is! Map || f['account_ref'] != ref) continue;
        final type = ContentType.values.asNameMap()[f['type']];
        final streamId = f['stream_id']?.toString();
        if (type == null || streamId == null) continue;
        final existing =
            await AppDatabase.favoriteIds(account.id!, type);
        if (!existing.contains(streamId)) {
          await AppDatabase.toggleFavorite(account.id!, type, streamId);
          merged++;
        }
      }
      return merged;
    } catch (_) {
      return 0;
    }
  }

  /// Pulls remote watch progress and merges newer entries into the local DB.
  Future<int> pullProgress(Account account) async {
    final key = _familyKey;
    if (key == null) return 0;
    try {
      final response = await _dio.get('$baseUrl/family/$key/progress');
      final list = response.data?['progress'];
      if (list is! List) return 0;
      final ref = accountRef(account);
      var merged = 0;
      for (final p in list) {
        if (p is! Map || p['account_ref'] != ref) continue;
        final type = ContentType.values.asNameMap()[p['type']];
        final streamId = p['stream_id']?.toString();
        final updatedMs = (p['updated_at'] as num?)?.toInt() ?? 0;
        if (type == null || streamId == null || updatedMs == 0) continue;
        final local =
            await AppDatabase.progress(account.id!, type, streamId);
        if (local != null &&
            local.updatedAt.millisecondsSinceEpoch >= updatedMs) {
          continue;
        }
        await AppDatabase.saveProgress(
          account.id!,
          WatchProgress(
            type: type,
            streamId: streamId,
            positionMs: (p['position_ms'] as num?)?.toInt() ?? 0,
            durationMs: (p['duration_ms'] as num?)?.toInt() ?? 0,
            updatedAt: DateTime.fromMillisecondsSinceEpoch(updatedMs),
          ),
        );
        merged++;
      }
      return merged;
    } catch (_) {
      return 0;
    }
  }

  /// Pushes all local favorites and progress for [account] — used when
  /// joining/enabling sync so existing data is not lost.
  Future<void> pushAll(Account account) async {
    final key = _familyKey;
    if (key == null) return;
    try {
      final changes = <Map<String, Object>>[];
      for (final type in ContentType.values) {
        final ids = await AppDatabase.favoriteIds(account.id!, type);
        for (final id in ids) {
          changes.add({
            'accountRef': accountRef(account),
            'type': type.name,
            'streamId': id,
            'action': 'add',
          });
        }
      }
      if (changes.isNotEmpty) {
        await _dio
            .put('$baseUrl/family/$key/favorites', data: {'changes': changes});
      }
      final items = <Map<String, Object>>[];
      for (final p in await AppDatabase.continueWatching(account.id!,
          limit: 500)) {
        items.add({
          'accountRef': accountRef(account),
          'type': p.type.name,
          'streamId': p.streamId,
          'positionMs': p.positionMs,
          'durationMs': p.durationMs,
          'updatedAt': p.updatedAt.millisecondsSinceEpoch,
        });
      }
      if (items.isNotEmpty) {
        await _dio
            .put('$baseUrl/family/$key/progress', data: {'items': items});
      }
    } catch (_) {}
  }

  /// Bidirectional sync: push local state, merge remote state.
  /// Returns (favoritesMerged, progressMerged).
  Future<(int, int)> syncNow(Account account) async {
    await pushAll(account);
    final favs = await pullFavorites(account);
    final prog = await pullProgress(account);
    return (favs, prog);
  }

  /// Validates that a family key exists on the worker.
  Future<bool> validateFamily(String key) async {
    try {
      final response = await _dio.get('$baseUrl/family/$key/favorites');
      return response.statusCode == 200;
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) return false;
      rethrow;
    }
  }

  /// Creates a new family on the worker and returns its key.
  Future<String> createFamily() async {
    final response = await _dio.post('$baseUrl/family');
    final key = response.data?['familyKey']?.toString();
    if (key == null) throw Exception('réponse inattendue du worker');
    return key;
  }
}

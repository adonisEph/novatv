import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/account.dart';
import '../models/content.dart';
import '../storage/database.dart';

/// Client for the NovaTV Cloudflare sync worker.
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

  static Future<String?> familyKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_prefFamilyKey);
  }

  static Future<void> configure(String workerUrl, String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefWorkerUrl, workerUrl);
    await prefs.setString(_prefFamilyKey, key);
  }

  static Future<void> disable() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefFamilyKey);
    await prefs.remove(_prefWorkerUrl);
  }

  static Future<SyncClient?> restore() async {
    final prefs = await SharedPreferences.getInstance();
    final url = prefs.getString(_prefWorkerUrl);
    final key = prefs.getString(_prefFamilyKey);
    if (url == null || key == null) return null;
    return SyncClient(url).._familyKey = key;
  }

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

  /// Creates a new family on the worker and returns its key.
  Future<String> createFamily() async {
    final response = await _dio.post('$baseUrl/family');
    final key = response.data?['familyKey']?.toString();
    if (key == null) throw Exception('réponse inattendue du worker');
    return key;
  }

}

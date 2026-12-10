import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../models/account.dart';
import '../models/content.dart';

/// Local cache: accounts, catalog (categories + streams), EPG,
/// favorites and watch progress.
///
/// The catalog is the reliability backbone of the app: once synced,
/// browsing works instantly and offline — no spinner, no empty screens.
class AppDatabase {
  static const _version = 1;
  static Database? _db;

  static Future<Database> instance() async {
    if (_db != null) return _db!;
    final dir = await getApplicationDocumentsDirectory();
    final path = p.join(dir.path, 'novatv.db');
    _db = await openDatabase(
      path,
      version: _version,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE accounts(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            type TEXT NOT NULL,
            server_url TEXT,
            username TEXT,
            password TEXT,
            playlist_url TEXT,
            epg_url TEXT,
            created_at INTEGER NOT NULL
          )''');
        await db.execute('''
          CREATE TABLE categories(
            account_id INTEGER NOT NULL,
            type TEXT NOT NULL,
            category_id TEXT NOT NULL,
            name TEXT NOT NULL,
            PRIMARY KEY(account_id, type, category_id)
          )''');
        await db.execute('''
          CREATE TABLE streams(
            account_id INTEGER NOT NULL,
            type TEXT NOT NULL,
            stream_id TEXT NOT NULL,
            name TEXT NOT NULL,
            logo TEXT,
            category_id TEXT,
            direct_url TEXT,
            container_ext TEXT,
            rating REAL,
            epg_channel_id TEXT,
            PRIMARY KEY(account_id, type, stream_id)
          )''');
        await db.execute(
            'CREATE INDEX idx_streams_name ON streams(account_id, type, name COLLATE NOCASE)');
        await db.execute('''
          CREATE TABLE epg(
            account_id INTEGER NOT NULL,
            channel_key TEXT NOT NULL,
            start INTEGER NOT NULL,
            stop INTEGER NOT NULL,
            title TEXT NOT NULL,
            descr TEXT,
            PRIMARY KEY(account_id, channel_key, start)
          )''');
        await db.execute(
            'CREATE INDEX idx_epg_time ON epg(account_id, channel_key, start, stop)');
        await db.execute('''
          CREATE TABLE favorites(
            account_id INTEGER NOT NULL,
            type TEXT NOT NULL,
            stream_id TEXT NOT NULL,
            added_at INTEGER NOT NULL,
            PRIMARY KEY(account_id, type, stream_id)
          )''');
        await db.execute('''
          CREATE TABLE progress(
            account_id INTEGER NOT NULL,
            type TEXT NOT NULL,
            stream_id TEXT NOT NULL,
            position_ms INTEGER NOT NULL,
            duration_ms INTEGER NOT NULL,
            updated_at INTEGER NOT NULL,
            PRIMARY KEY(account_id, type, stream_id)
          )''');
        await db.execute('''
          CREATE TABLE meta(
            key TEXT PRIMARY KEY,
            value TEXT
          )''');
      },
    );
    return _db!;
  }

  // ---- Accounts ----------------------------------------------------------

  static Future<int> insertAccount(Account account) async {
    final db = await instance();
    return db.insert('accounts', account.toMap());
  }

  static Future<List<Account>> accounts() async {
    final db = await instance();
    final rows = await db.query('accounts', orderBy: 'created_at');
    return rows.map(Account.fromMap).toList();
  }

  static Future<void> deleteAccount(int id) async {
    final db = await instance();
    for (final table in [
      'accounts',
      'categories',
      'streams',
      'epg',
      'favorites',
      'progress'
    ]) {
      await db.delete(table,
          where: table == 'accounts' ? 'id = ?' : 'account_id = ?',
          whereArgs: [id]);
    }
  }

  // ---- Catalog -----------------------------------------------------------

  /// Replaces the whole catalog of an account atomically.
  static Future<void> replaceCatalog(
    int accountId,
    List<Category> categories,
    List<StreamItem> items,
  ) async {
    final db = await instance();
    await db.transaction((txn) async {
      await txn.delete('categories', where: 'account_id = ?', whereArgs: [accountId]);
      await txn.delete('streams', where: 'account_id = ?', whereArgs: [accountId]);

      var batch = txn.batch();
      var count = 0;
      Future<void> flush() async {
        if (count > 0) {
          await batch.commit(noResult: true);
          batch = txn.batch();
          count = 0;
        }
      }

      for (final c in categories) {
        batch.insert('categories', {
          'account_id': accountId,
          'type': c.type.name,
          'category_id': c.id,
          'name': c.name,
        });
        if (++count >= 500) await flush();
      }
      for (final item in items) {
        batch.insert('streams', item.toMap(accountId));
        if (++count >= 500) await flush();
      }
      await flush();
    });
    await setMeta('catalog_synced_$accountId',
        DateTime.now().millisecondsSinceEpoch.toString());
  }

  // ---- Catalogue progressif (sync streaming) ------------------------------

  /// Vide les contenus d'un type donné ('live'/'movie'/'series') — appelé une
  /// seule fois au début de la sync streaming du type correspondant.
  static Future<void> deleteStreamsOfType(int accountId, String type) async {
    final db = await instance();
    await db.transaction((txn) async {
      await txn.delete('streams',
          where: 'account_id = ? AND type = ?', whereArgs: [accountId, type]);
      await txn.delete('categories',
          where: 'account_id = ? AND type = ?', whereArgs: [accountId, type]);
    });
  }

  /// Insère un lot de chaînes/films/séries sans toucher à l'existant —
  /// la sync streaming l'appelle par lots de quelques centaines au fil du
  /// téléchargement, la mémoire reste donc constante quelle que soit la
  /// taille du catalogue.
  static Future<void> insertStreamBatch(
      int accountId, List<StreamItem> items) async {
    if (items.isEmpty) return;
    final db = await instance();
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final item in items) {
        batch.insert('streams', item.toMap(accountId));
      }
      await batch.commit(noResult: true);
    });
  }

  static Future<void> insertCategoriesBatch(
      int accountId, List<Category> cats) async {
    if (cats.isEmpty) return;
    final db = await instance();
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final c in cats) {
        batch.insert('categories', {
          'account_id': accountId,
          'type': c.type.name,
          'category_id': c.id,
          'name': c.name,
        });
      }
      await batch.commit(noResult: true);
    });
  }

  static Future<void> markCatalogSynced(int accountId) async {
    await setMeta('catalog_synced_$accountId',
        DateTime.now().millisecondsSinceEpoch.toString());
  }

  static Future<List<Category>> categories(
      int accountId, ContentType type) async {
    final db = await instance();
    final rows = await db.query('categories',
        where: 'account_id = ? AND type = ?',
        whereArgs: [accountId, type.name],
        orderBy: 'name COLLATE NOCASE');
    return [
      for (final r in rows)
        Category(
          id: r['category_id'] as String,
          name: r['name'] as String,
          type: type,
        ),
    ];
  }

  static Future<List<StreamItem>> streams(
    int accountId,
    ContentType type, {
    String? categoryId,
    String? search,
    // Les catalogues fournisseurs dépassent couramment 10 000 chaînes :
    // la requête est indexée et la liste UI virtualisée, on charge large.
    int limit = 20000,
    int offset = 0,
  }) async {
    final db = await instance();
    final where = StringBuffer('account_id = ? AND type = ?');
    final args = <Object?>[accountId, type.name];
    if (categoryId != null) {
      where.write(' AND category_id = ?');
      args.add(categoryId);
    }
    if (search != null && search.trim().isNotEmpty) {
      where.write(' AND name LIKE ?');
      args.add('%${search.trim()}%');
    }
    final rows = await db.query('streams',
        where: where.toString(),
        whereArgs: args,
        orderBy: 'name COLLATE NOCASE',
        limit: limit,
        offset: offset);
    return rows.map(StreamItem.fromMap).toList();
  }

  static Future<int> streamCount(int accountId, ContentType type) async {
    final db = await instance();
    final r = await db.rawQuery(
        'SELECT COUNT(*) AS c FROM streams WHERE account_id = ? AND type = ?',
        [accountId, type.name]);
    return (r.first['c'] as int?) ?? 0;
  }

  // ---- EPG ---------------------------------------------------------------

  /// Replaces the EPG atomically from a program stream. Consumed lazily so
  /// memory stays bounded even for hundreds of thousands of programs; the
  /// single transaction means a mid-stream failure rolls back and keeps the
  /// previous EPG intact instead of leaving a half-empty guide.
  static Future<void> replaceEpg(
      int accountId, Stream<EpgProgram> programs) async {
    final db = await instance();
    await db.transaction((txn) async {
      await txn.delete('epg', where: 'account_id = ?', whereArgs: [accountId]);
      var batch = txn.batch();
      var count = 0;
      await for (final p in programs) {
        // OR IGNORE : les flux XMLTV fournisseurs contiennent souvent des
        // programmes en double (même chaîne + même horaire) — sans ça, UNE
        // seule collision annule la transaction entière et le guide reste
        // vide malgré 200 000 programmes valides (bug vu en réel).
        batch.insert(
            'epg',
            {
              'account_id': accountId,
              'channel_key': p.channelKey,
              'start': p.start.millisecondsSinceEpoch,
              'stop': p.stop.millisecondsSinceEpoch,
              'title': p.title,
              'descr': p.description,
            },
            conflictAlgorithm: ConflictAlgorithm.ignore);
        if (++count >= 500) {
          await batch.commit(noResult: true);
          batch = txn.batch();
          count = 0;
        }
      }
      if (count > 0) await batch.commit(noResult: true);
    });
  }


  /// Auto-matching EPG par nom : les fournisseurs lient rarement toutes
  /// leurs chaînes au guide (ex : les bouquets africains rediffusent les
  /// chaînes françaises sans jamais renseigner epg_channel_id). Le flux
  /// XMLTV contient pourtant ces chaînes sous des clés suffixées pays
  /// (france2.fr, tf1.fr…). On apparie par nom normalisé en exigeant une
  /// cohérence de pays — un programme du mauvais pays serait pire que
  /// l'absence de programme.
  static Future<int> matchEpgByName(int accountId) async {
    final db = await instance();
    final keyRows = await db.rawQuery(
        'SELECT DISTINCT channel_key FROM epg WHERE account_id = ?',
        [accountId]);
    if (keyRows.isEmpty) return 0;

    // Index : nom normalisé -> {tld: clé}
    final index = <String, Map<String, String>>{};
    for (final r in keyRows) {
      final key = r['channel_key'] as String;
      final tldMatch = RegExp(r'\.([a-z]{2,3})$').firstMatch(key.toLowerCase());
      final tld = tldMatch?.group(1) ?? '?';
      final nk = normalizeEpgName(key, stripTld: true);
      if (nk.isEmpty) continue;
      index.putIfAbsent(nk, () => {})[tld] = key;
    }

    final streamRows = await db.rawQuery(
        "SELECT stream_id, name FROM streams WHERE account_id = ? AND type = 'live' "
        "AND (epg_channel_id IS NULL OR epg_channel_id = '')",
        [accountId]);

    const francophone = {'fr', 'be', 'ch', 'ca'};
    final updates = <String, String>{};
    for (final r in streamRows) {
      final sid = r['stream_id'] as String;
      final name = r['name'] as String;
      final nk = normalizeEpgName(name);
      final entries = index[nk];
      if (entries == null) continue;
      final country = streamCountryPrefix(name);
      String? chosen;
      if (entries.length == 1) {
        final tld = entries.keys.first;
        // Pays francophone : on exige une clé francophone. Autre pays :
        // on exige son propre tld. Pas de faux programmes.
        if (country == 'af' || country == 'fr' || country == 'be' || country == 'ch') {
          if (francophone.contains(tld)) chosen = entries.values.first;
        } else if (country.isEmpty || tld == country || tld == '?') {
          chosen = entries.values.first;
        }
      } else {
        // Plusieurs pays candidats : ordre de préférence strict.
        final prefs = (country == 'af' || country == 'fr')
            ? const ['fr', 'be', 'ch', 'ca']
            : [country, 'fr'];
        for (final p in prefs) {
          if (entries.containsKey(p)) {
            chosen = entries[p];
            break;
          }
        }
      }
      if (chosen != null) updates[sid] = chosen;
    }
    if (updates.isEmpty) return 0;

    var count = 0;
    await db.transaction((txn) async {
      final batch = txn.batch();
      updates.forEach((sid, key) {
        batch.rawUpdate(
            "UPDATE streams SET epg_channel_id = ? WHERE account_id = ? AND type = 'live' AND stream_id = ?",
            [key, accountId, sid]);
        count++;
      });
      await batch.commit(noResult: true);
    });
    return count;
  }

  static Future<List<EpgProgram>> epgForChannel(
      int accountId, String channelKey,
      {DateTime? from, DateTime? to}) async {
    final db = await instance();
    final now = DateTime.now();
    final start = from ?? now.subtract(const Duration(hours: 4));
    final end = to ?? now.add(const Duration(hours: 12));
    final rows = await db.query('epg',
        where:
            'account_id = ? AND channel_key = ? AND stop >= ? AND start <= ?',
        whereArgs: [
          accountId,
          channelKey,
          start.millisecondsSinceEpoch,
          end.millisecondsSinceEpoch,
        ],
        orderBy: 'start');
    return [
      for (final r in rows)
        EpgProgram(
          channelKey: channelKey,
          start:
              DateTime.fromMillisecondsSinceEpoch(r['start'] as int),
          stop: DateTime.fromMillisecondsSinceEpoch(r['stop'] as int),
          title: r['title'] as String,
          description: r['descr'] as String?,
        ),
    ];
  }

  static Future<EpgProgram?> currentProgram(
      int accountId, String channelKey) async {
    final db = await instance();
    final now = DateTime.now().millisecondsSinceEpoch;
    final rows = await db.query('epg',
        where:
            'account_id = ? AND channel_key = ? AND start <= ? AND stop > ?',
        whereArgs: [accountId, channelKey, now, now],
        orderBy: 'start DESC',
        limit: 1);
    if (rows.isEmpty) return null;
    final r = rows.first;
    return EpgProgram(
      channelKey: channelKey,
      start: DateTime.fromMillisecondsSinceEpoch(r['start'] as int),
      stop: DateTime.fromMillisecondsSinceEpoch(r['stop'] as int),
      title: r['title'] as String,
      description: r['descr'] as String?,
    );
  }

  // ---- Favorites ---------------------------------------------------------

  static Future<Set<String>> favoriteIds(
      int accountId, ContentType type) async {
    final db = await instance();
    final rows = await db.query('favorites',
        columns: ['stream_id'],
        where: 'account_id = ? AND type = ?',
        whereArgs: [accountId, type.name]);
    return rows.map((r) => r['stream_id'] as String).toSet();
  }

  static Future<bool> toggleFavorite(
      int accountId, ContentType type, String streamId) async {
    final db = await instance();
    final exists = await db.query('favorites',
        where: 'account_id = ? AND type = ? AND stream_id = ?',
        whereArgs: [accountId, type.name, streamId]);
    if (exists.isNotEmpty) {
      await db.delete('favorites',
          where: 'account_id = ? AND type = ? AND stream_id = ?',
          whereArgs: [accountId, type.name, streamId]);
      return false;
    }
    await db.insert('favorites', {
      'account_id': accountId,
      'type': type.name,
      'stream_id': streamId,
      'added_at': DateTime.now().millisecondsSinceEpoch,
    });
    return true;
  }

  // ---- Watch progress ----------------------------------------------------

  static Future<void> saveProgress(int accountId, WatchProgress p) async {
    final db = await instance();
    await db.insert(
        'progress',
        {
          'account_id': accountId,
          'type': p.type.name,
          'stream_id': p.streamId,
          'position_ms': p.positionMs,
          'duration_ms': p.durationMs,
          'updated_at': p.updatedAt.millisecondsSinceEpoch,
        },
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<WatchProgress?> progress(
      int accountId, ContentType type, String streamId) async {
    final db = await instance();
    final rows = await db.query('progress',
        where: 'account_id = ? AND type = ? AND stream_id = ?',
        whereArgs: [accountId, type.name, streamId]);
    if (rows.isEmpty) return null;
    final r = rows.first;
    return WatchProgress(
      type: type,
      streamId: streamId,
      positionMs: r['position_ms'] as int,
      durationMs: r['duration_ms'] as int,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
    );
  }

  /// Reprise de lecture enrichie : joint les métadonnées du contenu
  /// (nom, logo) pour l'affichage direct des cartes.
  static Future<List<({StreamItem item, WatchProgress progress})>>
      continueWatchingEnriched(int accountId, {int limit = 20}) async {
    final db = await instance();
    final rows = await db.rawQuery('''
SELECT p.type AS ptype, p.stream_id AS psid, p.position_ms,
             p.duration_ms, p.updated_at,
             s.stream_id, s.name, s.logo, s.category_id, s.direct_url,
             s.container_ext, s.rating, s.epg_channel_id
      FROM progress p
      JOIN streams s ON s.account_id = p.account_id
                    AND s.type = p.type AND s.stream_id = p.stream_id
      WHERE p.account_id = ?
      ORDER BY p.updated_at DESC
      LIMIT ?
    ''', [accountId, limit]);
    return [
      for (final r in rows)
        (
          item: StreamItem(
            type: ContentType.values.byName(r['ptype'] as String),
            streamId: r['stream_id'] as String,
            name: r['name'] as String,
            logoUrl: r['logo'] as String?,
            categoryId: r['category_id'] as String?,
            directUrl: r['direct_url'] as String?,
            containerExtension: r['container_ext'] as String?,
            rating: (r['rating'] as num?)?.toDouble(),
            epgChannelId: r['epg_channel_id'] as String?,
          ),
          progress: WatchProgress(
            type: ContentType.values.byName(r['ptype'] as String),
            streamId: r['psid'] as String,
            positionMs: r['position_ms'] as int,
            durationMs: r['duration_ms'] as int,
            updatedAt:
                DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
          ),
        ),
    ];
  }

  static Future<List<WatchProgress>> continueWatching(int accountId,
      {int limit = 20}) async {
    final db = await instance();
    final rows = await db.query('progress',
        where: 'account_id = ?',
        whereArgs: [accountId],
        orderBy: 'updated_at DESC',
        limit: limit);
    return [
      for (final r in rows)
        WatchProgress(
          type: ContentType.values.byName(r['type'] as String),
          streamId: r['stream_id'] as String,
          positionMs: r['position_ms'] as int,
          durationMs: r['duration_ms'] as int,
          updatedAt:
              DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int),
        ),
    ];
  }

  // ---- Meta ---------------------------------------------------------------

  static Future<void> setMeta(String key, String value) async {
    final db = await instance();
    await db.insert('meta', {'key': key, 'value': value},
        conflictAlgorithm: ConflictAlgorithm.replace);
  }

  static Future<String?> meta(String key) async {
    final db = await instance();
    final rows =
        await db.query('meta', where: 'key = ?', whereArgs: [key]);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }
}


/// Normalisation partagée du matching EPG : minuscules, sans accents,
/// préfixes pays en cascade retirés, tokens qualité retirés, alnum seul.
String normalizeEpgName(String raw, {bool stripTld = false}) {
  var s = raw.toLowerCase();
  if (stripTld) s = s.replaceFirst(RegExp(r'\.[a-z]{2,3}$'), '');
  s = stripEpgAccents(s);
  s = s.replaceFirst(RegExp(r'^[^a-z0-9]+'), '');
  for (var i = 0; i < 3; i++) {
    final s2 = s.replaceFirst(RegExp(r'^[a-z]{2}\s*[-|]\s*'), '');
    if (s2 == s) break;
    s = s2;
  }
  s = s.replaceAll(
      RegExp(r'\b(fhd|uhd|hd|sd|hevc|h265|h264|4k|1080p|720p)\b'), '');
  s = s.replaceAll(RegExp(r'[^a-z0-9]'), '');
  return s;
}

String stripEpgAccents(String s) {
  const map = {
    'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
    'à': 'a', 'â': 'a', 'ä': 'a',
    'ù': 'u', 'û': 'u', 'ü': 'u',
    'ô': 'o', 'ö': 'o',
    'î': 'i', 'ï': 'i',
    'ç': 'c', 'ñ': 'n',
  };
  final buf = StringBuffer();
  for (final ch in s.split('')) {
    buf.write(map[ch] ?? ch);
  }
  return buf.toString();
}

/// Préfixe pays d'un nom de chaîne (« AF - FRANCE 2 » → 'af'), vide sinon.
String streamCountryPrefix(String name) {
  final m = RegExp(r'^\W*([A-Za-z]{2})\s*[-|]\s*').firstMatch(name);
  return m?.group(1)?.toLowerCase() ?? '';
}

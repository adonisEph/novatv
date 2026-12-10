import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/data/catalog_repository.dart';
import '../core/models/account.dart';
import '../core/models/content.dart';
import '../core/parental/parental.dart';
import '../core/storage/database.dart';
import '../core/sync/sync_client.dart';

// ---- Accounts ------------------------------------------------------------

final accountsProvider =
    AsyncNotifierProvider<AccountsNotifier, List<Account>>(
        AccountsNotifier.new);

class AccountsNotifier extends AsyncNotifier<List<Account>> {
  @override
  Future<List<Account>> build() => AppDatabase.accounts();

  Future<void> reload() async {
    state = AsyncData(await AppDatabase.accounts());
  }

  Future<Account> addAccount(Account account) async {
    final id = await AppDatabase.insertAccount(account);
    await reload();
    return account.copyWith(id: id);
  }

  Future<void> removeAccount(int id) async {
    await AppDatabase.deleteAccount(id);
    final active = ref.read(activeAccountIdProvider);
    if (active == id) {
      ref.read(activeAccountIdProvider.notifier).clear();
    }
    await reload();
  }
}

// ---- Active account ------------------------------------------------------

final activeAccountIdProvider =
    NotifierProvider<ActiveAccountIdNotifier, int?>(
        ActiveAccountIdNotifier.new);

class ActiveAccountIdNotifier extends Notifier<int?> {
  static const _prefKey = 'active_account_id';

  @override
  int? build() {
    _restore();
    return null;
  }

  Future<void> _restore() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getInt(_prefKey);
    if (id != null) state = id;
  }

  Future<void> select(int id) async {
    state = id;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_prefKey, id);
  }

  Future<void> clear() async {
    state = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefKey);
  }
}

final activeAccountProvider = Provider<Account?>((ref) {
  final id = ref.watch(activeAccountIdProvider);
  final accounts = ref.watch(accountsProvider).asData?.value;
  if (id == null || accounts == null) return null;
  for (final a in accounts) {
    if (a.id == id) return a;
  }
  return accounts.isNotEmpty ? accounts.first : null;
});

// ---- Catalog sync --------------------------------------------------------

final syncStateProvider =
    NotifierProvider<SyncNotifier, SyncStatus>(SyncNotifier.new);

class SyncStatus {
  final bool running;
  final String? step;
  final String? error;
  final CatalogSyncResult? lastResult;

  const SyncStatus({
    this.running = false,
    this.step,
    this.error,
    this.lastResult,
  });
}

class SyncNotifier extends Notifier<SyncStatus> {
  @override
  SyncStatus build() => const SyncStatus();

  /// Syncs the catalog, then the EPG in the background (best-effort).
  Future<bool> sync(Account account) async {
    if (state.running) return false;
    state = const SyncStatus(running: true, step: 'Connexion…');
    // La sync streaming insère par lots pendant plusieurs minutes : on
    // rafraîchit les listes périodiquement pour que le catalogue se remplisse
    // sous les yeux de l'utilisateur au lieu d'attendre la fin.
    var progressTicks = 0;
    try {
      final repo = CatalogRepository(account);
      final result = await repo.syncCatalog(
        onProgress: (step) {
          state = SyncStatus(running: true, step: step);
          if (++progressTicks % 20 == 0) {
            ref.read(catalogRefreshProvider.notifier).bump();
          }
        },
      );
      state = SyncStatus(running: false, lastResult: result);
      ref.read(catalogRefreshProvider.notifier).bump();
      syncEpgInBackground(repo);
      return true;
    } catch (e) {
      state = SyncStatus(running: false, error: e.toString());
      // Même si le catalogue échoue (panel surchargé en prime time…), on
      // tente quand même le guide TV : il est servi par un endpoint différent
      // qui répond souvent encore, et un catalogue ancien + programmes frais
      // vaut mieux que rien.
      syncEpgInBackground(CatalogRepository(account));
      return false;
    }
  }

  /// EPG best-effort, découplé du sort du catalogue — ne bloque jamais l'UI.
  void syncEpgInBackground(CatalogRepository repo) {
    Future(() async {
      final ok = await repo.syncEpg();
      if (ok > 0 && repo.account.id != null) {
        await AppDatabase.setMeta(
            'epg_synced_${repo.account.id}',
            DateTime.now().millisecondsSinceEpoch.toString());
      }
      // bump() incrémente l'état — un simple invalidate reconstruirait
      // le notifier avec la même valeur 0 et Riverpod ne notifierait
      // aucun dépendant (0 == 0) : les programmes ne s'afficheraient
      // jamais après la première sync.
      ref.read(epgRefreshProvider.notifier).bump();
    });
  }
}

/// Bumped whenever catalog data changes (streaming sync batches, completion)
/// so list queries re-run — même mécanisme que l'EPG : invalidate seul serait
/// sans effet sur un état reconstruit à l'identique.
final catalogRefreshProvider = NotifierProvider<EpgRefreshNotifier, int>(
    EpgRefreshNotifier.new);

/// Bumped whenever EPG data changes so dependent queries re-run.
final epgRefreshProvider = NotifierProvider<EpgRefreshNotifier, int>(
    EpgRefreshNotifier.new);

class EpgRefreshNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

// ---- Contrôle parental ----------------------------------------------------

/// État du verrou parental — rechargé depuis les prefs à chaque bump.
/// Les listes le surveillent : activer/désactiver masque ou révèle le
/// contenu adulte instantanément partout.
final parentalProvider =
    NotifierProvider<ParentalNotifier, bool>(ParentalNotifier.new);

class ParentalNotifier extends Notifier<bool> {
  @override
  bool build() {
    _load();
    return false;
  }

  Future<void> _load() async {
    final enabled = await ParentalControl.isEnabled();
    if (enabled != state) state = enabled;
  }

  Future<void> enable(String pin) async {
    await ParentalControl.enable(pin);
    state = true;
  }

  Future<bool> disable(String pin) async {
    final ok = await ParentalControl.disable(pin);
    if (ok) state = false;
    return ok;
  }
}

/// Ids des catégories adultes par type de contenu — recalculé quand le
/// catalogue ou le verrou changent.
final adultCategoryIdsProvider = FutureProvider.autoDispose
    .family<Set<String>, ({int accountId, ContentType type})>((ref, q) async {
  ref.watch(catalogRefreshProvider);
  if (!ref.watch(parentalProvider)) return {};
  final cats = await AppDatabase.categories(q.accountId, q.type);
  return {
    for (final c in cats)
      if (ParentalControl.isAdultCategoryName(c.name)) c.id,
  };
});

// ---- Catalog queries ------------------------------------------------------

typedef CatalogQuery = ({
  int accountId,
  ContentType type,
  String? categoryId,
  String? search,
});

final categoriesProvider = FutureProvider.autoDispose
    .family<List<Category>, ({int accountId, ContentType type})>(
        (ref, q) async {
  ref.watch(catalogRefreshProvider);
  final cats = await AppDatabase.categories(q.accountId, q.type);
  if (!ref.watch(parentalProvider)) return cats;
  return cats
      .where((c) => !ParentalControl.isAdultCategoryName(c.name))
      .toList();
});

final streamsProvider = FutureProvider.autoDispose
    .family<List<StreamItem>, CatalogQuery>((ref, q) async {
  ref.watch(catalogRefreshProvider);
  final items = await AppDatabase.streams(q.accountId, q.type,
      categoryId: q.categoryId, search: q.search);
  if (!ref.watch(parentalProvider)) return items;
  final adultIds =
      await ref.watch(adultCategoryIdsProvider((accountId: q.accountId, type: q.type)).future);
  if (adultIds.isEmpty) return items;
  return items
      .where((i) => i.categoryId == null || !adultIds.contains(i.categoryId))
      .toList();
});

final streamCountProvider = FutureProvider.autoDispose
    .family<int, ({int accountId, ContentType type})>((ref, q) async {
  ref.watch(catalogRefreshProvider);
  return AppDatabase.streamCount(q.accountId, q.type);
});

final favoritesProvider = FutureProvider.autoDispose
    .family<Set<String>, ({int accountId, ContentType type})>((ref, q) async {
  return AppDatabase.favoriteIds(q.accountId, q.type);
});

final currentProgramProvider = FutureProvider.autoDispose
    .family<EpgProgram?, ({int accountId, String channelKey})>((ref, q) async {
  ref.watch(epgRefreshProvider);
  return AppDatabase.currentProgram(q.accountId, q.channelKey);
});

final continueWatchingProvider = FutureProvider.autoDispose
    .family<List<({StreamItem item, WatchProgress progress})>, int>(
        (ref, accountId) async {
  return AppDatabase.continueWatchingEnriched(accountId);
});

/// Synchronisation automatique au démarrage : si le catalogue du compte
/// actif a plus de 12 heures, relance une sync en arrière-plan. Les
/// nouveautés du fournisseur (chaînes, films, séries) arrivent ainsi
/// sans intervention — une des demandes clés de James.
final autoSyncProvider = FutureProvider<void>((ref) async {
  final account = ref.watch(activeAccountProvider);
  if (account == null || account.id == null) return;
  final raw = await AppDatabase.meta('catalog_synced_${account.id}');
  final ts = int.tryParse(raw ?? '') ?? 0;
  final ageMs = DateTime.now().millisecondsSinceEpoch - ts;
  const staleMs = 12 * 3600 * 1000;
  final catalogStale = ts == 0 || ageMs > staleMs;
  final sync = ref.read(syncStateProvider.notifier);
  var catalogQueued = false;
  if (catalogStale) {
    if (!ref.read(syncStateProvider).running) {
      // fire-and-forget — ne bloque jamais l'UI au démarrage
      Future(() => sync.sync(account));
      catalogQueued = true;
    }
  }
  // Le guide TV a son propre rythme : rafraîchi toutes les 24 h, et surtout
  // rattrapé dès le démarrage s'il n'a jamais abouti — c'est le cas après
  // une première sync catalogue pendant une panne du serveur EPG, exactement
  // ce que James a vécu. Sans ça, les programmes n'arriveraient jamais sans
  // resynchronisation manuelle complète.
  if (!catalogQueued) {
    final rawEpg = await AppDatabase.meta('epg_synced_${account.id}');
    final tsEpg = int.tryParse(rawEpg ?? '') ?? 0;
    final ageEpg = DateTime.now().millisecondsSinceEpoch - tsEpg;
    const staleEpgMs = 24 * 3600 * 1000;
    if (tsEpg == 0 || ageEpg > staleEpgMs) {
      sync.syncEpgInBackground(CatalogRepository(account));
    }
  }
  // Si le catalogue part en sync, la chaîne sync() déclenchera l'EPG elle-même.

  // Synchronisation familiale : pull automatique throttlé des favoris et
  // progressions faits sur les AUTRES appareils du foyer. Sans ça, un
  // favori créé sur le téléphone n'arriverait sur la box que si James
  // pensait au bouton « synchroniser maintenant » — exactement le genre
  // de friction qu'on veut éliminer. 3 h de throttle : largement assez
  // frais pour un usage familial, et ça ne coûte presque rien (deux
  // petites requêtes au worker).
  try {
    final client = await SyncClient.instance();
    if (client != null) {
      final prefs = await SharedPreferences.getInstance();
      final lastPull = prefs.getInt('family_last_pull_ms') ?? 0;
      final agePull = DateTime.now().millisecondsSinceEpoch - lastPull;
      const pullEveryMs = 3 * 3600 * 1000;
      if (agePull > pullEveryMs) {
        // Timestamp posé AVANT le pull : même si le réseau est en panne,
        // on ne retentera pas à chaque démarrage en boucle.
        await prefs.setInt(
            'family_last_pull_ms', DateTime.now().millisecondsSinceEpoch);
        // fire-and-forget — jamais de blocage de l'UI au démarrage
        Future(() async {
          try {
            await ref.read(familySyncProvider.notifier).syncNow();
          } catch (_) {}
        });
      }
    }
  } catch (_) {
    // sync familiale best-effort — jamais au détriment du démarrage
  }
});

// ---- Family sync (Cloudflare worker) --------------------------------------

/// UI-facing state of the optional family sync.
class FamilySyncState {
  final bool enabled;
  final String? familyKey;
  final String? workerUrl;
  final bool busy;
  final String? error;

  const FamilySyncState({
    this.enabled = false,
    this.familyKey,
    this.workerUrl,
    this.busy = false,
    this.error,
  });
}

final familySyncProvider =
    NotifierProvider<FamilySyncNotifier, FamilySyncState>(
        FamilySyncNotifier.new);

class FamilySyncNotifier extends Notifier<FamilySyncState> {
  @override
  FamilySyncState build() {
    _restore();
    return const FamilySyncState();
  }

  Future<void> _restore() async {
    final key = await SyncClient.familyKey();
    final url = await SyncClient.workerUrl();
    if (key != null && url != null) {
      state = FamilySyncState(enabled: true, familyKey: key, workerUrl: url);
    }
  }

  /// Creates a brand-new family on the worker and joins it.
  Future<bool> createFamily(String workerUrl) async {
    state = FamilySyncState(busy: true);
    try {
      final client = SyncClient(workerUrl);
      final key = await client.createFamily();
      await SyncClient.configure(workerUrl, key);
      state = FamilySyncState(enabled: true, familyKey: key, workerUrl: workerUrl);
      _initialSync();
      return true;
    } catch (e) {
      state = FamilySyncState(error: _friendly(e));
      return false;
    }
  }

  /// Joins an existing family with a key shared by another device.
  Future<bool> joinFamily(String workerUrl, String key) async {
    state = FamilySyncState(busy: true);
    try {
      final client = SyncClient(workerUrl);
      if (!await client.validateFamily(key)) {
        state = const FamilySyncState(
            error: 'Clé inconnue — vérifiez-la sur l\'autre appareil.');
        return false;
      }
      await SyncClient.configure(workerUrl, key);
      state = FamilySyncState(enabled: true, familyKey: key, workerUrl: workerUrl);
      _initialSync();
      return true;
    } catch (e) {
      state = FamilySyncState(error: _friendly(e));
      return false;
    }
  }

  Future<void> disable() async {
    await SyncClient.disable();
    state = const FamilySyncState();
  }

  /// Full bidirectional sync for the active account.
  Future<(int, int)?> syncNow() async {
    final client = await SyncClient.instance();
    final account = ref.read(activeAccountProvider);
    if (client == null || account == null) return null;
    final result = await client.syncNow(account);
    ref.invalidate(favoritesProvider);
    ref.invalidate(continueWatchingProvider);
    return result;
  }

  Future<void> _initialSync() async {
    try {
      await syncNow();
    } catch (_) {}
  }

  String _friendly(Object e) {
    final msg = e.toString();
    if (msg.contains('SocketException') || msg.contains('connection')) {
      return 'Worker injoignable — vérifiez l\'URL et votre connexion.';
    }
    return 'Erreur de synchronisation.';
  }
}

/// Pushes a favorite change to the family worker if sync is enabled.
/// Never blocks or throws — sync is best-effort, local state is truth.
Future<void> pushFavoriteIfSynced(
    int accountId, ContentType type, String streamId, bool added) async {
  final client = await SyncClient.instance();
  if (client == null) return;
  final account = await _accountById(accountId);
  if (account == null) return;
  client.pushFavorite(account, type, streamId, added);
}

/// Pushes watch progress to the family worker if sync is enabled.
Future<void> pushProgressIfSynced(int accountId, WatchProgress p) async {
  final client = await SyncClient.instance();
  if (client == null) return;
  final account = await _accountById(accountId);
  if (account == null) return;
  client.pushProgress(account, p);
}

Future<Account?> _accountById(int id) async {
  final accounts = await AppDatabase.accounts();
  for (final a in accounts) {
    if (a.id == id) return a;
  }
  return null;
}

/// Infos d'abonnement Xtream persistées à chaque sync (statut, expiration,
/// connexions max) — affichées dans les Réglages.
final accountInfoProvider = FutureProvider.autoDispose
    .family<({String status, DateTime? expiresAt, int? maxConnections})?, int>(
        (ref, accountId) async {
  final status = await AppDatabase.meta('xtream_status_$accountId');
  if (status == null) return null;
  final expRaw = await AppDatabase.meta('xtream_exp_$accountId');
  final maxRaw = await AppDatabase.meta('xtream_maxconn_$accountId');
  final expMs = int.tryParse(expRaw ?? '');
  return (
    status: status,
    expiresAt:
        expMs != null ? DateTime.fromMillisecondsSinceEpoch(expMs) : null,
    maxConnections: int.tryParse(maxRaw ?? ''),
  );
});

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core/data/catalog_repository.dart';
import '../core/models/account.dart';
import '../core/models/content.dart';
import '../core/storage/database.dart';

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
    try {
      final repo = CatalogRepository(account);
      final result = await repo.syncCatalog(
        onProgress: (step) => state = SyncStatus(running: true, step: step),
      );
      state = SyncStatus(running: false, lastResult: result);
      // EPG best-effort, does not block the UI further
      Future(() async {
        await repo.syncEpg();
        ref.invalidate(epgRefreshProvider);
      });
      return true;
    } catch (e) {
      state = SyncStatus(running: false, error: e.toString());
      return false;
    }
  }
}

/// Bumped whenever EPG data changes so dependent queries re-run.
final epgRefreshProvider = NotifierProvider<EpgRefreshNotifier, int>(
    EpgRefreshNotifier.new);

class EpgRefreshNotifier extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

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
  return AppDatabase.categories(q.accountId, q.type);
});

final streamsProvider = FutureProvider.autoDispose
    .family<List<StreamItem>, CatalogQuery>((ref, q) async {
  return AppDatabase.streams(q.accountId, q.type,
      categoryId: q.categoryId, search: q.search);
});

final streamCountProvider = FutureProvider.autoDispose
    .family<int, ({int accountId, ContentType type})>((ref, q) async {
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

final continueWatchingProvider =
    FutureProvider.autoDispose.family<List<WatchProgress>, int>((ref, accountId) async {
  return AppDatabase.continueWatching(accountId);
});

import 'package:flutter_cache_manager/flutter_cache_manager.dart';

/// Cache d'images Léo IPTV — logos et affiches changent rarement :
/// on les garde longtemps, mais on borne le nombre d'objets pour ne
/// jamais saturer le stockage des box TV à faible mémoire.
class LeoCacheManager extends CacheManager with ImageCacheManager {
  LeoCacheManager._()
      : super(
          Config(
            'leoImageCache',
            stalePeriod: const Duration(days: 30),
            maxNrOfCacheObjects: 2000,
          ),
        );

  static final LeoCacheManager instance = LeoCacheManager._();
}

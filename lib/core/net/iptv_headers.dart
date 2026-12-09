/// User-Agent envoyé sur toutes les requêtes réseau vers le serveur IPTV
/// (API Xtream, playlists, guide TV et flux vidéo).
///
/// Certains panels filtrent les accès par User-Agent : ils n'acceptent que
/// celui de l'application officielle du fournisseur. « WESOPROPLAYER » est le
/// User-Agent par défaut de l'app officielle du fournisseur de James — l'utiliser
/// maximise la compatibilité pour un abonné légitime, comme le fait tout client
/// IPTV tiers (TiviMate, OTT Navigator…).
const String kIptvUserAgent = 'WESOPROPLAYER';

/// En-têtes HTTP à appliquer aux requêtes API/playlist/EPG.
///
/// Le Content-Type sur des requêtes GET est inhabituel, mais c'est exactement
/// ce que fait l'app officielle — les panels s'en servent comme signature pour
/// rejeter les clients tiers.
Map<String, String> iptvHttpHeaders() => {
      'User-Agent': kIptvUserAgent,
      'Content-Type': 'application/x-www-form-urlencoded',
    };

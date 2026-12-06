# Léo IPTV

Lecteur IPTV familial, cross-plateforme (mobile Android + Android TV),
conçu pour corriger les faiblesses des lecteurs IPTV grand public
(WESOPRO, clones de Smarters, etc.).

## Principes

- **Fiabilité d'abord** : une erreur de flux n'éjecte jamais vers l'accueil.
  Reconnexion automatique avec backoff, repli `.m3u8` ↔ `.ts` pour le live
  Xtream, affichage d'état transparent.
- **Offline-first** : le catalogue est caché localement (SQLite). Navigation
  instantanée même sans réseau ; la synchronisation rafraîchit en arrière-plan.
- **Vie privée** : aucune permission invasive (pas de localisation, caméra,
  micro — contrairement à WESOPRO). Aucune donnée collectée. La sync
  familiale utilise une référence opaque (hash) du compte, jamais les
  identifiants.
- **Légalité** : lecteur neutre, type VLC. Aucun contenu fourni ; l'utilisateur
  apporte ses propres accès (Xtream Codes ou playlist M3U).

## Architecture

```
lib/
  core/
    models/         Account, StreamItem, Episode, SeriesInfo, EpgProgram…
    xtream/         Client Xtream Codes robuste (normalisation URL, retry,
                    parsing tolérant — les panels mélangent int/string)
    m3u/            Parseur M3U tolérant + parseur XMLTV (EPG)
    storage/        SQLite (sqflite) : comptes, catalogue, EPG, favoris,
                    progression de lecture
    data/           CatalogRepository : orchestration fetch + cache,
                    sync partielle tolérante (live ok même si séries ko)
    sync/           Client du worker Cloudflare (sync familiale opt-in)
  features/
    onboarding/     Ajout de compte avec test de connexion réel
    live/           TV en direct + grille EPG
    movies/ series/ Navigation posters + détails + épisodes
    player/         Lecteur media_kit (mpv/ExoPlayer) + touches TV
    settings/       Comptes, sync, resynchronisation
workers/
  leo-iptv-sync/      Worker Cloudflare + D1 : favoris et progression
                    partagés entre appareils du foyer
```

## Build

Prérequis : Flutter 3.38+, Android SDK 35, Java 17.

```bash
flutter pub get
flutter test           # 17 tests unitaires (parseurs, URLs Xtream)
flutter build apk --debug
```

> Note machine de build : si repo.maven.apache.org renvoie des 429
> (machines CI partagées), le projet est déjà configuré avec le miroir
> Google de Maven Central (`maven-central.storage-download.googleapis.com`).

### Android TV

Le manifeste déclare `LEANBACK_LAUNCHER` et ne requiert pas d'écran tactile :
l'APK s'installe directement sur une box Android TV
(`adb install build/app/outputs/flutter-apk/app-debug.apk`).

## Backend Cloudflare (optionnel)

La sync est **opt-in** : l'app est complète en 100 % local.

```bash
cd workers/leo-iptv-sync
wrangler d1 create leo-iptv-sync
# coller le database_id dans wrangler.toml
wrangler d1 execute leo-iptv-sync --file=./schema.sql
wrangler deploy
```

Modèle de confiance : une **clé de famille** aléatoire (256 bits) partagée
entre les appareils du foyer. Adaptée à l'usage familial, pas au multi-tenant
public.

## Feuille de route

- [x] Xtream Codes + M3U, cache local, favoris, EPG
- [x] Lecteur robuste (reconnexion, fallback ts/m3u8)
- [x] Android TV (manifest, touches D-pad du lecteur)
- [ ] Sync Cloudflare activée dans l'UI des réglages
- [ ] Reprise de lecture cross-appareils
- [ ] Enregistrement (PVR)
- [ ] Multi-profils famille avec contrôle parental
- [ ] iOS / Apple TV une fois le socle validé

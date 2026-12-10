import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import '../../core/data/catalog_repository.dart';
import '../../core/models/content.dart';
import '../../core/net/iptv_headers.dart';
import '../../core/storage/database.dart';
import '../../state/providers.dart';

class PlayerArgs {
  final StreamItem item;
  final int accountId;
  final String? overrideUrl; // episodes pass their own URL
  final String? title;

  /// Zap dans le lecteur : la liste de chaînes affichée au moment du choix
  /// (catégorie/favoris/recherche) et la position de la chaîne choisie.
  /// Flèches haut/bas (TV) ou boutons ‹ › (téléphone) pour changer de
  /// chaîne sans repasser par la liste — le comportement TV classique que
  /// WESOPRO n'a jamais réussi à rendre fluide.
  final List<StreamItem>? zapList;
  final int zapIndex;

  const PlayerArgs({
    required this.item,
    required this.accountId,
    this.overrideUrl,
    this.title,
    this.zapList,
    this.zapIndex = 0,
  });
}

/// Playback screen.
///
/// The anti-WESOPRO contract:
///  - a stream error NEVER ejects the user to the home screen
///  - mpv already retries network hiccups internally, so we only step in
///    when playback is genuinely stalled (no progress after an error)
///  - for Xtream live channels, falls back between .m3u8 and .ts
///  - VOD progress is saved so "continue watching" actually works
class PlayerScreen extends ConsumerStatefulWidget {
  final PlayerArgs args;
  const PlayerScreen({super.key, required this.args});

  @override
  ConsumerState<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends ConsumerState<PlayerScreen> {
  late final Player _player;
  late final VideoController _controller;

  StreamSubscription<String>? _errorSub;
  StreamSubscription<bool>? _playingSub;
  StreamSubscription<Tracks>? _tracksSub;
  bool _audioWarned = false;
  bool _noAudioNotice = false;
  Timer? _progressTimer;
  Timer? _stallTimer;
  Timer? _retryTimer;
  Timer? _startWatchdog;

  int _retryCount = 0;
  static const _maxRetries = 5;
  String? _statusMessage;
  bool _failed = false;
  bool _usedTsFallback = false;
  bool _stallCheckRunning = false;
  bool _liveOverlayVisible = true;
  Timer? _liveOverlayTimer;

  late StreamItem _item;
  late int _zapIndex;

  bool get _canZap =>
      isLive &&
      widget.args.zapList != null &&
      widget.args.zapList!.length > 1;

  void _toggleLiveOverlay() {
    setState(() => _liveOverlayVisible = !_liveOverlayVisible);
    _liveOverlayTimer?.cancel();
    if (_liveOverlayVisible) {
      _liveOverlayTimer = Timer(const Duration(seconds: 4), () {
        if (mounted) setState(() => _liveOverlayVisible = false);
      });
    }
  }
  Duration _resumePosition = Duration.zero;

  bool get isLive => _item.type == ContentType.live;

  @override
  void initState() {
    super.initState();
    _item = widget.args.item;
    _zapIndex = widget.args.zapIndex;
    _player = Player();
    _controller = VideoController(_player);
    _configureMpv();
    _setupPlayback();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  /// mpv-level resilience tuning: generous cache and sane network timeouts
  /// absorb the small hiccups that make other players stutter.
  Future<void> _configureMpv() async {
    try {
      final platform = _player.platform;
      if (platform is NativePlayer) {
        await platform.setProperty('cache', 'yes');
        await platform.setProperty('cache-secs', '10');
        await platform.setProperty('network-timeout', '15');
        await platform.setProperty('demuxer-max-bytes', '80MiB');
        await platform.setProperty('demuxer-max-back-bytes', '30MiB');
        if (isLive) {
          // Live TV: prefer low latency over deep buffering. Timeout plus
          // court qu'en VOD : au zapping, un flux qui n'a pas démarré en 10 s
          // est presque toujours bloqué côté slot serveur (1 connexion max) —
          // mieux vaut retenter vite que patienter.
          // Zapping rapide : 5 s de buffer initial ajoutaient une latence
          // perceptible à chaque ouverture de chaîne — 2 s suffisent à
          // absorber la gigue normale d'internet, le cache continue de
          // croître pendant la lecture.
          await platform.setProperty('cache-secs', '2');
          await platform.setProperty('hr-seek', 'no');
          await platform.setProperty('network-timeout', '10');
        }
      }
    } catch (_) {
      // best-effort tuning — never block playback on this
    }
  }

  Future<void> _setupPlayback() async {
    _errorSub = _player.stream.error.listen((error) {
      if (!mounted || error.trim().isEmpty) return;
      _onStreamError(error);
    });

    _tracksSub = _player.stream.tracks.listen((tracks) {
      // Transparence audio — la réponse honnête au « certaines chaînes
      // n'ont pas de son » de James : si le flux ne contient tout
      // simplement aucune piste audio (ça existe, côté fournisseur), on
      // le dit au lieu de laisser croire à un bug de l'app. Le délai
      // laisse le temps au démuxeur de tout découvrir.
      if (!mounted || _audioWarned) return;
      Timer(const Duration(seconds: 3), () {
        if (!mounted || _audioWarned || !_player.state.playing) return;
        final current = _player.state.tracks;
        // Les pseudo-pistes 'auto'/'no' sont toujours présentes dans la
        // liste — seules les vraies pistes démuxées (ids numériques)
        // comptent.
        bool realTrack(t) => t.id != 'no' && t.id != 'auto';
        final hasAudio = current.audio.any(realTrack);
        if (!hasAudio && current.video.any(realTrack)) {
          _audioWarned = true;
          setState(() => _noAudioNotice = true);
          Timer(const Duration(seconds: 8), () {
            if (mounted) setState(() => _noAudioNotice = false);
          });
        }
      });
    });

    _playingSub = _player.stream.playing.listen((playing) {
      // Playback resumed — clear transient status and refund retry budget.
      if (playing && mounted && !_failed) {
        _startWatchdog?.cancel();
        setState(() => _statusMessage = null);
        _retryCount = 0;
        // Dès que l'image tourne en direct, l'overlay s'efface tout seul.
        if (isLive && _liveOverlayVisible) {
          _liveOverlayTimer?.cancel();
          _liveOverlayTimer = Timer(const Duration(seconds: 4), () {
            if (mounted) setState(() => _liveOverlayVisible = false);
          });
        }
      }
    });

    if (!isLive) {
      final progress = await AppDatabase.progress(widget.args.accountId,
          _item.type, _item.streamId);
      if (progress != null &&
          progress.fraction > 0.02 &&
          progress.fraction < 0.95) {
        _resumePosition = Duration(milliseconds: progress.positionMs);
      }
      _progressTimer = Timer.periodic(
          const Duration(seconds: 10), (_) => _saveProgress());
    }

    await _openStream();
  }

  /// mpv reports errors for events it often recovers from by itself
  /// (segment timeout, temporary EOF on live edges…). Before stepping in,
  /// we give it a grace window and check whether playback progressed.
  void _onStreamError(String error) {
    if (_stallCheckRunning || _failed) return;
    _stallCheckRunning = true;
    final positionAtError = _player.state.position;
    setState(() => _statusMessage = 'Perturbation réseau…');

    _stallTimer?.cancel();
    _stallTimer = Timer(const Duration(seconds: 6), () {
      _stallCheckRunning = false;
      if (!mounted || _failed) return;

      final progressed =
          _player.state.position > positionAtError + const Duration(seconds: 2);
      final playing = _player.state.playing;

      if (progressed && playing) {
        // False alarm: mpv recovered on its own.
        setState(() => _statusMessage = null);
        return;
      }
      _scheduleReconnect();
    });
  }

  String _currentUrl() {
    if (widget.args.overrideUrl != null) return widget.args.overrideUrl!;
    final account = ref.read(activeAccountProvider);
    if (account == null) return '';
    final repo = CatalogRepository(account);
    final item = _item;
    if (isLive &&
        _usedTsFallback &&
        account.type.name == 'xtream' &&
        item.directUrl == null) {
      return repo.xtream.liveUrl(item.streamId, extension: 'm3u8');
    }
    return repo.playableUrl(item);
  }

  Future<void> _openStream() async {
    final url = _currentUrl();
    if (url.isEmpty) return;
    setState(() {
      _statusMessage = _retryCount <= 3
          ? 'Connexion au flux…'
          : 'Reconnexion (${_retryCount}/$_maxRetries)…';
      _failed = false;
    });
    try {
      // Les panels IPTV filtrent souvent les flux par User-Agent : on envoie
      // celui attendu par le fournisseur, comme tout client IPTV tiers.
      await _player.open(
        Media(url, httpHeaders: iptvHttpHeaders()),
        play: true,
      );
      if (_resumePosition > Duration.zero) {
        await _player.seek(_resumePosition);
        _resumePosition = Duration.zero;
      }
      // Chien de garde de démarrage — LE correctif des chaînes qui
      // moulinent indéfiniment : mpv peut rester coincé à lire des
      // en-têtes d'un flux mort sans jamais produire ni image NI erreur,
      // et sans erreur aucune logique de retry ne se déclenchait. Si rien
      // ne joue au bout de quelques secondes, on compte l'essai comme
      // un échec et on enchaîne le cycle normal (fallback ts/m3u8 inclus).
      _startWatchdog?.cancel();
      final budget = isLive ? 8 : 14;
      _startWatchdog = Timer(Duration(seconds: budget), () {
        if (!mounted || _failed || _stallCheckRunning) return;
        final playing = _player.state.playing;
        final progressed =
            _player.state.position > const Duration(seconds: 1);
        if (!playing && !progressed) {
          _scheduleReconnect();
        }
      });
    } catch (_) {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_retryCount >= _maxRetries) {
      _diagnoseFailure();
      return;
    }
    _retryCount++;
    setState(() =>
        // Les 3 premières tentatives restent silencieuses : au zapping, le
        // slot de connexion serveur met quelques secondes à se libérer et
        // les échecs font partie du fonctionnement normal — afficher un
        // compteur d'erreur ici donnerait l'impression que l'app est malade
        // alors que tout va bien. Le compteur n'apparaît que si la situation
        // est vraiment anormale.
        _statusMessage = _retryCount <= 3
            ? 'Connexion au flux…'
            : 'Reconnexion (${_retryCount}/$_maxRetries)…');
    _retryTimer?.cancel();
    // Cadence resserrée (2/2/3/4 s) : plus le cycle est court, plus le
    // zap paraît rapide une fois le slot libéré côté serveur.
    final delaySeconds = _retryCount <= 2 ? 2 : _retryCount + 0;
    _retryTimer = Timer(Duration(seconds: delaySeconds), () {
      if (!mounted || _failed) return;
      // Dès la 2e failure d'une chaîne Xtream, essayer la variante TS —
      // beaucoup de panels servent mal l'un des deux formats, et chaque
      // tentative coûte 15-20 s à l'utilisateur.
      if (isLive && _retryCount == 2 && !_usedTsFallback) {
        _usedTsFallback = true;
      }
      _openStream();
    });
  }

  /// Quand toutes les tentatives échouent, on sonde l'API du fournisseur
  /// pour distinguer les deux cas qui comptent pour l'utilisateur :
  /// « le serveur est en panne/surchargé — ce n'est pas toi » (fréquent en
  /// heure de pointe chez ces fournisseurs) ou « le serveur répond mais ce
  /// flux précis est mort ».
  Future<void> _diagnoseFailure() async {
    if (!mounted) return;
    setState(() {
      _failed = true;
      _statusMessage = 'Diagnostic du serveur…';
    });
    var serverAlive = false;
    try {
      final account = ref.read(activeAccountProvider);
      if (account != null && account.type.name == 'xtream') {
        final repo = CatalogRepository(account);
        await repo.xtream.authenticate().timeout(const Duration(seconds: 6));
        serverAlive = true;
      }
    } catch (_) {
      serverAlive = false;
    }
    if (!mounted) return;
    setState(() {
      _failed = true;
      _statusMessage = serverAlive
          ? 'Ce flux ne répond pas après $_maxRetries tentatives. '
              'Le serveur répond — la chaîne est peut-être temporairement morte.'
          : 'Le serveur du fournisseur ne répond plus du tout en ce moment. '
              'Cela arrive souvent aux heures de pointe — réessaie dans un moment.';
    });
  }

  Future<void> _saveProgress() async {
    if (isLive || !mounted) return;
    final position = _player.state.position;
    final duration = _player.state.duration;
    if (duration.inMilliseconds <= 0) return;
    final progress = WatchProgress(
      type: _item.type,
      streamId: _item.streamId,
      positionMs: position.inMilliseconds,
      durationMs: duration.inMilliseconds,
      updatedAt: DateTime.now(),
    );
    await AppDatabase.saveProgress(widget.args.accountId, progress);
    pushProgressIfSynced(widget.args.accountId, progress);
  }

  Future<void> _manualRetry() async {
    setState(() {
      _retryCount = 0;
      _failed = false;
    });
    await _openStream();
  }

  @override
  void dispose() {
    _progressTimer?.cancel();
    _stallTimer?.cancel();
    _retryTimer?.cancel();
    _liveOverlayTimer?.cancel();
    _startWatchdog?.cancel();
    _errorSub?.cancel();
    _playingSub?.cancel();
    _tracksSub?.cancel();
    _saveProgress();
    _player.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  /// Zap : changer de chaîne sans quitter le lecteur. Ouvrir un nouveau
  /// Media remplace le flux en cours dans mpv — pas besoin de stop explicite.
  /// Les compteurs repartent à zéro : les premières tentatives silencieuses
  /// absorbent la latence de libération du slot serveur (1 connexion max).
  void _zap(int delta) {
    if (!_canZap) return;
    final list = widget.args.zapList!;
    var next = (_zapIndex + delta) % list.length;
    if (next < 0) next += list.length;
    _zapIndex = next;
    _stallTimer?.cancel();
    _stallCheckRunning = false;
    _retryTimer?.cancel();
    _startWatchdog?.cancel();
    setState(() {
      _item = list[_zapIndex];
      _retryCount = 0;
      _failed = false;
      _usedTsFallback = false;
      _audioWarned = false;
      _noAudioNotice = false;
      _statusMessage = 'Connexion au flux…';
      _liveOverlayVisible = true;
    });
    _liveOverlayTimer?.cancel();
    _liveOverlayTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _liveOverlayVisible = false);
    });
    _openStream();
  }

  KeyEventResult _handleTvKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      _player.playOrPause();
      return KeyEventResult.handled;
    }
    if (_canZap) {
      if (key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.channelUp) {
        _zap(-1);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.channelDown) {
        _zap(1);
        return KeyEventResult.handled;
      }
    }
    if (!isLive) {
      if (key == LogicalKeyboardKey.mediaFastForward ||
          key == LogicalKeyboardKey.arrowRight) {
        _player.seek(_player.state.position + const Duration(seconds: 10));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.mediaRewind ||
          key == LogicalKeyboardKey.arrowLeft) {
        _player.seek(_player.state.position - const Duration(seconds: 10));
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.args.title ?? _item.name;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _handleTvKey,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // En direct : pas de contrôles matériels — leur barre de
            // progression n'a aucun sens sur un flux sans fin et affichait
            // des valeurs incohérentes (retour de James). À la place, un
            // overlay minimaliste maison (titre + badge EN DIRECT) qui
            // s'affiche au tap et s'efface tout seul.
            GestureDetector(
              onTap: isLive ? _toggleLiveOverlay : null,
              child: Video(
                controller: _controller,
                controls: isLive ? NoVideoControls : MaterialVideoControls,
              ),
            ),
            if (isLive && _liveOverlayVisible)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: Container(
                  padding: EdgeInsets.only(
                    top: MediaQuery.of(context).padding.top + 8,
                    left: 8,
                    right: 16,
                    bottom: 12,
                  ),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.75),
                        Colors.transparent,
                      ],
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back,
                            color: Colors.white),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: Colors.redAccent,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text('EN DIRECT',
                            style: TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.bold)),
                      ),
                      if (_canZap) ...[
                        const SizedBox(width: 4),
                        IconButton(
                          icon: const Icon(Icons.keyboard_arrow_up,
                              color: Colors.white),
                          tooltip: 'Chaîne précédente',
                          onPressed: () => _zap(-1),
                        ),
                        IconButton(
                          icon: const Icon(Icons.keyboard_arrow_down,
                              color: Colors.white),
                          tooltip: 'Chaîne suivante',
                          onPressed: () => _zap(1),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            // Programme en cours dans l'overlay live : l'info qu'on attend
            // d'une vraie télé, affichée sous la barre de titre.
            if (isLive && _liveOverlayVisible && !_failed)
              Positioned(
                top: MediaQuery.of(context).padding.top + 96,
                left: 16,
                right: 16,
                child: _OverlayProgram(
                    accountId: widget.args.accountId, item: _item),
              ),
            if (_statusMessage != null && !_failed)
              Positioned(
                top: 56,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.7),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 8),
                        Text(_statusMessage!,
                            style: const TextStyle(fontSize: 12)),
                      ],
                    ),
                  ),
                ),
              ),
            if (_noAudioNotice)
              Positioned(
                bottom: 40,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.75),
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.volume_off,
                            color: Colors.white70, size: 16),
                        SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Ce flux ne contient aucune piste audio — le silence vient du fournisseur, pas de l\'app',
                            style:
                                TextStyle(color: Colors.white, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            if (_failed)
              Center(
                child: Container(
                  padding: const EdgeInsets.all(24),
                  margin: const EdgeInsets.all(32),
                  decoration: BoxDecoration(
                    color: const Color(0xFF171C24).withValues(alpha: 0.95),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.error_outline,
                          color: Colors.redAccent, size: 40),
                      const SizedBox(height: 12),
                      Text(_statusMessage ?? 'Erreur de lecture',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      const Text(
                        'La chaîne peut être hors ligne côté fournisseur. '
                        'Vous pouvez réessayer ou choisir un autre contenu.',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 12, color: Colors.white54),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          OutlinedButton(
                            onPressed: () => Navigator.of(context).pop(),
                            child: const Text('Retour'),
                          ),
                          const SizedBox(width: 12),
                          FilledButton.icon(
                            onPressed: _manualRetry,
                            icon: const Icon(Icons.refresh),
                            label: const Text('Réessayer'),
                          ),
                          // Chaîne morte ? La télé normale passe à la
                          // suivante — le bouton évite le détour par la
                          // liste, exactement le réflexe qu'on a devant
                          // une chaîne en panne.
                          if (_canZap) ...[
                            const SizedBox(width: 12),
                            FilledButton.tonalIcon(
                              onPressed: () => _zap(1),
                              icon: const Icon(Icons.skip_next),
                              label: const Text('Chaîne suivante'),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            // Barre retour+titre permanente : uniquement en VOD. En direct,
            // l'overlay maison (badge + zap + programme) la remplace — la
            // superposer créait un titre doublé illisible.
            if (!isLive)
              Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back,
                            color: Colors.white70),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 14),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Ligne « programme en cours » dans l'overlay du direct — la même donnée
/// EPG que dans la liste des chaînes, affichée là où on zappe.
class _OverlayProgram extends ConsumerWidget {
  final int accountId;
  final StreamItem item;
  const _OverlayProgram({required this.accountId, required this.item});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = item.epgChannelId ?? item.streamId;
    final program = ref.watch(
        currentProgramProvider((accountId: accountId, channelKey: key)));
    final p = program.asData?.value;
    if (p == null) return const SizedBox.shrink();
    // Barre de progression temporelle du programme en cours — la demande
    // de James : suivre un film/documentaire/match en direct, c'est savoir
    // où on en est (début — fin — avancement), comme sur une vraie télé.
    final now = DateTime.now();
    final total = p.stop.difference(p.start).inSeconds;
    final elapsed = now.difference(p.start).inSeconds;
    final fraction = total > 0 ? (elapsed / total).clamp(0.0, 1.0) : 0.0;
    final remaining = total > 0 ? (total - elapsed) ~/ 60 : 0;
    String fmt(DateTime d) =>
        '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(Icons.live_tv, color: Colors.white54, size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  p.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Text(fmt(p.start),
                  style: const TextStyle(color: Colors.white38, fontSize: 11)),
              const SizedBox(width: 8),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: fraction,
                    minHeight: 4,
                    backgroundColor: Colors.white.withValues(alpha: 0.15),
                    valueColor:
                        const AlwaysStoppedAnimation(Colors.redAccent),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Text(fmt(p.stop),
                  style: const TextStyle(color: Colors.white38, fontSize: 11)),
              if (remaining > 0) ...[
                const SizedBox(width: 8),
                Text('reste ${remaining}min',
                    style:
                        const TextStyle(color: Colors.white54, fontSize: 11)),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

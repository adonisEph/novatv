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

  const PlayerArgs({
    required this.item,
    required this.accountId,
    this.overrideUrl,
    this.title,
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
  Timer? _progressTimer;
  Timer? _stallTimer;
  Timer? _retryTimer;

  int _retryCount = 0;
  static const _maxRetries = 5;
  String? _statusMessage;
  bool _failed = false;
  bool _usedTsFallback = false;
  bool _stallCheckRunning = false;
  bool _liveOverlayVisible = true;
  Timer? _liveOverlayTimer;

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

  bool get isLive => widget.args.item.type == ContentType.live;

  @override
  void initState() {
    super.initState();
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
          await platform.setProperty('cache-secs', '5');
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

    _playingSub = _player.stream.playing.listen((playing) {
      // Playback resumed — clear transient status and refund retry budget.
      if (playing && mounted && !_failed) {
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
          widget.args.item.type, widget.args.item.streamId);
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
    final item = widget.args.item;
    if (isLive &&
        _usedTsFallback &&
        account.type.name == 'xtream' &&
        item.directUrl == null) {
      return repo.xtream.liveUrl(item.streamId, extension: 'ts');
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
      type: widget.args.item.type,
      streamId: widget.args.item.streamId,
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
    _errorSub?.cancel();
    _playingSub?.cancel();
    _saveProgress();
    _player.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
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
    final title = widget.args.title ?? widget.args.item.name;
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
                    ],
                  ),
                ),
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
                        ],
                      ),
                    ],
                  ),
                ),
              ),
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

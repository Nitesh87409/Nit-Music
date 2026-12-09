import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_flip_card/flutter_flip_card.dart';
import 'package:musify/main.dart';
import 'package:musify/models/position_data.dart';
import 'package:musify/services/lyrics_service.dart';
import 'package:musify/services/settings_manager.dart';
import 'package:musify/widgets/song_artwork.dart';
import 'package:musify/widgets/synced_lyrics_widget.dart';

/// Returns `-1` to skip next (swipe left), `1` to skip previous (swipe right),
/// or `0` when the gesture should snap back without changing tracks.
int shouldTriggerArtworkSwipe({
  required double dragDistance,
  required double velocity,
  required double cardWidth,
}) {
  if (cardWidth <= 0) return 0;

  final distanceThreshold = cardWidth * 0.25;
  final minFlickDistance = cardWidth * 0.12;
  const minFlickVelocity = 550.0;

  if (dragDistance.abs() >= distanceThreshold) {
    return dragDistance < 0 ? -1 : 1;
  }

  if (velocity.abs() >= minFlickVelocity &&
      dragDistance.abs() >= minFlickDistance &&
      dragDistance != 0 &&
      (dragDistance < 0) == (velocity < 0)) {
    return velocity < 0 ? -1 : 1;
  }

  return 0;
}

class NowPlayingArtwork extends StatefulWidget {
  const NowPlayingArtwork({
    super.key,
    required this.size,
    required this.metadata,
    required this.lyricsController,
    this.dominantColor,
    this.onSkipNext,
    this.onSkipPrevious,
    this.positionDataStream,
    this.enableHero = true,
  });

  final Size size;
  final MediaItem metadata;
  final FlipCardController lyricsController;
  final Color? dominantColor;
  final Future<void> Function()? onSkipNext;
  final Future<void> Function()? onSkipPrevious;
  final Stream<PositionData>? positionDataStream;
  final bool enableHero;

  @override
  State<NowPlayingArtwork> createState() => _NowPlayingArtworkState();
}

enum _ArtworkAnimPhase { idle, dragging, snapBack, exiting, entering }

class _NowPlayingArtworkState extends State<NowPlayingArtwork>
    with SingleTickerProviderStateMixin {
  static const Duration _exitDuration = Duration(milliseconds: 210);
  static const Duration _enterDuration = Duration(milliseconds: 340);
  static const Duration _snapBackDuration = Duration(milliseconds: 210);
  static const Duration _trackWaitTimeout = Duration(milliseconds: 550);

  late final AnimationController _slideController;
  late Animation<double> _slideAnimation;

  _ArtworkAnimPhase _phase = _ArtworkAnimPhase.idle;
  double _dragOffsetX = 0;
  double _activeCardWidth = 300;
  int _pendingSwipeDirection = 0;
  int? _queuedEntryDirection;
  Timer? _fallbackSnapTimer;
  int _lyricsEpoch = 0;

  String _trackKey(MediaItem item) =>
      item.extras?['ytid']?.toString() ?? item.id;

  void _scheduleLyricsCheck() {
    final epoch = ++_lyricsEpoch;
    final title = widget.metadata.title;
    final artist = widget.metadata.artist;
    final duration = widget.metadata.duration;
    unawaited(
      Future<void>.microtask(() async {
        if (!mounted || epoch != _lyricsEpoch) return;
        LyricsService.setActiveTrack(title, artist);
        if (offlineMode.value) return;
        await LyricsService.fetchLyrics(
          trackName: title,
          artistName: artist,
          duration: duration,
        );
      }),
    );
  }

  @override
  void initState() {
    super.initState();
    _slideController = AnimationController(vsync: this)
      ..addListener(_onSlideTick)
      ..addStatusListener(_onSlideStatusChanged);
    _slideAnimation = const AlwaysStoppedAnimation<double>(0);
    _scheduleLyricsCheck();
  }

  @override
  void didUpdateWidget(covariant NowPlayingArtwork oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.metadata.title != widget.metadata.title ||
        oldWidget.metadata.artist != widget.metadata.artist) {
      _scheduleLyricsCheck();
    }
    if (_trackKey(widget.metadata) != _trackKey(oldWidget.metadata) &&
        _pendingSwipeDirection != 0) {
      _fallbackSnapTimer?.cancel();
      if (_phase == _ArtworkAnimPhase.exiting &&
          _slideController.isAnimating) {
        _queuedEntryDirection = _pendingSwipeDirection;
      } else {
        _startEnterAnimation(_pendingSwipeDirection);
      }
    }
  }

  @override
  void dispose() {
    _fallbackSnapTimer?.cancel();
    _slideController.dispose();
    super.dispose();
  }

  void _onSlideTick() {
    if (!mounted) return;
    setState(() {
      _dragOffsetX = _slideAnimation.value;
    });
  }

  void _onSlideStatusChanged(AnimationStatus status) {
    if (status != AnimationStatus.completed || !mounted) return;

    if (_phase == _ArtworkAnimPhase.exiting) {
      final entryDirection = _queuedEntryDirection;
      _queuedEntryDirection = null;
      if (entryDirection != null && entryDirection != 0) {
        _startEnterAnimation(entryDirection);
      } else {
        _fallbackSnapTimer?.cancel();
        _fallbackSnapTimer = Timer(_trackWaitTimeout, () {
          if (!mounted) return;
          if (_phase == _ArtworkAnimPhase.exiting &&
              _pendingSwipeDirection != 0) {
            _pendingSwipeDirection = 0;
            _animateBackToCenter();
          }
        });
      }
      return;
    }

    if (_phase == _ArtworkAnimPhase.entering ||
        _phase == _ArtworkAnimPhase.snapBack) {
      setState(() {
        _phase = _ArtworkAnimPhase.idle;
        _dragOffsetX = 0;
        _pendingSwipeDirection = 0;
        _queuedEntryDirection = null;
      });
    }
  }

  void _animateSlide({
    required double from,
    required double to,
    required Duration duration,
    required Curve curve,
    required _ArtworkAnimPhase phase,
  }) {
    _phase = phase;
    _slideController.duration = duration;
    _slideAnimation = Tween<double>(
      begin: from,
      end: to,
    ).animate(CurvedAnimation(parent: _slideController, curve: curve));
    _slideController.forward(from: 0);
  }

  void _animateBackToCenter() {
    _fallbackSnapTimer?.cancel();
    _pendingSwipeDirection = 0;
    _queuedEntryDirection = null;
    if (_dragOffsetX.abs() < 0.5) {
      setState(() {
        _phase = _ArtworkAnimPhase.idle;
        _dragOffsetX = 0;
      });
      return;
    }
    _animateSlide(
      from: _dragOffsetX,
      to: 0,
      duration: _snapBackDuration,
      curve: Curves.easeOutCubic,
      phase: _ArtworkAnimPhase.snapBack,
    );
  }

  void _startEnterAnimation(int swipeDirection) {
    _fallbackSnapTimer?.cancel();
    _pendingSwipeDirection = 0;
    _queuedEntryDirection = null;
    final entryStart = -swipeDirection * _activeCardWidth * 1.1;
    setState(() {
      _dragOffsetX = entryStart;
    });
    _animateSlide(
      from: entryStart,
      to: 0,
      duration: _enterDuration,
      curve: Curves.easeOutCubic,
      phase: _ArtworkAnimPhase.entering,
    );
  }

  void _handleDragStart(DragStartDetails details) {
    _fallbackSnapTimer?.cancel();
    _slideController.stop();
    setState(() {
      _phase = _ArtworkAnimPhase.dragging;
      _pendingSwipeDirection = 0;
      _queuedEntryDirection = null;
    });
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (_phase != _ArtworkAnimPhase.dragging) return;
    final maxDrag = _activeCardWidth * 1.15;
    setState(() {
      _dragOffsetX = (_dragOffsetX + details.delta.dx).clamp(-maxDrag, maxDrag);
    });
  }

  void _handleDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    final direction = shouldTriggerArtworkSwipe(
      dragDistance: _dragOffsetX,
      velocity: velocity,
      cardWidth: _activeCardWidth,
    );

    if (direction == 0) {
      _animateBackToCenter();
      return;
    }

    _pendingSwipeDirection = direction;
    _queuedEntryDirection = null;
    final exitTarget = direction * _activeCardWidth * 1.25;
    _animateSlide(
      from: _dragOffsetX,
      to: exitTarget,
      duration: _exitDuration,
      curve: Curves.easeInCubic,
      phase: _ArtworkAnimPhase.exiting,
    );

    if (direction < 0) {
      unawaited((widget.onSkipNext ?? audioHandler.skipToNext)());
    } else {
      unawaited((widget.onSkipPrevious ?? audioHandler.skipToPrevious)());
    }
  }

  void _handleDragCancel() {
    if (_phase == _ArtworkAnimPhase.dragging) {
      _animateBackToCenter();
    }
  }

  double _currentOpacity(double cardWidth) {
    if (cardWidth <= 0) return 1;
    final progress = (_dragOffsetX.abs() / (cardWidth * 1.05)).clamp(0.0, 1.0);
    return (1.0 - progress * 0.85).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final screenWidth = widget.size.width;
    final screenHeight = widget.size.height;
    final isLandscape = screenWidth > screenHeight;
    final isDesktop = screenWidth > 800;
    final artworkWidth = isDesktop
        ? screenHeight * 0.48
        : isLandscape
        ? screenHeight * 0.65
        : screenWidth < 360
        ? screenWidth * 0.84
        : screenWidth < 600
        ? screenWidth * 0.88
        : screenWidth * 0.72;
    _activeCardWidth = artworkWidth;
    final artworkHeight = artworkWidth * 9 / 16;

    const borderRadius = 20.0;
    final frontArtwork = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: [
          BoxShadow(
            color:
                (widget.dominantColor ?? Theme.of(context).colorScheme.primary)
                    .withValues(alpha: 0.4),
            blurRadius: 40,
            offset: const Offset(0, 4),
            spreadRadius: 4,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: SongArtworkWidget(
          metadata: widget.metadata,
          size: artworkHeight,
          width: artworkWidth,
          height: artworkHeight,
          errorWidgetIconSize: widget.size.width / 8,
          borderRadius: borderRadius,
        ),
      ),
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onHorizontalDragStart: _handleDragStart,
      onHorizontalDragUpdate: _handleDragUpdate,
      onHorizontalDragEnd: _handleDragEnd,
      onHorizontalDragCancel: _handleDragCancel,
      child: Transform.translate(
        offset: Offset(_dragOffsetX, 0),
        child: Opacity(
          opacity: _currentOpacity(artworkWidth),
          child: ValueListenableBuilder<String?>(
            valueListenable: LyricsService.availableLyricsKeyNotifier,
            builder: (context, availableKey, _) {
              final trackKey = LyricsService.trackKeyFor(
                widget.metadata.title,
                widget.metadata.artist,
              );
              final hasLyrics = !offlineMode.value && availableKey == trackKey;
              if (!hasLyrics &&
                  widget.lyricsController.state != null &&
                  !widget.lyricsController.state!.isFront) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted &&
                      widget.lyricsController.state != null &&
                      !widget.lyricsController.state!.isFront) {
                    widget.lyricsController.flipcard();
                  }
                });
              }

              return FlipCard(
                rotateSide: RotateSide.right,
                onTapFlipping: hasLyrics,
                controller: widget.lyricsController,
                frontWidget: widget.enableHero
                    ? Hero(tag: 'now_playing_artwork', child: frontArtwork)
                    : frontArtwork,
                backWidget: Container(
                  width: artworkWidth,
                  height: artworkHeight,
                  decoration: BoxDecoration(
                    color: colorScheme.secondaryContainer,
                    borderRadius: BorderRadius.circular(borderRadius),
                    boxShadow: [
                      BoxShadow(
                        color:
                            (widget.dominantColor ??
                                    Theme.of(context).colorScheme.primary)
                                .withValues(alpha: 0.4),
                        blurRadius: 40,
                        offset: const Offset(0, 4),
                        spreadRadius: 4,
                      ),
                    ],
                  ),
                  child: SyncedLyricsWidget(
                    positionDataStream:
                        widget.positionDataStream ??
                        audioHandler.positionDataStream,
                    trackName: widget.metadata.title,
                    artistName: widget.metadata.artist,
                    duration: widget.metadata.duration,
                    width: artworkWidth,
                    height: artworkHeight,
                    onSeek: (position) {
                      audioHandler.seek(position);
                    },
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

import 'dart:math' as math;

import 'package:audio_service/audio_service.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:musify/extensions/l10n.dart';
import 'package:musify/main.dart';
import 'package:musify/models/position_data.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/services/settings_manager.dart';
import 'package:musify/utilities/formatter.dart';
import 'package:musify/utilities/mediaitem.dart';
import 'package:musify/utilities/palette_cache.dart';
import 'package:musify/widgets/no_artwork_cube.dart';
import 'package:musify/widgets/now_playing/marquee_text_widget.dart';
import 'package:musify/widgets/song_artwork.dart';

/// Resolves the next track title for the Car Mode Up Next teaser pill.
String? resolveUpNextTitle(
  List<MediaItem> queue,
  int currentIndex,
  AudioServiceRepeatMode repeatMode,
) {
  if (queue.isEmpty) return null;
  if (currentIndex >= 0 && currentIndex + 1 < queue.length) {
    return queue[currentIndex + 1].title;
  }
  if (repeatMode == AudioServiceRepeatMode.all && queue.length > 1) {
    return queue.first.title;
  }
  return null;
}

class CarModePage extends StatelessWidget {
  const CarModePage({super.key});

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<MediaItem?>(
      stream: audioHandler.mediaItem,
      initialData: audioHandler.mediaItem.value,
      builder: (context, mediaSnapshot) {
        final metadata = mediaSnapshot.data;
        if (metadata == null) {
          return const _EmptyCarModeScaffold();
        }
        final audioId = metadata.extras?['ytid'];

        return StreamBuilder<PlaybackState>(
          stream: audioHandler.playbackState.distinct(
            (prev, curr) =>
                prev.playing == curr.playing &&
                prev.processingState == curr.processingState,
          ),
          initialData: audioHandler.playbackState.value,
          builder: (context, playbackSnapshot) {
            return StreamBuilder<List<MediaItem>>(
              stream: audioHandler.queue,
              initialData: audioHandler.queue.value,
              builder: (context, queueSnapshot) {
                return StreamBuilder<PositionData>(
                  stream: audioHandler.positionDataStream,
                  builder: (context, positionSnapshot) {
                    return ListenableBuilder(
                      listenable: Listenable.merge([
                        userLikedSongsList,
                        shuffleNotifier,
                        repeatNotifier,
                        playbackSpeedNotifier,
                        playbackPitchNotifier,
                      ]),
                      builder: (context, _) {
                        final queue = queueSnapshot.data ?? const <MediaItem>[];
                        final repeatMode = repeatNotifier.value;
                        final accent =
                            PaletteCache.hasColorsFor(metadata.id)
                                ? (PaletteCache.vibrantColor ??
                                    PaletteCache.dominantColor ??
                                    Theme.of(context).colorScheme.primary)
                                : Theme.of(context).colorScheme.primary;

                        return CarModeView(
                          metadata: metadata,
                          playbackState: playbackSnapshot.data,
                          positionData: positionSnapshot.data,
                          upNextTitle: resolveUpNextTitle(
                            queue,
                            audioHandler.currentQueueIndex,
                            repeatMode,
                          ),
                          accentColor: accent,
                          isLiked: isSongAlreadyLiked(audioId),
                          shuffleEnabled: shuffleNotifier.value,
                          repeatMode: repeatMode,
                          hasPrevious: audioHandler.hasPrevious,
                          hasNext: audioHandler.hasNext,
                          playbackSpeed: playbackSpeedNotifier.value,
                          playbackPitch: playbackPitchNotifier.value,
                          onPlay: audioHandler.play,
                          onPause: audioHandler.pause,
                          onReplay: audioHandler.playAgain,
                          onPrevious:
                              audioHandler.hasPrevious
                                  ? audioHandler.skipToPrevious
                                  : null,
                          onNext:
                              audioHandler.hasNext
                                  ? () =>
                                      repeatMode == AudioServiceRepeatMode.one
                                          ? audioHandler.playAgain()
                                          : audioHandler.skipToNext()
                                  : null,
                          onSeek: audioHandler.seek,
                          onToggleLike:
                              audioId == null
                                  ? null
                                  : () => updateSongLikeStatus(
                                    audioId,
                                    !isSongAlreadyLiked(audioId),
                                    songData: mediaItemToMap(metadata),
                                  ),
                          onToggleShuffle:
                              () => audioHandler.setShuffleMode(
                                shuffleNotifier.value
                                    ? AudioServiceShuffleMode.none
                                    : AudioServiceShuffleMode.all,
                              ),
                          onCycleRepeat: () {
                            final AudioServiceRepeatMode nextMode;
                            if (repeatMode == AudioServiceRepeatMode.none) {
                              nextMode =
                                  queue.length <= 1
                                      ? AudioServiceRepeatMode.one
                                      : AudioServiceRepeatMode.all;
                            } else if (repeatMode ==
                                AudioServiceRepeatMode.all) {
                              nextMode = AudioServiceRepeatMode.one;
                            } else {
                              nextMode = AudioServiceRepeatMode.none;
                            }
                            repeatNotifier.value = nextMode;
                            audioHandler.setRepeatMode(nextMode);
                          },
                          onExit: () => Navigator.of(context).pop(),
                        );
                      },
                    );
                  },
                );
              },
            );
          },
        );
      },
    );
  }
}

class _EmptyCarModeScaffold extends StatelessWidget {
  const _EmptyCarModeScaffold();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0A0B10),
      body: SafeArea(
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                FluentIcons.vehicle_car_24_filled,
                size: 56,
                color: Colors.white70,
              ),
              const SizedBox(height: 16),
              const Text(
                'No track playing',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 24),
              _CarExitButton(onPressed: () => Navigator.of(context).pop()),
            ],
          ),
        ),
      ),
    );
  }
}

class CarModeView extends StatefulWidget {
  const CarModeView({
    super.key,
    required this.metadata,
    required this.playbackState,
    required this.positionData,
    required this.upNextTitle,
    required this.accentColor,
    required this.isLiked,
    required this.shuffleEnabled,
    required this.repeatMode,
    required this.hasPrevious,
    required this.hasNext,
    required this.playbackSpeed,
    required this.playbackPitch,
    required this.onPlay,
    required this.onPause,
    required this.onReplay,
    required this.onPrevious,
    required this.onNext,
    required this.onSeek,
    required this.onToggleLike,
    required this.onToggleShuffle,
    required this.onCycleRepeat,
    required this.onExit,
  });

  final MediaItem metadata;
  final PlaybackState? playbackState;
  final PositionData? positionData;
  final String? upNextTitle;
  final Color accentColor;
  final bool isLiked;
  final bool shuffleEnabled;
  final AudioServiceRepeatMode repeatMode;
  final bool hasPrevious;
  final bool hasNext;
  final double playbackSpeed;
  final double playbackPitch;
  final VoidCallback onPlay;
  final VoidCallback onPause;
  final VoidCallback onReplay;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<Duration> onSeek;
  final VoidCallback? onToggleLike;
  final VoidCallback onToggleShuffle;
  final VoidCallback onCycleRepeat;
  final VoidCallback onExit;

  @override
  State<CarModeView> createState() => _CarModeViewState();
}

class _CarModeViewState extends State<CarModeView> {
  bool _isDragging = false;
  double _dragSeconds = 0;

  bool get _hasCustomSpeedOrPitch =>
      (widget.playbackSpeed - 1.0).abs() > 0.005 ||
      (widget.playbackPitch - 1.0).abs() > 0.005;

  void _handleHorizontalSwipe(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity < -250 && widget.onNext != null) {
      HapticFeedback.mediumImpact();
      widget.onNext!();
    } else if (velocity > 250 && widget.onPrevious != null) {
      HapticFeedback.mediumImpact();
      widget.onPrevious!();
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent =
        Color.lerp(widget.accentColor, Colors.white, 0.12) ?? widget.accentColor;
    final topTint =
        Color.lerp(const Color(0xFF090B10), widget.accentColor, 0.24) ??
        const Color(0xFF121622);
    final isLive = widget.metadata.extras?['isLive'] == true;

    return Theme(
      data: ThemeData.dark(useMaterial3: true).copyWith(
        colorScheme: ColorScheme.dark(
          primary: accent,
          onPrimary:
              ThemeData.estimateBrightnessForColor(accent) == Brightness.light
                  ? Colors.black
                  : Colors.white,
          surface: const Color(0xFF0A0B10),
        ),
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF07080C),
        body: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                topTint,
                const Color(0xFF0B0D14),
                const Color(0xFF06070A),
              ],
            ),
          ),
          child: SafeArea(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isLandscape =
                    constraints.maxWidth > constraints.maxHeight;
                return GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragEnd: _handleHorizontalSwipe,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                      horizontal: isLandscape ? 28 : 22,
                      vertical: isLandscape ? 12 : 16,
                    ),
                    child: Column(
                      children: [
                        _buildTopBar(accent),
                        SizedBox(height: isLandscape ? 10 : 16),
                        Expanded(
                          child:
                              isLandscape
                                  ? _buildLandscapeBody(
                                    constraints,
                                    accent,
                                    isLive,
                                  )
                                  : _buildPortraitBody(
                                    constraints,
                                    accent,
                                    isLive,
                                  ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTopBar(Color accent) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Flexible(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: accent.withValues(alpha: 0.45)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  FluentIcons.vehicle_car_24_filled,
                  size: 20,
                  color: accent,
                ),
                const SizedBox(width: 8),
                const Flexible(
                  child: Text(
                    'CAR MODE',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.2,
                    ),
                  ),
                ),
                if (_hasCustomSpeedOrPitch) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '${widget.playbackSpeed.toStringAsFixed(2)}x',
                      style: TextStyle(
                        color: accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(width: 12),
        _CarExitButton(onPressed: widget.onExit),
      ],
    );
  }

  Widget _buildPortraitBody(
    BoxConstraints constraints,
    Color accent,
    bool isLive,
  ) {
    final compact = constraints.maxHeight < 620;
    final maxArtWidth = math.max<double>(160, constraints.maxWidth - 24);
    final reservedControlsHeight = isLive ? 270.0 : 355.0;
    final maxArtHeight = math.max<double>(
      96,
      constraints.maxHeight - reservedControlsHeight,
    );
    final artworkWidth = math.min(maxArtWidth, maxArtHeight * 16 / 9);
    final artworkHeight = artworkWidth * 9 / 16;

    return Column(
      children: [
        const Spacer(),
        _buildArtworkCard(artworkWidth, artworkHeight, accent),
        const SizedBox(height: 16),
        _buildTrackDetails(accent, centered: true),
        const Spacer(),
        if (!isLive) ...[
          _buildProgressSection(accent),
          const SizedBox(height: 16),
        ],
        _buildTransportRow(accent, compact: compact),
        const SizedBox(height: 16),
        _buildUtilityRow(accent),
      ],
    );
  }

  Widget _buildLandscapeBody(
    BoxConstraints constraints,
    Color accent,
    bool isLive,
  ) {
    final leftMaxWidth = (constraints.maxWidth - 72) * 0.44;
    final artworkWidth = math.min(
      leftMaxWidth,
      math.max<double>(160, (constraints.maxHeight - 130) * 1.45),
    );
    final artworkHeight = artworkWidth * 9 / 16;

    return Row(
      children: [
        Expanded(
          flex: 5,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _buildArtworkCard(artworkWidth, artworkHeight, accent),
              const SizedBox(height: 12),
              _buildTrackDetails(accent, centered: true),
            ],
          ),
        ),
        const SizedBox(width: 24),
        Expanded(
          flex: 6,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!isLive) ...[
                _buildProgressSection(accent),
                const SizedBox(height: 16),
              ],
              _buildTransportRow(accent, compact: constraints.maxHeight < 420),
              const SizedBox(height: 14),
              _buildUtilityRow(accent),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildArtworkCard(double width, double height, Color accent) {
    final hasLocalArt =
        widget.metadata.artUri?.scheme == 'file' &&
        (widget.metadata.extras?['artWorkPath']?.toString().isNotEmpty ??
            false);
    final hasNetworkArt =
        widget.metadata.artUri != null &&
        widget.metadata.artUri.toString().isNotEmpty &&
        widget.metadata.artUri?.scheme != 'file';

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.35),
            blurRadius: 36,
            spreadRadius: 2,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child:
          (hasLocalArt || hasNetworkArt)
              ? SongArtworkWidget(
                metadata: widget.metadata,
                size: height,
                width: width,
                height: height,
                borderRadius: 24,
                errorWidgetIconSize: 44,
              )
              : ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: Container(
                  width: width,
                  height: height,
                  color: Colors.white.withValues(alpha: 0.08),
                  alignment: Alignment.center,
                  child: NullArtworkWidget(
                    size: height,
                    iconSize: 44,
                    borderRadius: 24,
                  ),
                ),
              ),
    );
  }

  Widget _buildTrackDetails(Color accent, {required bool centered}) {
    final artist = widget.metadata.artist?.trim() ?? '';
    final upNext = widget.upNextTitle?.trim();

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment:
          centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        MarqueeTextWidget(
          text: widget.metadata.title,
          fontColor: Colors.white,
          fontSize: 24,
          fontWeight: FontWeight.w800,
        ),
        if (artist.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            artist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: centered ? TextAlign.center : TextAlign.start,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.78),
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
        if (upNext != null && upNext.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  FluentIcons.next_24_regular,
                  size: 15,
                  color: accent,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Up next: $upNext',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.85),
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildProgressSection(Color accent) {
    final position = widget.positionData?.position ?? Duration.zero;
    final duration = widget.positionData?.duration ?? Duration.zero;
    final maxSeconds =
        duration.inSeconds > 0 ? duration.inSeconds.toDouble() : 1.0;
    final currentSeconds =
        (_isDragging ? _dragSeconds : position.inSeconds.toDouble()).clamp(
          0.0,
          maxSeconds,
        );

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SliderTheme(
          data: SliderTheme.of(context).copyWith(
            trackHeight: 6,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 18),
            activeTrackColor: accent,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.2),
            thumbColor: Colors.white,
            overlayColor: accent.withValues(alpha: 0.2),
          ),
          child: Slider(
            value: currentSeconds,
            max: maxSeconds,
            onChanged: (value) {
              setState(() {
                _isDragging = true;
                _dragSeconds = value;
              });
            },
            onChangeEnd: (value) {
              widget.onSeek(Duration(seconds: value.toInt()));
              setState(() {
                _isDragging = false;
              });
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                formatDuration(currentSeconds.toInt()),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              Text(
                formatDuration(duration.inSeconds),
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.85),
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildTransportRow(Color accent, {required bool compact}) {
    final sideSize = compact ? 68.0 : 80.0;
    final playSize = compact ? 84.0 : 98.0;
    final sideIconSize = compact ? 30.0 : 36.0;
    final playIconSize = compact ? 38.0 : 46.0;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _CarTransportButton(
          size: sideSize,
          icon: FluentIcons.previous_24_filled,
          iconSize: sideIconSize,
          tooltip: context.l10n?.skipToPrevious ?? 'Previous',
          onPressed: widget.onPrevious,
        ),
        SizedBox(width: compact ? 20 : 28),
        _buildCenterPlayButton(accent, playSize, playIconSize),
        SizedBox(width: compact ? 20 : 28),
        _CarTransportButton(
          size: sideSize,
          icon: FluentIcons.next_24_filled,
          iconSize: sideIconSize,
          tooltip: context.l10n?.skipToNext ?? 'Next',
          onPressed: widget.onNext,
        ),
      ],
    );
  }

  Widget _buildCenterPlayButton(
    Color accent,
    double diameter,
    double iconSize,
  ) {
    final processingState = widget.playbackState?.processingState;
    final isPlaying = widget.playbackState?.playing ?? false;
    final isBuffering =
        processingState == AudioProcessingState.loading ||
        processingState == AudioProcessingState.buffering;
    final isCompleted = processingState == AudioProcessingState.completed;
    final foreground =
        ThemeData.estimateBrightnessForColor(accent) == Brightness.light
            ? Colors.black
            : Colors.white;

    final VoidCallback? onPressed;
    final Widget iconWidget;
    if (isBuffering) {
      onPressed = null;
      iconWidget = SizedBox(
        width: iconSize * 0.8,
        height: iconSize * 0.8,
        child: CircularProgressIndicator(
          strokeWidth: 3.5,
          valueColor: AlwaysStoppedAnimation<Color>(foreground),
        ),
      );
    } else if (isCompleted) {
      onPressed = widget.onReplay;
      iconWidget = Icon(
        FluentIcons.arrow_counterclockwise_24_regular,
        color: foreground,
        size: iconSize,
      );
    } else {
      onPressed = isPlaying ? widget.onPause : widget.onPlay;
      iconWidget = Icon(
        isPlaying
            ? FluentIcons.pause_24_filled
            : FluentIcons.play_24_filled,
        color: foreground,
        size: iconSize,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.45),
            blurRadius: 28,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Material(
        color: accent,
        shape: const CircleBorder(),
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: diameter,
            height: diameter,
            child: Center(child: iconWidget),
          ),
        ),
      ),
    );
  }

  Widget _buildUtilityRow(Color accent) {
    final repeatIcon =
        widget.repeatMode == AudioServiceRepeatMode.one
            ? FluentIcons.arrow_repeat_1_24_filled
            : widget.repeatMode == AudioServiceRepeatMode.all
            ? FluentIcons.arrow_repeat_all_24_filled
            : FluentIcons.arrow_repeat_all_off_24_regular;
    final repeatActive = widget.repeatMode != AudioServiceRepeatMode.none;

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _CarUtilityPill(
          icon:
              widget.isLiked
                  ? FluentIcons.heart_24_filled
                  : FluentIcons.heart_24_regular,
          label: widget.isLiked ? 'Liked' : 'Like',
          isActive: widget.isLiked,
          activeColor: Colors.redAccent,
          onPressed: widget.onToggleLike,
        ),
        const SizedBox(width: 12),
        _CarUtilityPill(
          icon:
              widget.shuffleEnabled
                  ? FluentIcons.arrow_shuffle_24_filled
                  : FluentIcons.arrow_shuffle_off_24_regular,
          label: 'Shuffle',
          isActive: widget.shuffleEnabled,
          activeColor: accent,
          onPressed: widget.onToggleShuffle,
        ),
        const SizedBox(width: 12),
        _CarUtilityPill(
          icon: repeatIcon,
          label:
              widget.repeatMode == AudioServiceRepeatMode.one
                  ? 'Repeat 1'
                  : 'Repeat',
          isActive: repeatActive,
          activeColor: accent,
          onPressed: widget.onCycleRepeat,
        ),
      ],
    );
  }
}

class _CarExitButton extends StatelessWidget {
  const _CarExitButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(24),
      child: InkWell(
        onTap: onPressed,
        borderRadius: BorderRadius.circular(24),
        child: const Padding(
          padding: EdgeInsets.symmetric(horizontal: 18, vertical: 11),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                FluentIcons.dismiss_24_filled,
                color: Colors.white,
                size: 18,
              ),
              SizedBox(width: 6),
              Text(
                'Exit',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CarTransportButton extends StatelessWidget {
  const _CarTransportButton({
    required this.size,
    required this.icon,
    required this.iconSize,
    required this.tooltip,
    required this.onPressed,
  });

  final double size;
  final IconData icon;
  final double iconSize;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.white.withValues(alpha: enabled ? 0.14 : 0.06),
        borderRadius: BorderRadius.circular(24),
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(
              icon,
              size: iconSize,
              color:
                  enabled
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.3),
            ),
          ),
        ),
      ),
    );
  }
}

class _CarUtilityPill extends StatelessWidget {
  const _CarUtilityPill({
    required this.icon,
    required this.label,
    required this.isActive,
    required this.activeColor,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final bool isActive;
  final Color activeColor;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Material(
        color:
            isActive
                ? activeColor.withValues(alpha: 0.22)
                : Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onPressed,
          child: Container(
            height: 54,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color:
                    isActive
                        ? activeColor.withValues(alpha: 0.65)
                        : Colors.white.withValues(alpha: 0.14),
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  icon,
                  size: 20,
                  color: isActive ? activeColor : Colors.white,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

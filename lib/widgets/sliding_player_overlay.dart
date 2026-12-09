import 'package:flutter/material.dart';
import 'package:musify/screens/now_playing_page.dart';
import 'package:musify/widgets/mini_player.dart';

/// Computes whether a vertical player drag should settle open (`1.0`) or
/// collapsed (`0.0`) based on drag direction, progress, and release velocity.
double resolvePlayerOverlayTarget({
  required double progress,
  required double velocity,
  required bool draggingDown,
}) {
  if (velocity > 420) return 0;
  if (velocity < -420) return 1;
  if (draggingDown) {
    return progress < 0.72 ? 0 : 1;
  }
  return progress > 0.25 ? 1 : 0;
}

class SlidingPlayerOverlay extends StatefulWidget {
  const SlidingPlayerOverlay({
    required this.animationController,
    required this.isVisible,
    this.bottomMargin = 0.0,
    super.key,
    this.miniPlayerBuilder,
    this.expandedPlayerBuilder,
  });

  final AnimationController animationController;
  final bool isVisible;
  final double bottomMargin;
  final Widget Function(VoidCallback onTap)? miniPlayerBuilder;
  final Widget Function(
    Animation<double> animation,
    VoidCallback onClose,
    VoidCallback onDragStart,
    ValueChanged<double> onDragUpdate,
    ValueChanged<double> onDragEnd,
  )? expandedPlayerBuilder;

  @override
  State<SlidingPlayerOverlay> createState() => _SlidingPlayerOverlayState();
}

class _SlidingPlayerOverlayState extends State<SlidingPlayerOverlay> {
  double _dragStartProgress = 1;
  bool _isDraggingOverlay = false;

  bool get _canInteract =>
      widget.isVisible || widget.animationController.value > 0;

  @override
  void initState() {
    super.initState();
    if (!widget.isVisible && widget.animationController.value > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _collapseIfHidden();
      });
    }
  }

  @override
  void didUpdateWidget(SlidingPlayerOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.isVisible &&
        widget.animationController.value > 0 &&
        widget.animationController.status != AnimationStatus.reverse) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _collapseIfHidden();
      });
    }
  }

  void _collapseIfHidden() {
    if (widget.isVisible || widget.animationController.value <= 0) {
      return;
    }
    _isDraggingOverlay = false;
    if (!TickerMode.valuesOf(context).enabled) {
      widget.animationController.value = 0;
      return;
    }
    if (widget.animationController.status != AnimationStatus.reverse) {
      widget.animationController.animateTo(
        0,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  double _dragSpan(double screenHeight) =>
      (screenHeight - widget.bottomMargin - MiniPlayer.playerHeight)
          .clamp(160.0, screenHeight);

  void _startOverlayDrag() {
    if (!_canInteract) return;
    _isDraggingOverlay = true;
    widget.animationController.stop();
    _dragStartProgress = widget.animationController.value;
  }

  void _updateOverlayDrag(double deltaY, double screenHeight) {
    if (!_canInteract) return;
    final nextValue =
        (widget.animationController.value - deltaY / _dragSpan(screenHeight))
            .clamp(0.0, 1.0);
    widget.animationController.value = nextValue;
  }

  void _endOverlayDrag(double velocity) {
    _isDraggingOverlay = false;
    if (!_canInteract) return;
    final currentProgress = widget.animationController.value;
    final target = widget.isVisible
        ? resolvePlayerOverlayTarget(
            progress: currentProgress,
            velocity: velocity,
            draggingDown:
                _dragStartProgress > 0.5 &&
                currentProgress <= _dragStartProgress,
          )
        : 0.0;
    widget.animationController.animateTo(
      target,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.isVisible && widget.animationController.isDismissed) {
      return const SizedBox.shrink();
    }

    final screenHeight = MediaQuery.sizeOf(context).height;
    final scaffoldColor = Theme.of(context).scaffoldBackgroundColor;

    void closeOverlay() {
      widget.animationController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }

    void openOverlay() {
      widget.animationController.animateTo(
        1,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOutCubic,
      );
    }

    final miniChild = RepaintBoundary(
      child: GestureDetector(
        onVerticalDragStart: (_) => _startOverlayDrag(),
        onVerticalDragUpdate: (details) =>
            _updateOverlayDrag(details.primaryDelta ?? 0, screenHeight),
        onVerticalDragEnd: (details) =>
            _endOverlayDrag(details.primaryVelocity ?? 0),
        onVerticalDragCancel: () {
          if (_isDraggingOverlay) {
            _endOverlayDrag(0);
          }
        },
        child: widget.miniPlayerBuilder != null
            ? widget.miniPlayerBuilder!(openOverlay)
            : MiniPlayer(onTap: openOverlay),
      ),
    );

    final expandedChild = RepaintBoundary(
      child: ColoredBox(
        color: scaffoldColor,
        child: widget.expandedPlayerBuilder != null
            ? widget.expandedPlayerBuilder!(
                widget.animationController,
                closeOverlay,
                _startOverlayDrag,
                (dy) => _updateOverlayDrag(dy, screenHeight),
                _endOverlayDrag,
              )
            : NowPlayingPage(
                isOverlay: true,
                overlayAnimation: widget.animationController,
                onClose: closeOverlay,
                onOverlayDragStart: _startOverlayDrag,
                onOverlayDragUpdate: (dy) =>
                    _updateOverlayDrag(dy, screenHeight),
                onOverlayDragEnd: _endOverlayDrag,
              ),
      ),
    );

    return AnimatedBuilder(
      animation: widget.animationController,
      child: expandedChild,
      builder: (context, cachedExpandedChild) {
        final progress = widget.animationController.value.clamp(0.0, 1.0);
        final dockSpan = _dragSpan(screenHeight);
        final translateY = (1.0 - progress) * dockSpan;
        final cardScale = 1.0 - (1.0 - progress) * 0.04;
        final isDockedOpen = progress >= 0.998;
        final overlayOpacity = (progress / 0.25).clamp(0.0, 1.0);
        final miniOpacity = (1.0 - (progress / 0.25)).clamp(0.0, 1.0);
        final scrimOpacity = (progress * 0.45).clamp(0.0, 0.45);

        return PopScope(
          canPop: progress == 0.0,
          onPopInvokedWithResult: (didPop, _) {
            if (didPop) return;
            if (progress > 0.0) {
              closeOverlay();
            }
          },
          child: SizedBox(
            width: double.infinity,
            height: screenHeight,
            child: Stack(
              children: [
                if (progress > 0.0)
                  Positioned.fill(
                    key: const ValueKey('player_overlay_scrim'),
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: scrimOpacity),
                      ),
                    ),
                  ),

                if (widget.isVisible)
                  Positioned(
                    key: const ValueKey('player_overlay_mini'),
                    left: 8,
                    right: 8,
                    bottom: widget.bottomMargin + 1.5,
                    child: IgnorePointer(
                      ignoring: !_isDraggingOverlay && progress > 0.05,
                      child: Opacity(
                        opacity: miniOpacity,
                        child: miniChild,
                      ),
                    ),
                  ),

                if (progress > 0.0)
                  Positioned(
                    key: const ValueKey('player_overlay_expanded'),
                    left: 0,
                    right: 0,
                    top: 0,
                    height: screenHeight,
                    child: IgnorePointer(
                      ignoring: !_isDraggingOverlay && progress < 0.02,
                      child: Transform.translate(
                        offset: Offset(0, translateY),
                        child: Transform.scale(
                          scale: cardScale,
                          alignment: Alignment.topCenter,
                          child: Opacity(
                            opacity: overlayOpacity,
                            child: ClipRRect(
                              clipBehavior:
                                  isDockedOpen ? Clip.none : Clip.antiAlias,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(20),
                                bottom: Radius.circular(13),
                              ),
                              child: cachedExpandedChild,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
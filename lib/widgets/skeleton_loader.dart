import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

class _SkeletonPulseController {
  static Ticker? _ticker;
  static int _activeHolders = 0;
  static final ValueNotifier<double> opacity = ValueNotifier<double>(0.85);
  static Duration _lastTick = Duration.zero;

  static void attach() {
    _activeHolders++;
    if (_ticker != null) return;
    _lastTick = Duration.zero;
    _ticker = Ticker((elapsed) {
      // Throttle updates (~20fps) so scrolling during loads never contends on Vsync.
      if (elapsed - _lastTick < const Duration(milliseconds: 48)) return;
      _lastTick = elapsed;
      final phase = (elapsed.inMilliseconds % 1400) / 1400.0;
      opacity.value = 0.55 + 0.40 * (0.5 + 0.5 * math.sin(phase * 2 * math.pi));
    })..start();
  }

  static void detach() {
    if (_activeHolders > 0) _activeHolders--;
    if (_activeHolders == 0) {
      _ticker?.dispose();
      _ticker = null;
    }
  }
}

class SkeletonLoader extends StatefulWidget {
  final Widget child;
  const SkeletonLoader({super.key, required this.child});

  @override
  State<SkeletonLoader> createState() => _SkeletonLoaderState();
}

class _SkeletonLoaderState extends State<SkeletonLoader> {
  @override
  void initState() {
    super.initState();
    _SkeletonPulseController.attach();
  }

  @override
  void dispose() {
    _SkeletonPulseController.detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: ValueListenableBuilder<double>(
        valueListenable: _SkeletonPulseController.opacity,
        child: widget.child,
        builder: (context, value, child) => Opacity(opacity: value, child: child),
      ),
    );
  }
}

class MixCardSkeleton extends StatelessWidget {
  const MixCardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final placeholderColor =
        Theme.of(context).colorScheme.surfaceContainerHighest;
    return SkeletonLoader(
      child: SizedBox(
        width: 192,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 192,
              height: 108,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: placeholderColor,
              ),
            ),
            const SizedBox(height: 10),
            Container(
              width: 100,
              height: 14,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                color: placeholderColor,
              ),
            ),
            const SizedBox(height: 6),
            Container(
              width: 50,
              height: 12,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(4),
                color: placeholderColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SongBarSkeleton extends StatelessWidget {
  const SongBarSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final placeholderColor =
        Theme.of(context).colorScheme.surfaceContainerHighest;
    return SkeletonLoader(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Row(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                color: placeholderColor,
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: double.infinity,
                    height: 14,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: placeholderColor,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: 150,
                    height: 12,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: placeholderColor,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 16),
            Container(
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: placeholderColor,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

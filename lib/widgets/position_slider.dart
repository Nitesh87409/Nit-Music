import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:musify/main.dart';
import 'package:musify/models/ab_loop_state.dart';
import 'package:musify/models/position_data.dart';
import 'package:musify/utilities/formatter.dart';
import 'package:musify/widgets/now_playing/now_playing_options_menu.dart';

class PositionSlider extends StatefulWidget {
  const PositionSlider({
    super.key,
    this.positionDataStream,
    this.onSeek,
    this.abLoopListenable,
    this.onAbLoopTap,
    this.onClearAbLoop,
  });

  final Stream<PositionData>? positionDataStream;
  final Future<void> Function(Duration)? onSeek;
  final ValueListenable<AbLoopState>? abLoopListenable;
  final VoidCallback? onAbLoopTap;
  final VoidCallback? onClearAbLoop;

  @override
  State<PositionSlider> createState() => _PositionSliderState();
}

class _PositionSliderState extends State<PositionSlider> {
  static const double _sliderTrackHorizontalInset = 14;
  bool _isDragging = false;
  double _dragValue = 0;

  @override
  Widget build(BuildContext context) {
    final loopListenable = widget.abLoopListenable ?? abLoopNotifier;
    return StreamBuilder<PositionData>(
      stream: widget.positionDataStream ?? audioHandler.positionDataStream,
      builder: (context, snapshot) {
        final streamData = snapshot.data;
        final fallbackDuration = widget.positionDataStream == null
            ? (audioHandler.mediaItem.valueOrNull?.duration ?? Duration.zero)
            : Duration.zero;
        final positionData = streamData == null
            ? PositionData(Duration.zero, Duration.zero, fallbackDuration)
            : (streamData.duration > Duration.zero
                  ? streamData
                  : PositionData(
                      streamData.position,
                      streamData.bufferedPosition,
                      fallbackDuration,
                    ));

        final totalSeconds = positionData.duration.inSeconds;
        final maxDuration = totalSeconds > 0
            ? totalSeconds.toDouble()
            : 1.0;

        final currentValue = _isDragging
            ? _dragValue
            : positionData.position.inSeconds.toDouble();

        return ValueListenableBuilder<AbLoopState>(
          valueListenable: loopListenable,
          builder: (context, abLoop, _) {
            return Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Stack(
                  alignment: Alignment.center,
                  children: [
                    if (abLoop.hasStart && positionData.duration.inSeconds > 0)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: _AbLoopTrackOverlay(
                            abLoop: abLoop,
                            totalSeconds: positionData.duration.inSeconds,
                            horizontalInset: _sliderTrackHorizontalInset,
                          ),
                        ),
                      ),
                    SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 2.0,
                        thumbShape: const RoundSliderThumbShape(
                          enabledThumbRadius: 6.0,
                        ),
                        overlayShape: const RoundSliderOverlayShape(
                          overlayRadius: _sliderTrackHorizontalInset,
                        ),
                        activeTrackColor: Theme.of(context).colorScheme.primary,
                        inactiveTrackColor: Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: 0.2),
                        thumbColor: Theme.of(context).colorScheme.primary,
                        overlayColor: Theme.of(
                          context,
                        ).colorScheme.primary.withValues(alpha: 0.1),
                      ),
                      child: Slider(
                        value: currentValue.clamp(0.0, maxDuration),
                        onChanged: (value) {
                          setState(() {
                            _isDragging = true;
                            _dragValue = value;
                          });
                        },
                        onChangeEnd: (value) {
                          if (totalSeconds > 0) {
                            (widget.onSeek ?? audioHandler.seek)(
                              Duration(
                                seconds: value.round().clamp(0, totalSeconds),
                              ),
                            );
                          }
                          setState(() {
                            _isDragging = false;
                          });
                        },
                        max: maxDuration,
                        semanticFormatterCallback: (value) =>
                            formatDuration(value.toInt()),
                      ),
                    ),
                  ],
                ),
                _buildPositionRow(context, positionData, abLoop),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildPositionRow(
    BuildContext context,
    PositionData positionData,
    AbLoopState abLoop,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final positionText = formatDuration(
      _isDragging ? _dragValue.toInt() : positionData.position.inSeconds,
    );
    final durationText = formatDuration(positionData.duration.inSeconds);
    final textStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: colorScheme.onSurface.withValues(alpha: 0.9),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(positionText, style: textStyle),
          if (abLoop.hasStart)
            _AbLoopStatusPill(
              abLoop: abLoop,
              onTap: widget.onAbLoopTap ?? () => showAbLoopSheet(context),
              onClear: widget.onClearAbLoop ?? audioHandler.clearAbLoop,
            ),
          Text(durationText, style: textStyle),
        ],
      ),
    );
  }
}

class _AbLoopTrackOverlay extends StatelessWidget {
  const _AbLoopTrackOverlay({
    required this.abLoop,
    required this.totalSeconds,
    required this.horizontalInset,
  });

  final AbLoopState abLoop;
  final int totalSeconds;
  final double horizontalInset;

  @override
  Widget build(BuildContext context) {
    if (totalSeconds <= 0 || abLoop.start == null) {
      return const SizedBox.shrink();
    }
    final primary = Theme.of(context).colorScheme.primary;
    final startFrac = (abLoop.start!.inSeconds / totalSeconds).clamp(0.0, 1.0);
    final endFrac = abLoop.end != null
        ? (abLoop.end!.inSeconds / totalSeconds).clamp(startFrac, 1.0)
        : null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final trackWidth = (constraints.maxWidth - horizontalInset * 2).clamp(
          1.0,
          constraints.maxWidth,
        );
        final aX = horizontalInset + startFrac * trackWidth;
        final bX = endFrac != null
            ? horizontalInset + endFrac * trackWidth
            : null;

        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.centerLeft,
          children: [
            if (bX != null)
              Positioned(
                left: aX,
                width: (bX - aX).clamp(2.0, trackWidth),
                child: Container(
                  height: 4,
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
            Positioned(
              left: aX - 1.5,
              child: Container(
                width: 3,
                height: 11,
                decoration: BoxDecoration(
                  color: primary,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            if (bX != null)
              Positioned(
                left: bX - 1.5,
                child: Container(
                  width: 3,
                  height: 11,
                  decoration: BoxDecoration(
                    color: primary,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _AbLoopStatusPill extends StatelessWidget {
  const _AbLoopStatusPill({
    required this.abLoop,
    required this.onTap,
    required this.onClear,
  });

  final AbLoopState abLoop;
  final VoidCallback onTap;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final startStr = formatDuration(abLoop.start!.inSeconds);
    final text = abLoop.isActive
        ? '$startStr ⇄ ${formatDuration(abLoop.end!.inSeconds)}'
        : 'A $startStr • B?';

    return Material(
      color: colorScheme.primary.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(10),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            onTap: onTap,
            borderRadius: const BorderRadius.horizontal(
              left: Radius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.only(
                left: 8,
                right: 4,
                top: 2,
                bottom: 2,
              ),
              child: Text(
                text,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.primary,
                ),
              ),
            ),
          ),
          InkWell(
            onTap: onClear,
            borderRadius: const BorderRadius.horizontal(
              right: Radius.circular(10),
            ),
            child: Padding(
              padding: const EdgeInsets.only(
                left: 2,
                right: 6,
                top: 2,
                bottom: 2,
              ),
              child: Icon(
                FluentIcons.dismiss_16_regular,
                size: 12,
                color: colorScheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

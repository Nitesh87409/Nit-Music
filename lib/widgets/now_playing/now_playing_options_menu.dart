import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:musify/extensions/l10n.dart';
import 'package:musify/main.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/services/settings_manager.dart';
import 'package:musify/utilities/flutter_toast.dart';
import 'package:musify/utilities/mediaitem.dart';
import 'package:musify/utilities/playlist_dialogs.dart';

const _speedPitchPresets =
    <({String label, double speed, double pitch})>[
      (label: '0.85x Slowed', speed: 0.85, pitch: 0.88),
      (label: '0.90x Chill', speed: 0.90, pitch: 0.93),
      (label: '1.0x Normal', speed: 1.00, pitch: 1.00),
      (label: '1.15x Speed Up', speed: 1.15, pitch: 1.00),
      (label: '1.25x Nightcore', speed: 1.25, pitch: 1.18),
    ];

String _formatSpeedPitchMultiplier(double value) =>
    '${value.toStringAsFixed(2)}x';

/// Opens the live Speed & Pitch presets and sliders bottom sheet over the active player.
void showSpeedAndPitchSheet(BuildContext context) {
  final theme = Theme.of(context);
  final colorScheme = theme.colorScheme;

  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) {
      return Theme(
        data: theme,
        child: SafeArea(
          top: false,
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHigh,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
            ),
            child: ListenableBuilder(
              listenable: Listenable.merge([
                playbackSpeedNotifier,
                playbackPitchNotifier,
              ]),
              builder: (_, __) {
                final speed = playbackSpeedNotifier.value;
                final pitch = playbackPitchNotifier.value;
                final isCustom =
                    (speed - 1.0).abs() > 0.005 ||
                    (pitch - 1.0).abs() > 0.005;

                return SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Center(
                        child: Container(
                          width: 40,
                          height: 4,
                          margin: const EdgeInsets.only(bottom: 16),
                          decoration: BoxDecoration(
                            color: colorScheme.onSurfaceVariant.withValues(
                              alpha: 0.4,
                            ),
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                      ),
                      Row(
                        children: [
                          Icon(
                            FluentIcons.top_speed_24_filled,
                            color: colorScheme.primary,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Speed & Pitch',
                              style: TextStyle(
                                color: colorScheme.onSurface,
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          TextButton.icon(
                            onPressed: isCustom
                                ? () => unawaited(
                                    audioHandler.resetSpeedAndPitch(),
                                  )
                                : null,
                            icon: const Icon(
                              FluentIcons.arrow_reset_24_regular,
                              size: 18,
                            ),
                            label: const Text('Reset'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: _speedPitchPresets.map((preset) {
                          final selected =
                              (speed - preset.speed).abs() < 0.005 &&
                              (pitch - preset.pitch).abs() < 0.005;
                          return ChoiceChip(
                            label: Text(preset.label),
                            selected: selected,
                            showCheckmark: false,
                            selectedColor: colorScheme.primary,
                            backgroundColor:
                                colorScheme.surfaceContainerHighest,
                            labelStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: selected
                                  ? colorScheme.onPrimary
                                  : colorScheme.onSurfaceVariant,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            onSelected: (_) {
                              unawaited(
                                audioHandler.setSpeedAndPitch(
                                  speed: preset.speed,
                                  pitch: preset.pitch,
                                ),
                              );
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 18),
                      _buildSpeedPitchSlider(
                        label: 'Speed',
                        value: speed,
                        min: 0.5,
                        max: 2,
                        divisions: 30,
                        colorScheme: colorScheme,
                        onChanged: (value) {
                          unawaited(
                            audioHandler.setSpeed(value, persist: false),
                          );
                        },
                        onChangeEnd: (value) {
                          unawaited(audioHandler.setSpeed(value));
                        },
                      ),
                      const SizedBox(height: 8),
                      _buildSpeedPitchSlider(
                        label: 'Pitch',
                        value: pitch,
                        min: 0.5,
                        max: 1.5,
                        divisions: 50,
                        colorScheme: colorScheme,
                        onChanged: (value) {
                          unawaited(
                            audioHandler.setPitch(value, persist: false),
                          );
                        },
                        onChangeEnd: (value) {
                          unawaited(audioHandler.setPitch(value));
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
    },
  );
}

Widget _buildSpeedPitchSlider({
  required String label,
  required double value,
  required double min,
  required double max,
  required int divisions,
  required ColorScheme colorScheme,
  required ValueChanged<double> onChanged,
  required ValueChanged<double> onChangeEnd,
}) {
  final clampedValue = value.clamp(min, max);
  return Column(
    mainAxisSize: MainAxisSize.min,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colorScheme.onSurface,
              fontSize: 14,
              fontWeight: FontWeight.w500,
            ),
          ),
          Text(
            _formatSpeedPitchMultiplier(clampedValue),
            style: TextStyle(
              color: colorScheme.primary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
      Slider(
        value: clampedValue,
        min: min,
        max: max,
        divisions: divisions,
        onChanged: onChanged,
        onChangeEnd: onChangeEnd,
      ),
    ],
  );
}

class NowPlayingOptionsMenu extends StatefulWidget {
  const NowPlayingOptionsMenu({
    super.key,
    required this.audioId,
    required this.metadata,
  });
  final dynamic audioId;
  final MediaItem metadata;

  @override
  State<NowPlayingOptionsMenu> createState() => _NowPlayingOptionsMenuState();
}

class _NowPlayingOptionsMenuState extends State<NowPlayingOptionsMenu> {
  late final ValueNotifier<bool> _songOfflineStatus;

  @override
  void initState() {
    super.initState();
    _songOfflineStatus = ValueNotifier<bool>(isSongAlreadyOffline(widget.audioId));
    userOfflineSongs.addListener(_syncOfflineStatus);
  }

  void _syncOfflineStatus() {
    final newStatus = isSongAlreadyOffline(widget.audioId);
    if (_songOfflineStatus.value != newStatus) {
      _songOfflineStatus.value = newStatus;
    }
  }

  @override
  void didUpdateWidget(NowPlayingOptionsMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.audioId != widget.audioId) {
      _songOfflineStatus.value = isSongAlreadyOffline(widget.audioId);
    }
  }

  @override
  void dispose() {
    userOfflineSongs.removeListener(_syncOfflineStatus);
    _songOfflineStatus.dispose();
    super.dispose();
  }

  Future<void> _toggleOffline() async {
    final originalValue = _songOfflineStatus.value;
    if (!originalValue && !await ensureDownloadAllowedForUi(context)) {
      return;
    }
    _songOfflineStatus.value = !originalValue;

    try {
      final bool success;
      if (originalValue) {
        success = await removeSongFromOffline(widget.audioId);
      } else {
        success = await makeSongOffline(mediaItemToMap(widget.metadata));
      }
      if (!success) {
        _songOfflineStatus.value = originalValue;
      }
    } catch (e) {
      _songOfflineStatus.value = originalValue;
      logger.log('Error toggling offline status', error: e);
    }
  }

  void _showSleepTimerDialog(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    showDialog(
      context: context,
      builder: (context) {
        final duration = sleepTimerNotifier.value ?? Duration.zero;
        var hours = duration.inMinutes ~/ 60;
        var minutes = duration.inMinutes % 60;

        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(FluentIcons.timer_24_regular, color: colorScheme.primary),
                  const SizedBox(width: 12),
                  Text(
                    context.l10n!.sleepTimer,
                    style: TextStyle(
                      color: colorScheme.onSurface,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    context.l10n!.selectDuration,
                    style: TextStyle(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: 14,
                    ),
                  ),
                  const SizedBox(height: 24),
                  _buildTimeSelector(
                    context: context,
                    label: context.l10n!.hours,
                    value: hours,
                    colorScheme: colorScheme,
                    onDecrement: () {
                      if (hours > 0) setState(() => hours--);
                    },
                    onIncrement: () => setState(() => hours++),
                  ),
                  const SizedBox(height: 16),
                  _buildTimeSelector(
                    context: context,
                    label: context.l10n!.minutes,
                    value: minutes,
                    colorScheme: colorScheme,
                    onDecrement: () {
                      if (minutes > 0) setState(() => minutes--);
                    },
                    onIncrement: () {
                      if (minutes < 59) setState(() => minutes++);
                    },
                  ),
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      ...[15, 30, 45, 60].map((mins) {
                        return ActionChip(
                          label: Text('$mins min'),
                          backgroundColor: colorScheme.surfaceContainerHighest,
                          labelStyle: TextStyle(
                            color: colorScheme.onSurfaceVariant,
                            fontSize: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          onPressed: () {
                            setState(() {
                              hours = mins ~/ 60;
                              minutes = mins % 60;
                            });
                          },
                        );
                      }),
                      ActionChip(
                        label: Text(context.l10n!.endOfSong),
                        backgroundColor: colorScheme.surfaceContainerHighest,
                        labelStyle: TextStyle(
                          color: colorScheme.onSurfaceVariant,
                          fontSize: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        onPressed: () {
                          audioHandler.setSleepTimerEndOfSong();
                          showToast(
                            context,
                            context.l10n!.sleepTimerSet,
                            duration: const Duration(seconds: 1, milliseconds: 500),
                          );
                          Navigator.pop(context);
                        },
                      ),
                    ],
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  style: TextButton.styleFrom(
                    foregroundColor: colorScheme.onSurfaceVariant,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(context.l10n!.cancel),
                ),
                FilledButton(
                  onPressed: () {
                    final duration = Duration(hours: hours, minutes: minutes);
                    if (duration.inSeconds > 0) {
                      audioHandler.setSleepTimer(duration);
                      showToast(
                        context,
                        context.l10n!.sleepTimerSet,
                        duration: const Duration(seconds: 1, milliseconds: 500),
                      );
                    }
                    Navigator.pop(context);
                  },
                  style: FilledButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(context.l10n!.setTimer),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildTimeSelector({
    required BuildContext context,
    required String label,
    required int value,
    required ColorScheme colorScheme,
    required VoidCallback onDecrement,
    required VoidCallback onIncrement,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(
              color: colorScheme.onSurface,
              fontWeight: FontWeight.w500,
              fontSize: 16,
            ),
          ),
          Row(
            children: [
              IconButton(
                icon: Icon(
                  FluentIcons.line_horizontal_1_24_regular,
                  color: colorScheme.onSurfaceVariant,
                ),
                style: IconButton.styleFrom(
                  backgroundColor: colorScheme.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: onDecrement,
              ),
              Container(
                width: 48,
                alignment: Alignment.center,
                child: Text(
                  '$value',
                  style: TextStyle(
                    color: colorScheme.onSurface,
                    fontWeight: FontWeight.bold,
                    fontSize: 20,
                  ),
                ),
              ),
              IconButton(
                icon: Icon(
                  FluentIcons.add_24_regular,
                  color: colorScheme.onSurfaceVariant,
                ),
                style: IconButton.styleFrom(
                  backgroundColor: colorScheme.surface,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
                onPressed: onIncrement,
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n!;
    final colorScheme = Theme.of(context).colorScheme;

    return PopupMenuButton<int>(
      icon: Icon(
        FluentIcons.more_vertical_24_regular,
        color: colorScheme.onSurface,
      ),
      iconSize: 24,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      color: colorScheme.surfaceContainerHigh.withValues(alpha: 0.75),
      elevation: 0,
      style: IconButton.styleFrom(
        shape: const CircleBorder(),
        padding: const EdgeInsets.all(12),
      ),
      onSelected: (value) {
        if (value == 1) {
          final isActive = sleepTimerNotifier.value != null;
          if (isActive) {
            audioHandler.cancelSleepTimer();
            sleepTimerNotifier.value = null;
            showToast(
              context,
              context.l10n!.sleepTimerCancelled,
              duration: const Duration(seconds: 1, milliseconds: 500),
            );
          } else {
            _showSleepTimerDialog(context);
          }
        } else if (value == 2) {
          showSpeedAndPitchSheet(context);
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 1,
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ValueListenableBuilder<Duration?>(
            valueListenable: sleepTimerNotifier,
            builder: (_, value, __) {
              final isActive = value != null;
              return Row(
                children: [
                  Icon(
                    isActive
                        ? FluentIcons.timer_24_filled
                        : FluentIcons.timer_24_regular,
                    size: 20,
                    color: isActive
                        ? Theme.of(context).colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  Text(
                    l10n.sleepTimer,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                ],
              );
            },
          ),
        ),
        PopupMenuItem(
          value: 2,
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ListenableBuilder(
            listenable: Listenable.merge([
              playbackSpeedNotifier,
              playbackPitchNotifier,
            ]),
            builder: (_, __) {
              final speed = playbackSpeedNotifier.value;
              final pitch = playbackPitchNotifier.value;
              final isActive =
                  (speed - 1.0).abs() > 0.005 || (pitch - 1.0).abs() > 0.005;
              return Row(
                children: [
                  Icon(
                    isActive
                        ? FluentIcons.top_speed_24_filled
                        : FluentIcons.top_speed_24_regular,
                    size: 20,
                    color: isActive
                        ? Theme.of(context).colorScheme.primary
                        : colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: 12),
                  const Text(
                    'Speed & Pitch',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                  ),
                  if (isActive) ...[
                    const SizedBox(width: 8),
                    Text(
                      _formatSpeedPitchMultiplier(speed),
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  ],
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}

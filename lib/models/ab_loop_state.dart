import 'package:flutter/foundation.dart';

/// Immutable A-B segment loop configuration for the active track.
@immutable
class AbLoopState {
  const AbLoopState({this.start, this.end, this.songId});

  static const empty = AbLoopState();
  static const minLoopDuration = Duration(seconds: 1);

  final Duration? start;
  final Duration? end;
  final String? songId;

  bool get hasStart => start != null;

  bool get isActive =>
      start != null && end != null && end! - start! >= minLoopDuration;

  bool shouldLoopBack(Duration position) => isActive && position >= end!;

  AbLoopState copyWith({
    Duration? start,
    Duration? end,
    String? songId,
    bool clearEnd = false,
  }) {
    return AbLoopState(
      start: start ?? this.start,
      end: clearEnd ? null : (end ?? this.end),
      songId: songId ?? this.songId,
    );
  }

  /// Normalizes candidate [start]/[end] points against optional [trackDuration].
  static ({Duration start, Duration end})? normalizeRange({
    required Duration start,
    required Duration end,
    Duration? trackDuration,
  }) {
    var s = start < Duration.zero ? Duration.zero : start;
    var e = end < Duration.zero ? Duration.zero : end;
    if (trackDuration != null && trackDuration > Duration.zero) {
      if (s > trackDuration) s = trackDuration;
      if (e > trackDuration) e = trackDuration;
    }
    if (e < s) {
      final tmp = s;
      s = e;
      e = tmp;
    }
    if (e - s < minLoopDuration) {
      if (trackDuration != null && trackDuration >= minLoopDuration) {
        if (s + minLoopDuration <= trackDuration) {
          e = s + minLoopDuration;
        } else {
          s = trackDuration - minLoopDuration;
          e = trackDuration;
        }
      } else {
        return null;
      }
    }
    return (start: s, end: e);
  }

  @override
  bool operator ==(Object other) =>
      other is AbLoopState &&
      other.start == start &&
      other.end == end &&
      other.songId == songId;

  @override
  int get hashCode => Object.hash(start, end, songId);
}

/// Global reactive notifier for the active track's A-B loop state.
final ValueNotifier<AbLoopState> abLoopNotifier = ValueNotifier<AbLoopState>(
  AbLoopState.empty,
);

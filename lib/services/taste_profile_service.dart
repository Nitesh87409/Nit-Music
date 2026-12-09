/*
 *     Copyright (C) 2026 Valeri Gokadze
 *
 *     Musify is free software: you can redistribute it and/or modify
 *     it under the terms of the GNU General Public License as published by
 *     the Free Software Foundation, either version 3 of the License, or
 *     (at your option) any later version.
 *
 *     Musify is distributed in the hope that it will be useful,
 *     but WITHOUT ANY WARRANTY; without even the implied warranty of
 *     MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *     GNU General Public License for more details.
 *
 *     You should have received a copy of the GNU General Public License
 *     along with this program.  If not, see <https://www.gnu.org/licenses/>.
 */

import 'dart:async';
import 'dart:math';

import 'package:hive/hive.dart';
import 'package:musify/main.dart' show logger;
import 'package:musify/services/data_manager.dart';

typedef TasteProfileReader = Map<String, dynamic>? Function();
typedef TasteProfileWriter = Future<void> Function(Map<String, dynamic> data);

/// Stores compact behavioral taste signals (early skips, completions, replays,
/// likes, and recent play cooldowns) in Hive key `'tasteProfile'` so they stay
/// on-device and sync inside the user's single Firestore document via SyncService.
class TasteProfileService {
  TasteProfileService({
    TasteProfileReader? readProfile,
    TasteProfileWriter? writeProfile,
    DateTime Function()? clock,
    this.persistDebounce = const Duration(milliseconds: 1200),
    this.enableLogging = true,
  }) : _readProfile = readProfile ?? _defaultReadProfile,
       _writeProfile = writeProfile ?? _defaultWriteProfile,
       _clock = clock ?? DateTime.now;

  static const String storageKey = 'tasteProfile';
  static const int schemaVersion = 1;
  static const int maxTracks = 150;
  static const int maxArtists = 80;

  static const Duration playedCooldownWindow = Duration(hours: 24);
  static const Duration skipCooldownWindow = Duration(hours: 48);

  final TasteProfileReader _readProfile;
  final TasteProfileWriter _writeProfile;
  final DateTime Function() _clock;
  final Duration persistDebounce;
  final bool enableLogging;

  Map<String, dynamic>? _cachedProfile;
  Timer? _persistTimer;
  bool _dirty = false;
  DateTime? _lastNegativeUpdateAt;

  DateTime? get lastNegativeUpdateAt => _lastNegativeUpdateAt;

  static Map<String, dynamic>? _defaultReadProfile() {
    if (!Hive.isBoxOpen('user')) return null;
    final raw = Hive.box('user').get(storageKey);
    if (raw is Map) {
      return _deepStringKeyedMap(raw);
    }
    return null;
  }

  static Future<void> _defaultWriteProfile(Map<String, dynamic> data) async {
    if (!Hive.isBoxOpen('user')) return;
    await addOrUpdateData<Map>('user', storageKey, data);
  }

  /// Normalizes artist strings for lookup and deduplication.
  static String normalizeArtistKey(String raw) {
    var cleaned = raw.trim().toLowerCase();
    if (cleaned.isEmpty ||
        cleaned == 'unknown' ||
        cleaned == 'unknown artist') {
      return '';
    }
    cleaned = cleaned.replaceFirst(RegExp(r'\s*-\s*topic$'), '');
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
    return cleaned;
  }

  /// Extracts the primary artist name from a song map.
  static String extractPrimaryArtistName(Map song) {
    var raw = song['artist']?.toString().trim() ?? '';
    final lower = raw.toLowerCase();
    if (raw.isEmpty || lower == 'unknown' || lower == 'unknown artist') {
      raw = song['videoAuthor']?.toString().trim() ?? '';
    }
    if (raw.isEmpty) return '';
    raw = raw.replaceFirst(RegExp(r'\s*-\s*topic$', caseSensitive: false), '');
    final parts = raw.split(
      RegExp(
        r'\s*(?:,|&|•|\||feat\.?|ft\.?|\bx\b)\s*',
        caseSensitive: false,
      ),
    );
    final primary = parts.first.trim();
    return primary.isNotEmpty ? primary : raw.trim();
  }

  /// Extracts normalized keys for all collaborating artists credited on a song.
  static List<String> extractArtistKeys(Map song) {
    final raw = song['artist']?.toString().trim() ?? '';
    final fallback = song['videoAuthor']?.toString().trim() ?? '';
    final source = raw.isNotEmpty && raw.toLowerCase() != 'unknown'
        ? raw
        : fallback;
    if (source.isEmpty) return const [];
    final cleaned = source.replaceFirst(
      RegExp(r'\s*-\s*topic$', caseSensitive: false),
      '',
    );
    final keys = <String>[];
    for (final part in cleaned.split(
      RegExp(
        r'\s*(?:,|&|•|\||feat\.?|ft\.?|\bx\b)\s*',
        caseSensitive: false,
      ),
    )) {
      final key = normalizeArtistKey(part);
      if (key.isNotEmpty && !keys.contains(key)) {
        keys.add(key);
      }
    }
    return keys;
  }

  void reloadFromStorage() {
    _persistTimer?.cancel();
    _dirty = false;
    _cachedProfile = _normalizeProfile(_readProfile());
  }

  Map<String, dynamic> getProfileSnapshot() {
    return _deepStringKeyedMap(_ensureLoaded());
  }

  double trackAffinity(String ytid) {
    if (ytid.isEmpty) return 0;
    final tracks = _ensureLoaded()['tracks'] as Map<String, dynamic>;
    final entry = tracks[ytid];
    if (entry is! Map) return 0;
    return (entry['score'] as num?)?.toDouble() ?? 0;
  }

  double artistAffinity(Map song) {
    final keys = extractArtistKeys(song);
    if (keys.isEmpty) return 0;
    final artists = _ensureLoaded()['artists'] as Map<String, dynamic>;
    var best = 0.0;
    var hasEntry = false;
    for (final key in keys) {
      final entry = artists[key];
      if (entry is! Map) continue;
      final score = (entry['score'] as num?)?.toDouble() ?? 0;
      if (!hasEntry || score > best) {
        best = score;
        hasEntry = true;
      }
    }
    return hasEntry ? best : 0;
  }

  bool isRecentlyPlayed(String ytid, {Duration? window}) {
    if (ytid.isEmpty) return false;
    final tracks = _ensureLoaded()['tracks'] as Map<String, dynamic>;
    final entry = tracks[ytid];
    if (entry is! Map) return false;
    final playedAt = (entry['lastPlayedAt'] as num?)?.toInt() ?? 0;
    if (playedAt <= 0) return false;
    final ageMs = _clock().millisecondsSinceEpoch - playedAt;
    return ageMs >= 0 && ageMs < (window ?? playedCooldownWindow).inMilliseconds;
  }

  bool isRecentlySkipped(String ytid, {Duration? window}) {
    if (ytid.isEmpty) return false;
    final tracks = _ensureLoaded()['tracks'] as Map<String, dynamic>;
    final entry = tracks[ytid];
    if (entry is! Map) return false;
    final skippedAt = (entry['lastSkippedAt'] as num?)?.toInt() ?? 0;
    if (skippedAt <= 0) return false;
    final score = (entry['score'] as num?)?.toDouble() ?? 0;
    if (score >= 0) return false;
    final ageMs = _clock().millisecondsSinceEpoch - skippedAt;
    return ageMs >= 0 && ageMs < (window ?? skipCooldownWindow).inMilliseconds;
  }

  List<Map<String, dynamic>> topAffinityArtists({int limit = 5}) {
    final artists = _ensureLoaded()['artists'] as Map<String, dynamic>;
    final entries = artists.entries
        .map((e) => Map<String, dynamic>.from(e.value as Map)..['key'] = e.key)
        .where((e) => ((e['score'] as num?)?.toDouble() ?? 0) > 0.5)
        .toList()
      ..sort((a, b) {
        final scoreCmp = ((b['score'] as num?)?.toDouble() ?? 0).compareTo(
          (a['score'] as num?)?.toDouble() ?? 0,
        );
        if (scoreCmp != 0) return scoreCmp;
        return ((b['updatedAt'] as num?)?.toInt() ?? 0).compareTo(
          (a['updatedAt'] as num?)?.toInt() ?? 0,
        );
      });
    return entries.take(limit).toList();
  }

  List<String> topPositiveYtIds({int limit = 10}) {
    final tracks = _ensureLoaded()['tracks'] as Map<String, dynamic>;
    final entries = tracks.entries
        .where((e) {
          final map = e.value as Map;
          return ((map['score'] as num?)?.toDouble() ?? 0) >= 1.5;
        })
        .toList()
      ..sort((a, b) {
        final aMap = a.value as Map;
        final bMap = b.value as Map;
        final scoreCmp = ((bMap['score'] as num?)?.toDouble() ?? 0).compareTo(
          (aMap['score'] as num?)?.toDouble() ?? 0,
        );
        if (scoreCmp != 0) return scoreCmp;
        return ((bMap['updatedAt'] as num?)?.toInt() ?? 0).compareTo(
          (aMap['updatedAt'] as num?)?.toInt() ?? 0,
        );
      });
    return entries.take(limit).map((e) => e.key).toList();
  }

  void markPlayedNow(Map song) {
    final ytid = song['ytid']?.toString() ?? '';
    if (ytid.isEmpty) return;

    final nowMs = _clock().millisecondsSinceEpoch;
    final profile = _ensureLoaded();
    final tracks = profile['tracks'] as Map<String, dynamic>;
    final entry = _ensureTrackEntry(tracks, song, nowMs);
    entry['lastPlayedAt'] = nowMs;
    entry['updatedAt'] = nowMs;
    _enforceCaps(profile);
    _schedulePersist();
  }

  void recordSessionOutcome({
    required Map song,
    required Duration listened,
    Duration? totalDuration,
    required bool completed,
    bool skippedManually = false,
  }) {
    final ytid = song['ytid']?.toString() ?? '';
    if (ytid.isEmpty) return;

    // Ignore near-zero accidental/loading-abort transitions unless user tapped skip.
    if (!completed && !skippedManually && listened < const Duration(seconds: 2)) {
      return;
    }

    final durationMs = totalDuration?.inMilliseconds ?? 0;
    final listenedMs = max(0, listened.inMilliseconds);
    final completionRatio = durationMs > 0 ? listenedMs / durationMs : 0.0;

    final isMeaningful =
        completed ||
        listened >= const Duration(seconds: 120) ||
        (durationMs > 0 && completionRatio >= 0.75);

    final isEarlySkip =
        !isMeaningful &&
        ((totalDuration == null || totalDuration > const Duration(seconds: 60))
            ? listened < const Duration(seconds: 25)
            : (skippedManually && listened < const Duration(seconds: 20)));

    final double trackDelta;
    final double artistDelta;
    final String label;

    if (isEarlySkip) {
      trackDelta = -3.0;
      artistDelta = -1.5;
      label = 'early_skip';
    } else if (isMeaningful) {
      trackDelta = completed ? 4.0 : 3.0;
      artistDelta = 2.0;
      label = completed ? 'completed' : 'meaningful';
    } else if (listened >= const Duration(seconds: 25)) {
      trackDelta = 1.0;
      artistDelta = 0.5;
      label = 'partial';
    } else {
      return;
    }

    final nowMs = _clock().millisecondsSinceEpoch;
    final profile = _ensureLoaded();
    final tracks = profile['tracks'] as Map<String, dynamic>;
    final entry = _ensureTrackEntry(tracks, song, nowMs);

    final nextTrackScore = (((entry['score'] as num?)?.toDouble() ?? 0) +
            trackDelta)
        .clamp(-12.0, 25.0);
    entry['score'] = nextTrackScore;
    entry['updatedAt'] = nowMs;

    if (isEarlySkip) {
      entry['skips'] = ((entry['skips'] as num?)?.toInt() ?? 0) + 1;
      entry['lastSkippedAt'] = nowMs;
      _lastNegativeUpdateAt = _clock();
    } else {
      entry['plays'] = ((entry['plays'] as num?)?.toInt() ?? 0) + 1;
      if (completed) {
        entry['completes'] = ((entry['completes'] as num?)?.toInt() ?? 0) + 1;
      }
      if (isMeaningful) {
        entry['lastPlayedAt'] = nowMs;
      }
    }

    final artistScore = _updateArtistAffinity(
      profile,
      song: song,
      delta: artistDelta,
      isSkip: isEarlySkip,
      nowMs: nowMs,
    );

    _enforceCaps(profile);
    _schedulePersist();

    _log(
      '[RECO_TASTE] $label ytid=$ytid listened=${listened.inSeconds}s '
      'trackScore=${nextTrackScore.toStringAsFixed(1)} '
      'artistScore=${artistScore.toStringAsFixed(1)} '
      'artist="${extractPrimaryArtistName(song)}"',
    );
  }

  void recordReplay(Map song) {
    final ytid = song['ytid']?.toString() ?? '';
    if (ytid.isEmpty) return;

    final nowMs = _clock().millisecondsSinceEpoch;
    final profile = _ensureLoaded();
    final tracks = profile['tracks'] as Map<String, dynamic>;
    final entry = _ensureTrackEntry(tracks, song, nowMs);

    final nextScore = (((entry['score'] as num?)?.toDouble() ?? 0) + 4.0)
        .clamp(-12.0, 25.0);
    entry['score'] = nextScore;
    entry['plays'] = ((entry['plays'] as num?)?.toInt() ?? 0) + 1;
    entry['lastPlayedAt'] = nowMs;
    entry['updatedAt'] = nowMs;

    final artistScore = _updateArtistAffinity(
      profile,
      song: song,
      delta: 2.5,
      isSkip: false,
      nowMs: nowMs,
    );

    _enforceCaps(profile);
    _schedulePersist();

    _log(
      '[RECO_TASTE] replay ytid=$ytid '
      'trackScore=${nextScore.toStringAsFixed(1)} '
      'artistScore=${artistScore.toStringAsFixed(1)}',
    );
  }

  void recordLikeChange(Map song, bool liked) {
    final ytid = song['ytid']?.toString() ?? '';
    if (ytid.isEmpty) return;

    final nowMs = _clock().millisecondsSinceEpoch;
    final profile = _ensureLoaded();
    final tracks = profile['tracks'] as Map<String, dynamic>;
    final entry = _ensureTrackEntry(tracks, song, nowMs);

    final trackDelta = liked ? 5.0 : -3.0;
    final artistDelta = liked ? 3.0 : -1.5;

    final nextScore = (((entry['score'] as num?)?.toDouble() ?? 0) + trackDelta)
        .clamp(-12.0, 25.0);
    entry['score'] = nextScore;
    entry['liked'] = liked;
    entry['updatedAt'] = nowMs;

    final artistScore = _updateArtistAffinity(
      profile,
      song: song,
      delta: artistDelta,
      isSkip: false,
      nowMs: nowMs,
    );

    _enforceCaps(profile);
    _schedulePersist();

    _log(
      '[RECO_TASTE] like=$liked ytid=$ytid '
      'trackScore=${nextScore.toStringAsFixed(1)} '
      'artistScore=${artistScore.toStringAsFixed(1)}',
    );
  }

  Future<void> flush() async {
    _persistTimer?.cancel();
    await _persistNow();
  }

  Map<String, dynamic> _ensureLoaded() {
    return _cachedProfile ??= _normalizeProfile(_readProfile());
  }

  Map<String, dynamic> _ensureTrackEntry(
    Map<String, dynamic> tracks,
    Map song,
    int nowMs,
  ) {
    final ytid = song['ytid']?.toString() ?? '';
    final existing = tracks[ytid];
    final artistName = extractPrimaryArtistName(song);
    final artistKey = normalizeArtistKey(artistName);

    if (existing is Map) {
      final map = _deepStringKeyedMap(existing);
      if ((map['title']?.toString() ?? '').isEmpty && song['title'] != null) {
        map['title'] = song['title'].toString();
      }
      if ((map['artist']?.toString() ?? '').isEmpty && artistName.isNotEmpty) {
        map['artist'] = artistName;
      }
      if ((map['artistKey']?.toString() ?? '').isEmpty &&
          artistKey.isNotEmpty) {
        map['artistKey'] = artistKey;
      }
      tracks[ytid] = map;
      return map;
    }

    final created = <String, dynamic>{
      'score': 0.0,
      'title': song['title']?.toString() ?? '',
      'artist': artistName,
      'artistKey': artistKey,
      'plays': 0,
      'skips': 0,
      'completes': 0,
      'liked': false,
      'lastPlayedAt': 0,
      'lastSkippedAt': 0,
      'updatedAt': nowMs,
    };
    tracks[ytid] = created;
    return created;
  }

  double _updateArtistAffinity(
    Map<String, dynamic> profile, {
    required Map song,
    required double delta,
    required bool isSkip,
    required int nowMs,
  }) {
    final artistName = extractPrimaryArtistName(song);
    final key = normalizeArtistKey(artistName);
    if (key.isEmpty) return 0;

    final artists = profile['artists'] as Map<String, dynamic>;
    final existing = artists[key];
    final entry = existing is Map
        ? _deepStringKeyedMap(existing)
        : <String, dynamic>{
            'name': artistName,
            'channelId': '',
            'score': 0.0,
            'plays': 0,
            'skips': 0,
            'updatedAt': nowMs,
          };

    final songChannelId = song['artistId']?.toString().trim() ?? '';
    if (songChannelId.startsWith('UC') &&
        (entry['channelId']?.toString() ?? '').isEmpty) {
      entry['channelId'] = songChannelId;
    }

    final nextScore = (((entry['score'] as num?)?.toDouble() ?? 0) + delta)
        .clamp(-10.0, 30.0);
    entry['score'] = nextScore;
    entry['updatedAt'] = nowMs;
    if (isSkip) {
      entry['skips'] = ((entry['skips'] as num?)?.toInt() ?? 0) + 1;
    } else if (delta > 0) {
      entry['plays'] = ((entry['plays'] as num?)?.toInt() ?? 0) + 1;
    }

    artists[key] = entry;
    return nextScore;
  }

  void _enforceCaps(Map<String, dynamic> profile) {
    final tracks = profile['tracks'] as Map<String, dynamic>;
    if (tracks.length > maxTracks) {
      final sortedKeys = tracks.keys.toList()
        ..sort((a, b) {
          final aMap = tracks[a] as Map;
          final bMap = tracks[b] as Map;
          return ((aMap['updatedAt'] as num?)?.toInt() ?? 0).compareTo(
            (bMap['updatedAt'] as num?)?.toInt() ?? 0,
          );
        });
      final removeCount = tracks.length - maxTracks;
      for (var i = 0; i < removeCount; i++) {
        tracks.remove(sortedKeys[i]);
      }
    }

    final artists = profile['artists'] as Map<String, dynamic>;
    if (artists.length > maxArtists) {
      final sortedKeys = artists.keys.toList()
        ..sort((a, b) {
          final aMap = artists[a] as Map;
          final bMap = artists[b] as Map;
          return ((aMap['updatedAt'] as num?)?.toInt() ?? 0).compareTo(
            (bMap['updatedAt'] as num?)?.toInt() ?? 0,
          );
        });
      final removeCount = artists.length - maxArtists;
      for (var i = 0; i < removeCount; i++) {
        artists.remove(sortedKeys[i]);
      }
    }
  }

  void _schedulePersist() {
    _dirty = true;
    if (persistDebounce <= Duration.zero) {
      unawaited(_persistNow());
      return;
    }
    _persistTimer?.cancel();
    _persistTimer = Timer(persistDebounce, () {
      unawaited(_persistNow());
    });
  }

  Future<void> _persistNow() async {
    if (!_dirty) return;
    final profile = _cachedProfile;
    if (profile == null) return;
    _dirty = false;
    try {
      await _writeProfile(_deepStringKeyedMap(profile));
    } catch (e, stackTrace) {
      _log('Error persisting taste profile', error: e, stackTrace: stackTrace);
    }
  }

  void _log(String message, {Object? error, StackTrace? stackTrace}) {
    if (!enableLogging) return;
    try {
      logger.log(message, error: error, stackTrace: stackTrace);
    } catch (_) {
      // Ignore logger failures in isolated unit-test environments.
    }
  }

  static Map<String, dynamic> _normalizeProfile(Map<String, dynamic>? raw) {
    final normalizedTracks = <String, dynamic>{};
    final normalizedArtists = <String, dynamic>{};

    final rawTracks = raw?['tracks'];
    if (rawTracks is Map) {
      for (final entry in rawTracks.entries) {
        final key = entry.key.toString();
        if (key.isEmpty || entry.value is! Map) continue;
        normalizedTracks[key] = _deepStringKeyedMap(entry.value as Map);
      }
    }

    final rawArtists = raw?['artists'];
    if (rawArtists is Map) {
      for (final entry in rawArtists.entries) {
        final key = entry.key.toString();
        if (key.isEmpty || entry.value is! Map) continue;
        normalizedArtists[key] = _deepStringKeyedMap(entry.value as Map);
      }
    }

    return <String, dynamic>{
      'version': schemaVersion,
      'tracks': normalizedTracks,
      'artists': normalizedArtists,
    };
  }

  static Map<String, dynamic> _deepStringKeyedMap(Map source) {
    final result = <String, dynamic>{};
    for (final entry in source.entries) {
      final key = entry.key.toString();
      final value = entry.value;
      if (value is Map) {
        result[key] = _deepStringKeyedMap(value);
      } else if (value is List) {
        result[key] = List<dynamic>.from(value);
      } else {
        result[key] = value;
      }
    }
    return result;
  }
}

final TasteProfileService tasteProfileService = TasteProfileService();

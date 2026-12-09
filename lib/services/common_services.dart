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
 *
 *
 *     For more information about Musify, including how to contribute,
 *     please visit: https://github.com/gokadzev/Musify
 */

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/widgets.dart';
import 'package:hive/hive.dart';
import 'package:http/http.dart' as http;
import 'package:musify/constants/clients.dart';
import 'package:musify/main.dart' show logger;
import 'package:musify/services/artist_service.dart';
import 'package:musify/services/data_manager.dart';
import 'package:musify/services/io_service.dart';
import 'package:musify/services/lyrics_manager.dart';
import 'package:musify/services/playlists_manager.dart';
import 'package:musify/services/proxy_manager.dart';
import 'package:musify/services/recommendation_engine.dart';
import 'package:musify/services/search_recommendation_service.dart';
import 'package:musify/services/settings_manager.dart';
import 'package:musify/services/taste_profile_service.dart';
import 'package:musify/utilities/app_utils.dart';
import 'package:musify/utilities/flutter_toast.dart';
import 'package:musify/utilities/formatter.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

List globalSongs = [];

ValueNotifier<List> userLikedSongsList = ValueNotifier<List>(
  Hive.box('user').get('likedSongs', defaultValue: []),
);

ValueNotifier<List<String>> userLikedRadioStations =
    ValueNotifier<List<String>>(
      List<String>.from(
        Hive.box('user').get('likedRadioStations', defaultValue: []),
      ),
    );

ValueNotifier<List> userRecentlyPlayed = ValueNotifier<List>(
  Hive.box('user').get('recentlyPlayedSongs', defaultValue: []),
);
ValueNotifier<List> userOfflineSongs = ValueNotifier<List>(
  Hive.box('userNoBackup').get('offlineSongs', defaultValue: []),
);

Set<String> _createSongIdCache(ValueNotifier<List> source) {
  final cache = _songIds(source.value);

  source.addListener(() {
    cache
      ..clear()
      ..addAll(_songIds(source.value));
  });

  return cache;
}

Set<String> _songIds(Iterable songs) => songs
    .whereType<Map>()
    .map((song) => song['ytid']?.toString())
    .whereType<String>()
    .where((ytid) => ytid.isNotEmpty)
    .toSet();

final _cachedLikedSongIds = _createSongIdCache(userLikedSongsList);
final _cachedOfflineSongIds = _createSongIdCache(userOfflineSongs);

dynamic nextRecommendedSong;

var _songLikeUpdateToken = 0;
final _latestSongLikeUpdateTokens = <String, int>{};

final lyrics = ValueNotifier<String?>(null);
String? lastFetchedLyrics;

void reloadSongLibraryStateFromStorage() {
  final userBox = Hive.box('user');
  userLikedSongsList.value = List.from(
    userBox.get('likedSongs', defaultValue: []),
  );
  userRecentlyPlayed.value = List.from(
    userBox.get('recentlyPlayedSongs', defaultValue: []),
  );
  tasteProfileService.reloadFromStorage();
}

// Timeouts and durations used across manifest fetching and cache validation.
const Duration _manifestTimeout = Duration(seconds: 15);
const Duration _cacheValidationDuration = Duration(hours: 1);
const Duration _cachedUrlHeadTimeout = Duration(seconds: 5);

DateTime? _lastVolatileStreamResetAt;

/// Clears volatile in-memory stream metadata and marks cached URLs older than
/// now for fast validation on next use (e.g. after returning from idle background).
void clearVolatileStreamCaches() {
  _selectedAudioStreams.clear();
  _resolvedStreamHeaders.clear();
  _lastVolatileStreamResetAt = DateTime.now();
}

Future<StreamManifest?> _fetchManifestForClients(
  String songId, {
  List<YoutubeApiClient>? clients,
  bool requireWatchPage = true,
}) {
  return ytClient.videos.streams
      .getManifest(
        songId,
        ytClients: clients,
        requireWatchPage: requireWatchPage,
        maxRetries: 2,
      )
      .timeout(_manifestTimeout);
}

/// Fetches a stream manifest for a song, honoring proxy settings and falling back cleanly.
Future<StreamManifest?> _fetchStreamManifest(String songId) async {
  if (useProxy.value) {
    return ProxyManager().getSongManifest(songId).timeout(_manifestTimeout);
  }

  final primaryClient = customClients.isNotEmpty
      ? customClients.first
      : YoutubeApiClient.visionOs;
  final attempts = <({
    List<YoutubeApiClient>? clients,
    bool requireWatchPage,
    YoutubeApiClient headerClient,
  })>[
    (
      clients: customClients,
      requireWatchPage: false,
      headerClient: primaryClient,
    ),
    (
      clients: customClients,
      requireWatchPage: true,
      headerClient: primaryClient,
    ),
    (
      clients: const [YoutubeApiClient.tv],
      requireWatchPage: true,
      headerClient: YoutubeApiClient.tv,
    ),
  ];

  Object? lastError;
  for (final attempt in attempts) {
    for (var retryOnClosed = 0; retryOnClosed < 2; retryOnClosed++) {
      try {
        final manifest = await _fetchManifestForClients(
          songId,
          clients: attempt.clients,
          requireWatchPage: attempt.requireWatchPage,
        );
        if (manifest != null && manifest.audioOnly.isNotEmpty) {
          _resolvedStreamHeaders[songId] = clientRequestHeaders(
            attempt.headerClient,
          );
          return manifest;
        }
        break;
      } on HttpClientClosedException catch (e) {
        lastError = e;
        continue;
      } catch (e) {
        lastError = e;
        break;
      }
    }
  }

  if (lastError != null) {
    throw lastError;
  }
  return null;
}

/// Returns a cached song URL if present and still valid.
Future<String?> _getCachedSongUrl(
  String cacheKey,
  Duration cacheDuration,
) async {
  final cachedUrl = await getData(
    'cache',
    cacheKey,
    cachingDuration: cacheDuration,
  );

  if (cachedUrl is! String || cachedUrl.isEmpty) {
    return null;
  }

  final cacheBox = await Hive.openBox('cache');
  final cacheDate = cacheBox.get('${cacheKey}_date') as DateTime?;
  final now = DateTime.now();
  final resetAt = _lastVolatileStreamResetAt;
  final isOld =
      cacheDate != null &&
      (now.difference(cacheDate) > _cacheValidationDuration ||
          (resetAt != null && cacheDate.isBefore(resetAt)));

  if (!isOld) {
    return cachedUrl;
  }

  if (await _validateCachedUrl(cachedUrl)) {
    return cachedUrl;
  }

  await deleteData('cache', cacheKey);
  await deleteData('cache', '${cacheKey}_date');
  return null;
}

/// Checks if a cached URL still responds successfully.
Future<bool> _validateCachedUrl(String cachedUrl) async {
  try {
    final headers = customClients.isNotEmpty
        ? clientRequestHeaders(customClients.first)
        : null;
    final response = await http
        .head(Uri.parse(cachedUrl), headers: headers)
        .timeout(_cachedUrlHeadTimeout);
    return response.statusCode >= 200 && response.statusCode < 300;
  } catch (_) {
    return false;
  }
}

Future<List> fetchSongsList(String searchQuery) async {
  try {
    // If not in cache, perform the search
    final List<Video> searchResults = await ytClient.search
        .search(searchQuery)
        .timeout(const Duration(seconds: 8));
    final songsList = searchResults
        .map((video) => returnSongLayout(0, video))
        .toList();

    return songsList;
  } catch (e, stackTrace) {
    logger.log('Error in fetchSongsList', error: e, stackTrace: stackTrace);
    return [];
  }
}

Future<List>? _recommendedSongsInFlight;
List _recommendedSongsCache = [];
DateTime? _recommendedSongsCacheTime;
bool? _recommendedCacheExternal;
Set<String> _lastRecommendedSeedIds = {};

Future<List>? _quickPicksInFlight;
List _quickPicksCache = [];
DateTime? _quickPicksCacheTime;

bool _hasFreshRecommendationCache(List cache, DateTime? cachedAt) {
  if (cache.isEmpty || cachedAt == null) return false;
  if (DateTime.now().difference(cachedAt).inMinutes >= 15) return false;
  final lastNegative = tasteProfileService.lastNegativeUpdateAt;
  if (lastNegative != null && lastNegative.isAfter(cachedAt)) {
    return false;
  }
  return true;
}

({Set<String> likedYtIds, Set<String> likedArtistKeys, Set<String> keywords})
_recommendationSignals() {
  final likedYtIds = _songIds(userLikedSongsList.value);
  final likedArtistKeys = RecommendationEngine.extractLikedArtistKeys(
    userLikedSongsList.value,
  );
  final keywords = <String>{
    for (final entry in getSortedSearchTerms().take(6))
      entry.key.trim().toLowerCase(),
    for (final tag in getTimeBasedMoodTags().take(3)) tag.trim().toLowerCase(),
  }..removeWhere((k) => k.isEmpty);
  return (
    likedYtIds: likedYtIds,
    likedArtistKeys: likedArtistKeys,
    keywords: keywords,
  );
}

String _summarizeTracks(List<Map<String, dynamic>> tracks, {int count = 3}) {
  return tracks
      .take(count)
      .map((s) => '${s['title']} (${s['artist']})')
      .join(' | ');
}

Future<({List<Map<String, dynamic>> candidates, bool usedRadio})>
_fetchRelatedRadioOrFallback(String songYtId, {int limit = 28}) async {
  final normalizedId = songYtId.trim();
  if (normalizedId.isEmpty) {
    return (candidates: <Map<String, dynamic>>[], usedRadio: false);
  }

  final candidates = <Map<String, dynamic>>[];
  final seenIds = <String>{};
  final sw = Stopwatch()..start();
  var usedRadio = false;

  try {
    final radioVideos = await ytMusicClient.music
        .getRelatedRadio(normalizedId, limit: limit)
        .timeout(const Duration(seconds: 7));
    for (final video in radioVideos) {
      final layout = returnSongLayout(0, video);
      final id = layout['ytid']?.toString() ?? '';
      if (id.isEmpty || id == normalizedId || !seenIds.add(id)) continue;
      if (!RecommendationEngine.isCleanMusicCandidate(layout)) continue;
      candidates.add(layout);
    }
    usedRadio = candidates.isNotEmpty;
    logger.log(
      '[RECO_RADIO] seed=$normalizedId raw=${radioVideos.length} '
      'clean=${candidates.length} ms=${sw.elapsedMilliseconds}',
    );
  } catch (e) {
    logger.log(
      '[RECO_RADIO] seed=$normalizedId radio_error=$e ms=${sw.elapsedMilliseconds}',
    );
  }

  if (candidates.length < 5) {
    try {
      final song = await ytClient.videos
          .get(normalizedId)
          .timeout(const Duration(seconds: 7));
      final relatedVideos =
          await ytClient.videos
              .getRelatedVideos(song)
              .timeout(const Duration(seconds: 7)) ??
          [];
      for (final video in relatedVideos) {
        final layout = returnSongLayout(0, video);
        final id = layout['ytid']?.toString() ?? '';
        if (id.isEmpty || id == normalizedId || !seenIds.add(id)) continue;
        if (!RecommendationEngine.isCleanMusicCandidate(layout)) continue;
        candidates.add(layout);
      }
      logger.log(
        '[RECO_RADIO] seed=$normalizedId fallback_watchpage '
        'raw=${relatedVideos.length} combined=${candidates.length}',
      );
    } catch (e) {
      logger.log('[RECO_RADIO] seed=$normalizedId fallback_error=$e');
    }
  }

  return (candidates: candidates, usedRadio: usedRadio);
}

Future<List> getRecommendedSongs() async {
  final isExternal = externalRecommendations.value;
  if (_recommendedCacheExternal == isExternal &&
      _hasFreshRecommendationCache(
        _recommendedSongsCache,
        _recommendedSongsCacheTime,
      )) {
    return _recommendedSongsCache;
  }
  if (_recommendedSongsInFlight != null) {
    return _recommendedSongsInFlight!;
  }

  final future = _fetchRecommendedSongs(isExternal);
  _recommendedSongsInFlight = future;
  try {
    final result = await future;
    if (result.isNotEmpty) {
      _recommendedSongsCache = result;
      _recommendedSongsCacheTime = DateTime.now();
      _recommendedCacheExternal = isExternal;
    }
    return result;
  } finally {
    if (identical(_recommendedSongsInFlight, future)) {
      _recommendedSongsInFlight = null;
    }
  }
}

Future<List> _fetchRecommendedSongs(bool isExternal) async {
  try {
    if (isExternal &&
        (userRecentlyPlayed.value.isNotEmpty ||
            userLikedSongsList.value.isNotEmpty)) {
      final personalized = await _getRecommendationsFromRecentlyPlayed();
      if (personalized.isNotEmpty) {
        return personalized;
      }
    }
    return await _getRecommendationsFromMixedSources();
  } catch (e, stackTrace) {
    logger.log(
      'Error in getRecommendedSongs',
      error: e,
      stackTrace: stackTrace,
    );
    return _recommendedSongsCache.isNotEmpty ? _recommendedSongsCache : [];
  }
}

Future<List> _getRecommendationsFromRecentlyPlayed() async {
  final seeds = RecommendationEngine.selectSeeds(
    recentlyPlayed: userRecentlyPlayed.value.whereType<Map>().toList(),
    likedSongs: userLikedSongsList.value.whereType<Map>().toList(),
    taste: tasteProfileService,
    preferYtIds: tasteProfileService.topPositiveYtIds().toSet(),
  );
  if (seeds.isEmpty) {
    _lastRecommendedSeedIds = {};
    return [];
  }
  _lastRecommendedSeedIds = seeds
      .map((s) => s['ytid']?.toString().trim() ?? '')
      .where((id) => id.isNotEmpty)
      .toSet();

  final extraCandidates = <Map<String, dynamic>>[];
  final topArtist = tasteProfileService.topAffinityArtists(limit: 1);
  final channelId =
      topArtist.isNotEmpty &&
          RecommendationEngine.isPreferredPersonalTaste(topArtist.first)
      ? (topArtist.first['channelId']?.toString() ?? '')
      : '';
  if (channelId.startsWith('UC')) {
    try {
      final profile = await ytMusicClient.music
          .getArtistProfile(channelId)
          .timeout(const Duration(seconds: 5));
      for (final topSong in profile.topSongs.take(5)) {
        final layout = returnSongLayout(0, topSong.video);
        layout['_recoSourceWeight'] = 3.0;
        extraCandidates.add(layout);
      }
    } catch (_) {
      // Keep Home fast when artist lookup times out or fails.
    }
  }

  final ranked = await _getRecommendationsFromSeedSongs(
    seeds,
    extraCandidates: extraCandidates,
  );
  logger.log(
    '[RECO_HOME] recommended seeds=${seeds.map((s) => s['ytid']).toList()} '
    'picked=${ranked.length} top=[${_summarizeTracks(ranked)}]',
  );
  return ranked;
}

const List<String> _recommendedFallbackQueries = [
  'hindi punjabi haryanvi sad slowed reverb hits',
  'latest bollywood romantic sad hindi songs',
  'punjabi trending hits songs',
  'arijit singh atif aslam hindi hits',
  'hindi lofi slowed reverb songs',
];

/// Fetches the next deduplicated batch of recommended songs for infinite scroll.
Future<Map<String, dynamic>> getMoreRecommendedSongs({
  required Set<String> excludeYtIds,
  Set<String> usedSeedIds = const {},
  List<dynamic> currentRecommendations = const [],
  dynamic searchCursor,
  int queryIndex = 0,
  int limit = 15,
}) async {
  try {
    final excluded = <String>{...excludeYtIds};
    final addedSongs = <Map<String, dynamic>>[];
    final nextUsedSeeds = <String>{...usedSeedIds};
    final effectiveExcludeSeeds = <String>{
      ...usedSeedIds,
      ..._lastRecommendedSeedIds,
    };

    final topListened = getTopListenedSongs(limit: 12);
    final recentMaps = userRecentlyPlayed.value.whereType<Map>().toList();
    final likedMaps = userLikedSongsList.value.whereType<Map>().toList();
    final loadedMaps = currentRecommendations.whereType<Map>().toList();

    var seeds = RecommendationEngine.selectSeeds(
      recentlyPlayed: [...topListened, ...recentMaps, ...loadedMaps],
      likedSongs: likedMaps,
      taste: tasteProfileService,
      count: 3,
      excludeYtIds: effectiveExcludeSeeds,
    );
    if (seeds.isEmpty && loadedMaps.isNotEmpty) {
      seeds = RecommendationEngine.selectSeeds(
        recentlyPlayed: loadedMaps,
        likedSongs: const [],
        taste: tasteProfileService,
        count: 3,
        excludeYtIds: usedSeedIds,
      );
    }

    for (final s in seeds) {
      final id = s['ytid']?.toString().trim() ?? '';
      if (id.isNotEmpty) nextUsedSeeds.add(id);
    }

    if (seeds.isNotEmpty) {
      final radioRanked = await _getRecommendationsFromSeedSongs(
        seeds,
        excludeYtIds: excluded,
        limit: limit,
      );
      for (final song in radioRanked) {
        final id = song['ytid']?.toString().trim() ?? '';
        if (id.isNotEmpty && excluded.add(id)) {
          addedSongs.add(song);
        }
      }
    }

    var nextCursor = searchCursor;
    var nextQueryIndex = queryIndex;
    final signals = _recommendationSignals();
    final dynamicQueries = <String>[
      ...signals.keywords.take(3).map((k) => '$k songs'),
      ..._recommendedFallbackQueries,
    ];
    final maxQueryCycles = dynamicQueries.length;

    if (addedSongs.length < limit &&
        (nextCursor != null || nextQueryIndex < maxQueryCycles)) {
      final pageResult = nextCursor != null
          ? await fetchNextSongsList(nextCursor)
          : await fetchSongsListWithPagination(dynamicQueries[nextQueryIndex++]);

      nextCursor = pageResult['nextPage'];
      final rawPageSongs = pageResult['songs'] as List<dynamic>? ?? const [];
      for (final raw in rawPageSongs) {
        if (addedSongs.length >= limit) break;
        if (raw is! Map) continue;
        final song = Map<String, dynamic>.from(raw);
        final id = song['ytid']?.toString().trim() ?? '';
        if (id.isEmpty || excluded.contains(id)) continue;
        if (!RecommendationEngine.isCleanMusicCandidate(song)) continue;
        if (!RecommendationEngine.isPreferredPersonalTaste(song)) continue;
        if (excluded.add(id)) {
          addedSongs.add(song);
        }
      }
    }

    final hasMore =
        addedSongs.isNotEmpty ||
        nextCursor != null ||
        nextQueryIndex < maxQueryCycles;

    return {
      'songs': addedSongs,
      'nextSearchCursor': nextCursor,
      'nextQueryIndex': nextQueryIndex,
      'usedSeedIds': nextUsedSeeds,
      'hasMore': hasMore,
    };
  } catch (e, stackTrace) {
    logger.log(
      'Error in getMoreRecommendedSongs',
      error: e,
      stackTrace: stackTrace,
    );
    return {
      'songs': const <Map<String, dynamic>>[],
      'nextSearchCursor': searchCursor,
      'nextQueryIndex': queryIndex,
      'usedSeedIds': usedSeedIds,
      'hasMore': false,
    };
  }
}

/// Expands seed songs into related audio tracks and ranks them with diversity.
Future<List<Map<String, dynamic>>> _getRecommendationsFromSeedSongs(
  List seedSongs, {
  Set<String> excludeYtIds = const {},
  List<Map<String, dynamic>> extraCandidates = const [],
  int limit = 15,
}) async {
  final seeds = seedSongs
      .whereType<Map>()
      .where((song) => (song['ytid']?.toString() ?? '').isNotEmpty)
      .toList();
  if (seeds.isEmpty && extraCandidates.isEmpty) return [];

  final poolById = <String, Map<String, dynamic>>{};
  final seedIds = <String>{
    for (final seed in seeds) seed['ytid'].toString().trim(),
  };

  final futures = seeds.asMap().entries.map((entry) async {
    final seedIndex = entry.key;
    final songData = entry.value;
    final seedYtid = songData['ytid'].toString().trim();
    final fetched = await _fetchRelatedRadioOrFallback(seedYtid, limit: 18);
    final recencyWeight = 1.0 - (seedIndex / max(1, seeds.length));
    for (var i = 0; i < fetched.candidates.length; i++) {
      final candidate = fetched.candidates[i];
      final id = candidate['ytid']?.toString() ?? '';
      if (id.isEmpty) continue;
      final positionWeight = 1.0 - (i / max(1, fetched.candidates.length));
      final boost = 4.0 * positionWeight * (0.4 + 0.6 * recencyWeight);
      final existing = poolById[id];
      if (existing != null) {
        existing['_recoSourceWeight'] =
            ((existing['_recoSourceWeight'] as num?)?.toDouble() ?? 0.0) +
            boost;
      } else {
        poolById[id] = Map<String, dynamic>.from(candidate)
          ..['_recoSourceWeight'] = boost;
      }
    }
  }).toList();

  await Future.wait(futures);

  for (final extra in extraCandidates) {
    final id = extra['ytid']?.toString() ?? '';
    if (id.isEmpty) continue;
    final existing = poolById[id];
    final extraBoost = (extra['_recoSourceWeight'] as num?)?.toDouble() ?? 1.5;
    if (existing != null) {
      existing['_recoSourceWeight'] =
          ((existing['_recoSourceWeight'] as num?)?.toDouble() ?? 0.0) +
          extraBoost;
    } else {
      poolById[id] = Map<String, dynamic>.from(extra);
    }
  }

  final signals = _recommendationSignals();
  return RecommendationEngine.rankCandidates(
    candidates: poolById.values.toList(),
    taste: tasteProfileService,
    excludeYtIds: {...excludeYtIds, ...seedIds},
    likedYtIds: signals.likedYtIds,
    likedArtistKeys: signals.likedArtistKeys,
    preferredKeywords: signals.keywords,
    limit: limit,
  );
}

/// Number of playlist tracks used to seed recommendations while keeping network cost bounded.
const _playlistRecommendationSeedCount = 5;

/// In-memory recommendations cache keyed by playlist ytid and cleared on app restart.
final Map<String, List> _playlistRecommendationsCache = {};

/// Gets playlist-seeded recommendations, reusing cached results and returning an empty list on failure.
Future<List> getRecommendedSongsForPlaylist(
  String playlistId,
  List playlistSongs,
) async {
  try {
    final existingIds = playlistSongs
        .whereType<Map>()
        .map((song) => song['ytid']?.toString())
        .toSet();

    final cached = _playlistRecommendationsCache[playlistId];
    if (cached != null) {
      final stillFresh = cached
          .where((song) => !existingIds.contains(song['ytid']?.toString()))
          .toList();
      if (stillFresh.isNotEmpty) return stillFresh;
    }

    final seeds = _sampleSeedSongs(
      playlistSongs,
      _playlistRecommendationSeedCount,
    );
    final recommendations = await _getRecommendationsFromSeedSongs(seeds);
    final filtered = recommendations
        .where((song) => !existingIds.contains(song['ytid']?.toString()))
        .toList();

    _playlistRecommendationsCache[playlistId] = filtered;
    return filtered;
  } catch (e, stackTrace) {
    logger.log(
      'Error in getRecommendedSongsForPlaylist',
      error: e,
      stackTrace: stackTrace,
    );
    return [];
  }
}

/// Uniformly samples up to [count] valid songs in one pass without copying or shuffling the playlist.
List<Map> _sampleSeedSongs(List songs, int count) {
  final random = Random();
  final reservoir = <Map>[];
  var seen = 0;

  for (final song in songs) {
    if (song is! Map || (song['ytid']?.toString() ?? '').isEmpty) continue;
    seen++;
    if (reservoir.length < count) {
      reservoir.add(song);
    } else {
      final slot = random.nextInt(seen);
      if (slot < count) reservoir[slot] = song;
    }
  }

  return reservoir;
}

Future<List> _getRecommendationsFromMixedSources() async {
  final playlistSongs = <Map>[
    ...userLikedSongsList.value
        .whereType<Map>()
        .where(RecommendationEngine.isPreferredPersonalTaste),
    ...userRecentlyPlayed.value
        .whereType<Map>()
        .where(RecommendationEngine.isPreferredPersonalTaste),
  ];

  if (globalSongs.isEmpty) {
    // Curated Bollywood / Hindi hits playlist instead of Top 50 Global.
    const playlistId = 'PLcRN7uK9CFpOKBhg_KjRVIFjYNvnMMdRC';
    globalSongs = await getSongsFromPlaylist(playlistId);
  }
  playlistSongs.addAll(
    globalSongs
        .whereType<Map>()
        .where(RecommendationEngine.isPreferredPersonalTaste)
        .take(15),
  );

  if (userCustomPlaylists.value.isNotEmpty) {
    for (final userPlaylist in userCustomPlaylists.value) {
      final rawList = userPlaylist['list'];
      if (rawList is! List) continue;
      final _list = rawList
          .whereType<Map>()
          .where(RecommendationEngine.isPreferredPersonalTaste)
          .toList()
        ..shuffle();
      playlistSongs.addAll(_list.take(5));
    }
  }

  if (playlistSongs.length < 6) {
    try {
      final fallbackResults = await ytClient.search
          .search('hindi punjabi haryanvi sad slowed reverb hits')
          .timeout(const Duration(seconds: 6));
      for (final video in fallbackResults.take(15)) {
        final song = returnSongLayout(0, video);
        if (RecommendationEngine.isPreferredPersonalTaste(song)) {
          playlistSongs.add(song);
        }
      }
    } catch (_) {}
  }

  playlistSongs.shuffle();
  final signals = _recommendationSignals();
  final ranked = RecommendationEngine.rankCandidates(
    candidates: playlistSongs,
    taste: tasteProfileService,
    likedYtIds: signals.likedYtIds,
    likedArtistKeys: signals.likedArtistKeys,
    preferredKeywords: signals.keywords,
    fromRadio: false,
    limit: 15,
  );
  return ranked.isNotEmpty ? ranked : _deduplicateAndShuffle(playlistSongs);
}

List _deduplicateAndShuffle(List playlistSongs) {
  final seenYtIds = <String>{};
  final uniqueSongs = <Map>[];

  playlistSongs.shuffle();

  for (final song in playlistSongs) {
    if (song['ytid'] != null && seenYtIds.add(song['ytid'])) {
      uniqueSongs.add(song);
      // Early exit when we have enough songs
      if (uniqueSongs.length >= 15) break;
    }
  }

  return uniqueSongs;
}

Future<void> updateSongLikeStatus(
  dynamic songId,
  bool add, {
  Map? songData,
}) async {
  try {
    final normalizedSongId = songId?.toString().trim() ?? '';
    if (normalizedSongId.isEmpty) return;

    final updateToken = ++_songLikeUpdateToken;
    _latestSongLikeUpdateTokens[normalizedSongId] = updateToken;

    final songToAdd = add
        ? await _resolveSongForLikedStatus(normalizedSongId, songData)
        : null;

    if (_latestSongLikeUpdateTokens[normalizedSongId] != updateToken) {
      return;
    }

    final updatedLikedSongs = _deduplicateLikedSongs(userLikedSongsList.value);

    if (add) {
      if (songToAdd != null &&
          !updatedLikedSongs.any(
            (song) => song['ytid']?.toString() == normalizedSongId,
          )) {
        updatedLikedSongs.insert(0, songToAdd);
      }
    } else {
      updatedLikedSongs.removeWhere(
        (song) => song['ytid']?.toString() == normalizedSongId,
      );
    }

    if (_likedSongIdsAreEqual(userLikedSongsList.value, updatedLikedSongs))
      return;

    final songForTaste =
        songToAdd ??
        (songData?['ytid']?.toString() == normalizedSongId
            ? Map<String, dynamic>.from(songData!)
            : _findSongById(userLikedSongsList.value, normalizedSongId)) ??
        <String, dynamic>{'ytid': normalizedSongId};

    userLikedSongsList.value = updatedLikedSongs;
    tasteProfileService.recordLikeChange(songForTaste, add);
    unawaited(
      addOrUpdateData<List>('user', 'likedSongs', userLikedSongsList.value),
    );
    if (add &&
        songToAdd != null &&
        autoDownloadLikedSongs.value &&
        !offlineMode.value) {
      unawaited(makeSongOffline(songToAdd));
    }
  } catch (e, stackTrace) {
    logger.log(
      'Error updating song like status',
      error: e,
      stackTrace: stackTrace,
    );
  }
}

Future<Map?> _resolveSongForLikedStatus(String songId, Map? songData) async {
  if (songData?['ytid']?.toString() == songId) {
    return Map<String, dynamic>.from(songData!);
  }

  final cachedSong = _findSongById(userLikedSongsList.value, songId);
  if (cachedSong != null) return Map<String, dynamic>.from(cachedSong);

  return getSongDetails(userLikedSongsList.value.length, songId);
}

Map? _findSongById(Iterable<dynamic> songs, String songId) {
  for (final song in songs) {
    if (song is Map && song['ytid']?.toString() == songId) return song;
  }

  return null;
}

List _deduplicateLikedSongs(Iterable<dynamic> likedSongs) {
  final seenSongIds = <String>{};
  final deduplicatedSongs = [];

  for (final song in likedSongs) {
    if (song is! Map) {
      deduplicatedSongs.add(song);
      continue;
    }

    final songId = song['ytid']?.toString();
    if (songId == null || songId.isEmpty) {
      deduplicatedSongs.add(song);
      continue;
    }

    if (seenSongIds.add(songId)) {
      deduplicatedSongs.add(song);
    }
  }

  return deduplicatedSongs;
}

bool _likedSongIdsAreEqual(List previous, List updated) {
  if (previous.length != updated.length) return false;

  for (var i = 0; i < previous.length; i++) {
    final previousSong = previous[i];
    final updatedSong = updated[i];
    if (previousSong is! Map || updatedSong is! Map) {
      if (previousSong != updatedSong) return false;
      continue;
    }

    if (previousSong['ytid']?.toString() != updatedSong['ytid']?.toString()) {
      return false;
    }
  }

  return true;
}

Future<void> renameSongInLikedSongs(
  dynamic songId,
  String newTitle,
  String newArtist,
) async {
  try {
    final songIndex = userLikedSongsList.value.indexWhere(
      (song) => song['ytid'] == songId,
    );

    if (songIndex != -1) {
      final updatedList = List.from(userLikedSongsList.value);
      updatedList[songIndex] = Map.from(updatedList[songIndex] as Map)
        ..['title'] = newTitle
        ..['artist'] = newArtist;
      userLikedSongsList.value = updatedList;

      unawaited(
        addOrUpdateData<List>('user', 'likedSongs', userLikedSongsList.value),
      );
    }
  } catch (e, stackTrace) {
    logger.log(
      'Error renaming song in liked songs',
      error: e,
      stackTrace: stackTrace,
    );
    rethrow;
  }
}

bool isSongAlreadyLiked(songIdToCheck) {
  final songId = songIdToCheck?.toString();
  return songId != null && _cachedLikedSongIds.contains(songId);
}

bool isPlaylistAlreadyLiked(playlistIdToCheck) {
  final playlistId = playlistIdToCheck?.toString();
  if (playlistId == null || playlistId.isEmpty) return false;
  return userLikedPlaylists.value.any(
    (playlist) => playlist['ytid']?.toString() == playlistId,
  );
}

bool isRadioStationLiked(String radioStationId) {
  return userLikedRadioStations.value.contains(radioStationId);
}

Future<void> addRadioStationToLiked(String radioStationId) async {
  if (!userLikedRadioStations.value.contains(radioStationId)) {
    final updatedList = List<String>.from(userLikedRadioStations.value)
      ..add(radioStationId);
    userLikedRadioStations.value = updatedList;
    await addOrUpdateData<List<String>>(
      'user',
      'likedRadioStations',
      updatedList,
    );
  }
}

Future<void> removeRadioStationFromLiked(String radioStationId) async {
  if (userLikedRadioStations.value.contains(radioStationId)) {
    final updatedList = List<String>.from(userLikedRadioStations.value)
      ..remove(radioStationId);
    userLikedRadioStations.value = updatedList;
    unawaited(
      addOrUpdateData<List<String>>('user', 'likedRadioStations', updatedList),
    );
  }
}

bool isSongAlreadyOffline(songIdToCheck) {
  final songId = songIdToCheck?.toString();
  return songId != null && _cachedOfflineSongIds.contains(songId);
}

bool isPlaylistFullyOffline(List songs) {
  if (songs.isEmpty) return false;
  final offlineIds = userOfflineSongs.value.map((s) => s['ytid']).toSet();
  return songs.every((s) => offlineIds.contains(s['ytid']));
}

Map<String, dynamic> getOfflineSongByYtid(String ytid) {
  try {
    final song = userOfflineSongs.value.firstWhere(
      (s) => s['ytid'] == ytid,
      orElse: () => <String, dynamic>{},
    );
    return Map<String, dynamic>.from(song);
  } catch (_) {
    return <String, dynamic>{};
  }
}

const int _searchSuggestionsCacheMaxEntries = 64;
const Duration _searchSuggestionsCacheTtl = Duration(minutes: 3);
final Map<String, ({List<String> suggestions, DateTime cachedAt})>
_searchSuggestionsCache = {};

@visibleForTesting
void clearSearchSuggestionsCache() => _searchSuggestionsCache.clear();

Future<List<String>> getSearchSuggestions(
  String query, {
  @visibleForTesting
  Future<List<String>> Function(String query)? fetchPrimary,
  @visibleForTesting
  Future<List<String>> Function(String query)? fetchFallback,
  @visibleForTesting DateTime Function()? clock,
}) async {
  final trimmed = query.trim();
  if (trimmed.length < 2) return const [];

  final now = (clock ?? DateTime.now)();
  final cacheKey = trimmed.toLowerCase();
  final cached = _searchSuggestionsCache.remove(cacheKey);
  if (cached != null &&
      now.difference(cached.cachedAt) < _searchSuggestionsCacheTtl) {
    _searchSuggestionsCache[cacheKey] = cached;
    return List<String>.from(cached.suggestions);
  }

  var rawSuggestions = const <String>[];
  try {
    rawSuggestions = await (fetchPrimary != null
        ? fetchPrimary(trimmed)
        : ytMusicClient.music.getSearchSuggestions(trimmed));
  } catch (_) {
    rawSuggestions = const [];
  }

  var suggestions = rawSuggestions
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList();

  if (suggestions.isEmpty) {
    try {
      final fallbackRaw = await (fetchFallback != null
              ? fetchFallback(trimmed)
              : ytClient.search.getQuerySuggestions(trimmed))
          .timeout(const Duration(seconds: 2));
      suggestions = fallbackRaw
          .map((item) => item.trim())
          .where((item) => item.isNotEmpty)
          .toList();
    } catch (_) {
      suggestions = const [];
    }
  }

  if (suggestions.isNotEmpty) {
    if (_searchSuggestionsCache.length >= _searchSuggestionsCacheMaxEntries) {
      _searchSuggestionsCache.remove(_searchSuggestionsCache.keys.first);
    }
    _searchSuggestionsCache[cacheKey] = (
      suggestions: List<String>.unmodifiable(suggestions),
      cachedAt: now,
    );
  }

  return suggestions;
}

// Throws on network, HTTP and parsing failure instead of swallowing it, so
// callers that need to tell "confirmed no segments" apart from "failed to
// fetch" (e.g. the offline cache, which must not persist a false negative)
// can do so.
Future<List<Map<String, int>>> _fetchSkipSegments(String id) async {
  final res = await ProxyManager().getProxiedResponse(
    Uri(
      scheme: 'https',
      host: 'sponsor.ajay.app',
      path: '/api/skipSegments',
      queryParameters: {
        'videoID': id,
        'category': [
          'sponsor',
          'selfpromo',
          'interaction',
          'intro',
          'outro',
          'music_offtopic',
        ],
        'actionType': 'skip',
      },
    ),
  );
  // 404 is how the API answers "this video has no segments", so it is a real
  // empty result and safe to remember. Any other non-200 is a failure, and
  // throwing keeps it from being stored as a confirmed "no segments".
  if (res.statusCode == 404 || res.body == 'Not Found') return [];
  if (res.statusCode != 200) {
    throw HttpException('SponsorBlock responded ${res.statusCode} for $id');
  }

  final data = jsonDecode(res.body);
  final segments = data.map((obj) {
    return Map.castFrom<String, dynamic, String, int>({
      'start': obj['segment'].first.toInt(),
      'end': obj['segment'].last.toInt(),
    });
  }).toList();
  return List.castFrom<dynamic, Map<String, int>>(segments);
}

Future<List<Map<String, int>>> getSkipSegments(String id) async {
  try {
    return await _fetchSkipSegments(id);
  } catch (e, stackTrace) {
    logger.log('Error in getSkipSegments', error: e, stackTrace: stackTrace);
    return [];
  }
}

Future<List<Map<String, dynamic>>> getSimilarSong(
  String songYtId, {
  Set<String> excludeYtIds = const {},
  bool updateGlobal = true,
  Map? seedSong,
}) async {
  try {
    final fetched = await _fetchRelatedRadioOrFallback(songYtId);
    if (fetched.candidates.isEmpty) {
      logger.log('No related songs found for $songYtId');
      return const [];
    }

    final resolvedSeed = seedSong ??
        _findSongById(userRecentlyPlayed.value, songYtId) ??
        _findSongById(userLikedSongsList.value, songYtId);
    // Keep personal Indian taste filter active unless user explicitly played a Western seed.
    final enforcePersonalTaste = resolvedSeed == null ||
        RecommendationEngine.isPreferredPersonalTaste(resolvedSeed);

    final signals = _recommendationSignals();
    final ranked = RecommendationEngine.rankCandidates(
      candidates: fetched.candidates,
      taste: tasteProfileService,
      excludeYtIds: excludeYtIds,
      likedYtIds: signals.likedYtIds,
      likedArtistKeys: signals.likedArtistKeys,
      preferredKeywords: signals.keywords,
      seedYtid: songYtId,
      fromRadio: fetched.usedRadio,
      enforcePersonalTaste: enforcePersonalTaste,
    );

    if (updateGlobal && ranked.isNotEmpty) {
      nextRecommendedSongs = ranked;
    }
    logger.log(
      '[RECO_UPNEXT] seed=$songYtId raw=${fetched.candidates.length} '
      'picked=${ranked.length} top=[${_summarizeTracks(ranked)}]',
    );
    return ranked;
  } catch (e, stackTrace) {
    logger.log(
      'Error while fetching next similar song:',
      error: e,
      stackTrace: stackTrace,
    );
    return const [];
  }
}

/// In-memory cache of the audio stream picked for a song at the current
/// quality setting. The Hive cache only keeps the URL, so without this every
/// caller that needs the stream itself (bitrate, codec) would fetch the
/// manifest again right after playback already resolved it.
final Map<String, ({AudioOnlyStreamInfo stream, DateTime resolvedAt})>
_selectedAudioStreams = {};
final Map<String, Map<String, String>> _resolvedStreamHeaders = {};
final Map<String, Future<String?>> _inFlightStreamUrls = {};

const _maxSelectedAudioStreams = 50;

/// Returns the HTTP request headers matching the client that resolved [songId],
/// falling back to the primary client headers.
Map<String, String>? getResolvedStreamHeaders(String? songId) {
  if (songId != null && songId.isNotEmpty) {
    final resolved = _resolvedStreamHeaders[songId];
    if (resolved != null) return resolved;
  }
  return customClients.isEmpty ? null : clientRequestHeaders(customClients.first);
}

String _selectedAudioStreamKey(String songId) =>
    '${songId}_${audioQualitySetting.value}';

/// Returns the stream resolved earlier for a song, unless it is old enough
/// that its URL may have expired.
AudioOnlyStreamInfo? _getSelectedAudioStream(String songId) {
  final key = _selectedAudioStreamKey(songId);
  final entry = _selectedAudioStreams[key];
  if (entry == null) return null;

  if (DateTime.now().difference(entry.resolvedAt) > _cacheValidationDuration) {
    _selectedAudioStreams.remove(key);
    return null;
  }

  return entry.stream;
}

void _cacheSelectedAudioStream(String songId, AudioOnlyStreamInfo stream) {
  if (_selectedAudioStreams.length >= _maxSelectedAudioStreams) {
    _selectedAudioStreams.remove(_selectedAudioStreams.keys.first);
  }

  _selectedAudioStreams[_selectedAudioStreamKey(songId)] = (
    stream: stream,
    resolvedAt: DateTime.now(),
  );
}

/// Drops both cached forms of a song's stream, so the next request resolves
/// it again. Used when a cached URL turns out to be dead.
Future<void> invalidateSongStreamCache(String songId) async {
  _selectedAudioStreams.remove(_selectedAudioStreamKey(songId));
  _resolvedStreamHeaders.remove(songId);
  await deleteData('cache', 'song_${songId}_${audioQualitySetting.value}_url');
}

/// Fetches the best available audio stream for a song.
Future<AudioOnlyStreamInfo?> fetchBestAudioStream(String? songId) async {
  try {
    if (songId == null || songId.isEmpty) {
      logger.log('fetchBestAudioStream: songId is null or empty');
      return null;
    }

    final cachedStream = _getSelectedAudioStream(songId);
    if (cachedStream != null) return cachedStream;

    final manifest = await _fetchStreamManifest(songId);
    final audioStream = manifest?.audioOnly;
    if (audioStream == null || audioStream.isEmpty) {
      logger.log('fetchBestAudioStream: no audio streams for $songId');
      return null;
    }

    final selectedStream = selectAudioOnlyStreamForQuality(audioStream);
    if (selectedStream == null) {
      logger.log(
        'fetchBestAudioStream: no compatible audio streams for $songId',
      );
      return null;
    }

    _cacheSelectedAudioStream(songId, selectedStream);
    return selectedStream;
  } on TimeoutException catch (_) {
    logger.log('fetchBestAudioStream request timed out for $songId');
    return null;
  } catch (e, stackTrace) {
    logger.log(
      'Error while fetching best audio stream',
      error: e,
      stackTrace: stackTrace,
    );
    return null;
  }
}

/// Resolves a playable stream URL for a song (cached and deduplicated when possible).
Future<String?> fetchSongStreamUrl(String songId, bool isLive) {
  if (songId.isEmpty) {
    logger.log('fetchSongStreamUrl: songId is empty');
    return Future.value();
  }

  final flightKey = '${songId}_${isLive}_${audioQualitySetting.value}';
  final inFlight = _inFlightStreamUrls[flightKey];
  if (inFlight != null) {
    return inFlight;
  }

  final future = _fetchSongStreamUrlInternal(songId, isLive).whenComplete(() {
    _inFlightStreamUrls.remove(flightKey);
  });
  _inFlightStreamUrls[flightKey] = future;
  return future;
}

Future<String?> _fetchSongStreamUrlInternal(String songId, bool isLive) async {
  try {
    if (isLive) {
      final streamInfo = await ytClient.videos.streamsClient
          .getHttpLiveStreamUrl(VideoId(songId));
      return streamInfo;
    }

    const _cacheDuration = Duration(hours: 3);
    final cacheKey = 'song_${songId}_${audioQualitySetting.value}_url';

    // Try to get from cache
    final cachedUrl = await _getCachedSongUrl(cacheKey, _cacheDuration);
    if (cachedUrl != null) {
      return cachedUrl;
    }

    // Get fresh URL, reusing the stream already resolved for this song.
    final selectedStream = await fetchBestAudioStream(songId);
    if (selectedStream == null) {
      logger.log('fetchSongStreamUrl: no audio streams for $songId');
      return null;
    }

    final url = selectedStream.url.toString();

    unawaited(addOrUpdateData<String>('cache', cacheKey, url));

    return url;
  } on TimeoutException catch (_) {
    logger.log('fetchSongStreamUrl request timed out for $songId');
    return null;
  } catch (e, stackTrace) {
    logger.log(
      'Error in fetchSongStreamUrl for $songId:',
      error: e,
      stackTrace: stackTrace,
    );
    return null;
  }
}

Future<Map<String, dynamic>> getSongDetails(
  int songIndex,
  String songId,
) async {
  try {
    final song = await ytClient.videos.get(songId);
    return returnSongLayout(songIndex, song);
  } catch (e, stackTrace) {
    logger.log(
      'Error while getting song details',
      error: e,
      stackTrace: stackTrace,
    );
    rethrow;
  }
}

Future<String?> getSongLyrics(String? artist, String title) async {
  if (artist == null) return null;
  if (lastFetchedLyrics != '$artist - $title') {
    lyrics.value = null;
    var _lyrics = await LyricsManager().fetchLyrics(artist, title);
    if (_lyrics != null) {
      _lyrics = _lyrics.replaceAll(RegExp(r'\n{4}'), '\n\n');
      _lyrics = _lyrics.replaceAll(RegExp(r'\n{2}'), '\n');
      lyrics.value = _lyrics;
    } else {
      return null;
    }

    lastFetchedLyrics = '$artist - $title';
    return _lyrics;
  }

  return lyrics.value;
}

const String downloadNetworkBoth = 'both';
const String downloadNetworkWifiOnly = 'wifiOnly';
const String downloadNetworkMobileOnly = 'mobileOnly';

final Set<String> _activeOfflineDownloads = <String>{};

bool isConnectivityAllowedForPreference(
  String preference,
  List<ConnectivityResult> results,
) {
  final hasWifi =
      results.contains(ConnectivityResult.wifi) ||
      results.contains(ConnectivityResult.ethernet);
  final hasMobile = results.contains(ConnectivityResult.mobile);

  return switch (preference) {
    downloadNetworkWifiOnly => hasWifi,
    downloadNetworkMobileOnly => hasMobile && !hasWifi,
    _ => !results.contains(ConnectivityResult.none) || hasWifi || hasMobile,
  };
}

String? downloadNetworkBlockedMessage(String preference) {
  return switch (preference) {
    downloadNetworkWifiOnly => 'Downloads are set to Wi-Fi only',
    downloadNetworkMobileOnly => 'Downloads are set to Mobile Data only',
    _ => null,
  };
}

/// Checks if offline downloads are allowed by [downloadNetworkPreference].
Future<bool> isDownloadAllowedOnCurrentNetwork({
  Future<List<ConnectivityResult>> Function()? checkConnectivity,
  String? preferenceOverride,
}) async {
  final pref = preferenceOverride ?? downloadNetworkPreference.value;
  if (pref == downloadNetworkBoth) return true;
  try {
    final results = checkConnectivity != null
        ? await checkConnectivity()
        : await Connectivity().checkConnectivity();
    return isConnectivityAllowedForPreference(pref, results);
  } catch (e, stackTrace) {
    logger.log('Connectivity check error', error: e, stackTrace: stackTrace);
    return true;
  }
}

/// Checks download network rules and shows an explanatory toast when blocked.
Future<bool> ensureDownloadAllowedForUi(BuildContext context) async {
  if (await isDownloadAllowedOnCurrentNetwork()) return true;
  if (context.mounted) {
    final msg = downloadNetworkBlockedMessage(downloadNetworkPreference.value);
    if (msg != null) {
      showToast(context, msg);
    }
  }
  return false;
}

Future<bool> makeSongOffline(dynamic song) async {
  String? acquiredYtid;
  try {
    final String? ytid = song['ytid'];

    if (ytid == null || ytid.isEmpty) {
      logger.log('makeSongOffline: song["ytid"] is null or empty');
      return false;
    }

    if (isSongAlreadyOffline(ytid)) {
      final existingPath = FilePaths.getAudioPath(ytid);
      if (await File(existingPath).exists()) {
        unawaited(cacheSponsorBlockSegments(ytid));
        return true;
      }
    }

    if (!await isDownloadAllowedOnCurrentNetwork()) {
      logger.log(
        'makeSongOffline: blocked by network preference (${downloadNetworkPreference.value})',
      );
      return false;
    }

    if (!_activeOfflineDownloads.add(ytid)) {
      logger.log('makeSongOffline: download already in progress for $ytid');
      return false;
    }
    acquiredYtid = ytid;

    final offlineSong = Map<String, dynamic>.from(song as Map);

    final audioPath = FilePaths.getAudioPath(ytid);
    final audioFile = File(audioPath);
    final artworkPath = FilePaths.getArtworkPath(ytid);

    await audioFile.parent.create(recursive: true);

    int? audioBitrateKbps;
    String? audioCodec;
    IOSink? fileStream;
    try {
      final audioManifest = await fetchBestAudioStream(ytid);
      if (audioManifest == null) {
        logger.log('makeSongOffline: audioManifest is null for $ytid');
        return false;
      }
      audioBitrateKbps = audioManifest.bitrate.kiloBitsPerSecond.round();
      audioCodec = audioManifest.audioCodec;

      final stream = ytClient.videos.streamsClient.get(audioManifest);
      fileStream = audioFile.openWrite();
      await stream.pipe(fileStream);
      await fileStream.flush();
      await fileStream.close();
      fileStream = null;
    } catch (e, stackTrace) {
      logger.log(
        'Error downloading audio file',
        error: e,
        stackTrace: stackTrace,
      );
      try {
        await fileStream?.close();
      } catch (_) {}
      if (await audioFile.exists()) {
        await audioFile.delete();
      }
      return false;
    }

    try {
      if (offlineSong['highResImage'] != null &&
          offlineSong['highResImage'].toString().isNotEmpty) {
        final _artworkFile = await _downloadAndSaveArtworkFile(
          offlineSong['highResImage'],
          artworkPath,
        );

        if (_artworkFile != null && await _artworkFile.exists()) {
          offlineSong['artworkPath'] = artworkPath;
        } else {
          logger.log(
            'Artwork download failed or file does not exist for $ytid',
          );
          offlineSong['artworkPath'] = null;
        }
      }
    } catch (e, stackTrace) {
      logger.log('Error downloading artwork', error: e, stackTrace: stackTrace);
      offlineSong['artworkPath'] = null;
    }

    offlineSong['audioPath'] = audioFile.path;
    offlineSong['audioBitrateKbps'] = audioBitrateKbps;
    offlineSong['audioCodec'] = audioCodec;
    offlineSong['dateAdded'] = DateTime.now().millisecondsSinceEpoch;

    try {
      final existingIndex = userOfflineSongs.value.indexWhere(
        (s) => s['ytid'] == ytid,
      );

      final updatedOfflineSongs = List.from(userOfflineSongs.value);
      if (existingIndex != -1) {
        updatedOfflineSongs[existingIndex] = offlineSong;
      } else {
        updatedOfflineSongs.add(offlineSong);
      }
      userOfflineSongs.value = updatedOfflineSongs;

      unawaited(
        addOrUpdateData<List>(
          'userNoBackup',
          'offlineSongs',
          userOfflineSongs.value,
        ),
      );

      unawaited(cacheSponsorBlockSegments(ytid));
    } catch (e, st) {
      logger.log(
        'Error updating global offline songs list',
        error: e,
        stackTrace: st,
      );
    }

    return true;
  } catch (e, stackTrace) {
    logger.log('Error making song offline', error: e, stackTrace: stackTrace);
    return false;
  } finally {
    if (acquiredYtid != null) {
      _activeOfflineDownloads.remove(acquiredYtid);
    }
  }
}

Future<bool> removeSongFromOffline(dynamic songId) async {
  try {
    final audioPath = FilePaths.getAudioPath(songId);
    final audioFile = File(audioPath);
    final artworkPath = FilePaths.getArtworkPath(songId);
    final artworkFile = File(artworkPath);

    try {
      if (await audioFile.exists()) await audioFile.delete(recursive: true);
    } catch (e, stackTrace) {
      logger.log('Error deleting audio file', error: e, stackTrace: stackTrace);
    }

    try {
      if (await artworkFile.exists()) await artworkFile.delete(recursive: true);
    } catch (e, stackTrace) {
      logger.log(
        'Error deleting artwork file',
        error: e,
        stackTrace: stackTrace,
      );
    }

    try {
      userOfflineSongs.value = List.from(userOfflineSongs.value)
        ..removeWhere((song) => song['ytid'] == songId);
      unawaited(
        addOrUpdateData<List>(
          'userNoBackup',
          'offlineSongs',
          userOfflineSongs.value,
        ),
      );
    } catch (e, st) {
      logger.log(
        'Error updating offline songs registry after removal',
        error: e,
        stackTrace: st,
      );
    }

    return true;
  } catch (e, stackTrace) {
    logger.log(
      'Error removing song from offline storage',
      error: e,
      stackTrace: stackTrace,
    );
    return false;
  }
}

const _sponsorCallSpacing = Duration(seconds: 1);
Future<void> _sponsorSerialChain = Future.value();

/// Runs SponsorBlock lookups one at a time, spaced out, so that a playlist
/// download finishing several songs at once does not fire them all together.
Future<T> _sponsorSerialCall<T>(Future<T> Function() action) {
  final result = _sponsorSerialChain.then((_) => action());
  _sponsorSerialChain = result
      .then((_) {}, onError: (_) {})
      .then((_) => Future<void>.delayed(_sponsorCallSpacing));
  return result;
}

/// Stores the SponsorBlock segments of a downloaded song next to the download
/// itself, so they last exactly as long as it does: they are not backed up,
/// they never expire, and removing the song removes them.
///
/// Looked up once per song: a stored result — including a confirmed empty one —
/// is never fetched again.
Future<void> cacheSponsorBlockSegments(String ytid) async {
  try {
    if (getOfflineSongByYtid(ytid)['sponsorSegments'] != null) return;

    // Two attempts, spaced out by the queue above; a failure stores nothing so
    // it is not mistaken for a confirmed "no segments", and is looked up again
    // the next time the song plays.
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final segments = await _sponsorSerialCall(
          () => _fetchSkipSegments(ytid),
        );
        await _storeSponsorBlockSegments(ytid, segments);
        return;
      } catch (_) {
        continue;
      }
    }
  } catch (e, stackTrace) {
    logger.log(
      'Error caching sponsor block for $ytid',
      error: e,
      stackTrace: stackTrace,
    );
  }
}

Future<void> _storeSponsorBlockSegments(
  String ytid,
  List<Map<String, int>> segments,
) async {
  final index = userOfflineSongs.value.indexWhere((s) => s['ytid'] == ytid);
  // The song was removed while the lookup was in flight.
  if (index == -1) return;

  final updatedOfflineSongs = List.from(userOfflineSongs.value);
  updatedOfflineSongs[index] = {
    ...Map<String, dynamic>.from(updatedOfflineSongs[index] as Map),
    'sponsorSegments': segments,
  };
  userOfflineSongs.value = updatedOfflineSongs;
  await addOrUpdateData<List>(
    'userNoBackup',
    'offlineSongs',
    userOfflineSongs.value,
  );
}

/// The stored segments of a downloaded song, or null when it has none stored
/// yet. An empty list means the song was looked up and has no segments.
List<Map<String, int>>? getCachedSponsorBlockSegments(String ytid) {
  final stored = getOfflineSongByYtid(ytid)['sponsorSegments'];
  if (stored is! List) return null;
  return [for (final segment in stored) Map<String, int>.from(segment as Map)];
}

Future<File?> _downloadAndSaveArtworkFile(String url, String filePath) async {
  try {
    final response = await ProxyManager().getProxiedResponse(Uri.parse(url));

    if (response.statusCode == 200) {
      final file = File(filePath);
      await file.parent.create(recursive: true);
      await file.writeAsBytes(response.bodyBytes);

      // Validate that the file was actually written
      if (await file.exists() && await file.length() > 0) {
        return file;
      } else {
        logger.log('Artwork file was not written properly: $filePath');
        return null;
      }
    } else {
      logger.log(
        'Failed to download file. Status code: ${response.statusCode}',
      );
    }
  } catch (e, stackTrace) {
    logger.log(
      'Error downloading and saving file',
      error: e,
      stackTrace: stackTrace,
    );
  }

  return null;
}

const recentlyPlayedSongsLimit = 100;

/// Updates the recently played list and listening count for [songId].
///
/// When [songFallback] is provided, its metadata is used to seed the history
/// entry if the song has never been played before. This avoids a network
/// request when registering offline songs whose metadata is already available
/// locally (e.g. from [userOfflineSongs]).
Future<void> updateRecentlyPlayed(dynamic songId, {Map? songFallback}) async {
  try {
    final now = DateTime.now();

    if (userRecentlyPlayed.value.isNotEmpty &&
        userRecentlyPlayed.value[0]['ytid'] == songId) {
      final updatedList = List.from(userRecentlyPlayed.value);
      final existing = Map.from(updatedList[0] as Map);
      existing['listeningCount'] = (existing['listeningCount'] ?? 0) + 1;
      existing['lastPlayed'] = now;
      updatedList[0] = existing;
      userRecentlyPlayed.value = updatedList;
      unawaited(
        addOrUpdateData<List>(
          'user',
          'recentlyPlayedSongs',
          userRecentlyPlayed.value,
        ),
      );
      return;
    }

    final existingIndex = userRecentlyPlayed.value.indexWhere(
      (song) => song['ytid'] == songId,
    );

    final updatedList = List.from(userRecentlyPlayed.value);

    if (existingIndex == -1 && updatedList.length >= recentlyPlayedSongsLimit) {
      updatedList.removeLast();
    }

    if (existingIndex != -1) {
      final song = Map.from(updatedList.removeAt(existingIndex) as Map);
      song['listeningCount'] = (song['listeningCount'] ?? 0) + 1;
      song['lastPlayed'] = now;
      updatedList.insert(0, song);
    } else {
      final dynamic fetchedSongDetails = songFallback != null
          ? Map<String, dynamic>.from(songFallback)
          : await getSongDetails(0, songId);

      if (fetchedSongDetails is! Map) {
        logger.log('Failed to update recently played: invalid song details');
        return;
      }

      final newSongDetails = Map<String, dynamic>.from(fetchedSongDetails);
      newSongDetails['ytid'] ??= songId;
      newSongDetails['listeningCount'] = 1;
      newSongDetails['lastPlayed'] = now;
      updatedList.insert(0, newSongDetails);
    }

    userRecentlyPlayed.value = updatedList;
    unawaited(
      addOrUpdateData<List>(
        'user',
        'recentlyPlayedSongs',
        userRecentlyPlayed.value,
      ),
    );
  } catch (e, stackTrace) {
    logger.log(
      'Error updating recently played',
      error: e,
      stackTrace: stackTrace,
    );
  }
}

Future<void> removeFromRecentlyPlayed(dynamic songId) async {
  if (userRecentlyPlayed.value.any((song) => song['ytid'] == songId)) {
    userRecentlyPlayed.value = List.from(userRecentlyPlayed.value)
      ..removeWhere((song) => song['ytid'] == songId);
    unawaited(
      addOrUpdateData<List>(
        'user',
        'recentlyPlayedSongs',
        userRecentlyPlayed.value,
      ),
    );
  }
}

// ===== UI compatibility layer =====
List<dynamic> nextRecommendedSongs = [];

Future<Map<String, dynamic>> fetchSongsListWithPagination(String searchQuery) async {
  try {
    final searchResults = await ytClient.search
        .search(searchQuery)
        .timeout(const Duration(seconds: 8));
    final songsList = searchResults
        .map((video) => returnSongLayout(0, video))
        .toList();
    return {
      'songs': songsList,
      'nextPage': searchResults,
    };
  } catch (e, stackTrace) {
    logger.log('Error in fetchSongsListWithPagination', error: e, stackTrace: stackTrace);
    return {'songs': [], 'nextPage': null};
  }
}

Future<Map<String, dynamic>> fetchNextSongsList(dynamic currentList) async {
  if (currentList == null) return {'songs': [], 'nextPage': null};
  try {
    if (currentList is VideoSearchList) {
      final nextPage = await currentList
          .nextPage()
          .timeout(const Duration(seconds: 8));
      if (nextPage == null) {
        return {'songs': [], 'nextPage': null};
      }
      final songsList = nextPage
          .map((video) => returnSongLayout(0, video))
          .toList();
      return {
        'songs': songsList,
        'nextPage': nextPage,
      };
    }
    return {'songs': [], 'nextPage': null};
  } catch (e, stackTrace) {
    logger.log('Error in fetchNextSongsList', error: e, stackTrace: stackTrace);
    return {'songs': [], 'nextPage': null};
  }
}

Future<List> getQuickPicks() async {
  if (_hasFreshRecommendationCache(_quickPicksCache, _quickPicksCacheTime)) {
    return _quickPicksCache;
  }
  if (_quickPicksInFlight != null) {
    return _quickPicksInFlight!;
  }

  final future = _fetchQuickPicks();
  _quickPicksInFlight = future;
  try {
    final result = await future;
    if (result.isNotEmpty) {
      _quickPicksCache = result;
      _quickPicksCacheTime = DateTime.now();
    }
    return result;
  } finally {
    if (identical(_quickPicksInFlight, future)) {
      _quickPicksInFlight = null;
    }
  }
}

Future<List> _fetchQuickPicks() async {
  try {
    final recommended = await getRecommendedSongs();
    final recommendedIds = _songIds(recommended);

    final topListened = getTopListenedSongs(limit: 12);
    final recentMaps = userRecentlyPlayed.value.whereType<Map>().toList();
    final likedMaps = userLikedSongsList.value.whereType<Map>().toList();
    var seeds = RecommendationEngine.selectSeeds(
      recentlyPlayed: [...topListened, ...recentMaps],
      likedSongs: likedMaps,
      taste: tasteProfileService,
      count: 2,
      excludeYtIds: {...recommendedIds, ..._lastRecommendedSeedIds},
    );
    if (seeds.isEmpty) {
      seeds = RecommendationEngine.selectSeeds(
        recentlyPlayed: [...topListened, ...recentMaps],
        likedSongs: likedMaps,
        taste: tasteProfileService,
        count: 2,
        excludeYtIds: recommendedIds,
      );
    }

    if (seeds.isEmpty) {
      return await _getRecommendationsFromMixedSources();
    }

    final ranked = await _getRecommendationsFromSeedSongs(
      seeds,
      excludeYtIds: recommendedIds,
      extraCandidates: topListened
          .where((s) {
            final id = s['ytid']?.toString() ?? '';
            return id.isNotEmpty &&
                !recommendedIds.contains(id) &&
                RecommendationEngine.isPreferredPersonalTaste(s);
          })
          .take(6)
          .map(
            (s) => Map<String, dynamic>.from(s)..['_recoSourceWeight'] = 2.0,
          )
          .toList(),
    );

    if (ranked.isNotEmpty) {
      logger.log(
        '[RECO_HOME] quickPicks seeds=${seeds.map((s) => s['ytid']).toList()} '
        'excluded=${recommendedIds.length} picked=${ranked.length} '
        'top=[${_summarizeTracks(ranked)}]',
      );
      return ranked;
    }
    return recommended;
  } catch (e, stackTrace) {
    logger.log('Error in getQuickPicks', error: e, stackTrace: stackTrace);
    return _quickPicksCache.isNotEmpty ? _quickPicksCache : [];
  }
}

List getSpeedDial() {
  try {
    if (userRecentlyPlayed.value.isEmpty) return [];
    final sorted = List.from(userRecentlyPlayed.value)
      ..sort((a, b) {
        final countA = (a['listeningCount'] ?? 0) as int;
        final countB = (b['listeningCount'] ?? 0) as int;
        return countB.compareTo(countA);
      });
    return sorted.take(10).toList();
  } catch (e, stackTrace) {
    logger.log('Error in getSpeedDial', error: e, stackTrace: stackTrace);
    return [];
  }
}

/// Returns trending songs (uses YouTube recommendations as trending source).
List _trendingCache = [];
DateTime? _trendingCacheTime;

Future<List> getTrendingSongs() async {
  try {
    // Return cached result if less than 30 minutes old
    if (_trendingCache.isNotEmpty &&
        _trendingCacheTime != null &&
        DateTime.now().difference(_trendingCacheTime!).inMinutes < 30) {
      return _trendingCache;
    }
    final results = await ytClient.search
        .search('hindi punjabi haryanvi trending songs')
        .timeout(const Duration(seconds: 8));
    final allSongs = results.map((video) => returnSongLayout(0, video)).toList();
    final songs = _filterSongsByTaste(allSongs);
    if (songs.isNotEmpty) {
      _trendingCache = songs;
      _trendingCacheTime = DateTime.now();
    }
    return songs;
  } catch (e, stackTrace) {
    logger.log('Error in getTrendingSongs', error: e, stackTrace: stackTrace);
    if (_trendingCache.isNotEmpty) return _trendingCache;
    return [];
  }
}

// ===== Popular Albums, Radio & Artists (YouTube API) =====

List _popularAlbumsCache = [];
DateTime? _popularAlbumsCacheTime;

Future<List> getPopularAlbumsAndSingles() async {
  try {
    if (_popularAlbumsCache.isNotEmpty &&
        _popularAlbumsCacheTime != null &&
        DateTime.now().difference(_popularAlbumsCacheTime!).inMinutes < 30) {
      return _popularAlbumsCache;
    }

    final albums = <Map<String, dynamic>>[];

    try {
      final searchResults = await ytClient.search.searchContent(
        'bollywood hit album playlist',
        filter: TypeFilters.playlist,
      );

      for (final item in searchResults) {
        if (item is SearchPlaylist) {
          final thumb = item.thumbnails.isNotEmpty
              ? item.thumbnails.first.url.toString()
              : '';
          final albumItem = <String, dynamic>{
            'ytid': item.id.toString(),
            'title': item.title.replaceAll(RegExp('playlist|full album|audio jukebox', caseSensitive: false), '').trim(),
            'rawTitle': item.title,
            'image': thumb,
            'subtitle': 'Album',
            'isAlbum': true,
          };
          if (RecommendationEngine.isPreferredPersonalTaste(albumItem, strict: false)) {
            albums.add(albumItem);
          }
        }
        if (albums.length >= 12) break;
      }
    } catch (_) {}

    if (albums.length < 5) {
      final results = await ytClient.search.search('popular hindi punjabi hit album songs');
      for (final video in results.take(16)) {
        final song = returnSongLayout(0, video);
        if (!RecommendationEngine.isPreferredPersonalTaste(song)) {
          continue;
        }
        albums.add({
          ...song,
          'subtitle': 'Single',
          'isAlbum': false,
        });
        if (albums.length >= 12) break;
      }
    }

    if (albums.isNotEmpty) {
      _popularAlbumsCache = albums;
      _popularAlbumsCacheTime = DateTime.now();
    }
    return albums;
  } catch (e, stackTrace) {
    logger.log('Error in getPopularAlbumsAndSingles', error: e, stackTrace: stackTrace);
    if (_popularAlbumsCache.isNotEmpty) return _popularAlbumsCache;
    return [];
  }
}

const List<String> _radioSearchQueries = [
  'hindi artist radio mix playlist',
  'punjabi hits radio mix playlist',
  'arijit singh radio mix playlist',
  'bollywood sad songs radio playlist',
  'haryanvi hits radio mix playlist',
  'hindi lofi slowed reverb mix playlist',
];

List _popularRadioCache = [];
DateTime? _popularRadioCacheTime;
SearchList? _popularRadioSearchCursor;
int _popularRadioQueryIndex = 1;

List<Map<String, dynamic>> _extractRadioItemsFromSearchResults(
  Iterable<dynamic> searchResults,
  Set<String> seenIds, {
  int limit = 12,
}) {
  final items = <Map<String, dynamic>>[];
  for (final item in searchResults) {
    if (item is SearchPlaylist) {
      final ytid = item.id.toString().trim();
      if (ytid.isEmpty || seenIds.contains(ytid)) continue;
      final thumb = item.thumbnails.isNotEmpty
          ? item.thumbnails.first.url.toString()
          : '';
      final cleanTitle = item.title
          .replaceAll(
            RegExp(
              'playlist|full album|songs?|jukebox|audio|official',
              caseSensitive: false,
            ),
            '',
          )
          .trim();
      final radioItem = <String, dynamic>{
        'ytid': ytid,
        'title': cleanTitle.isNotEmpty ? cleanTitle : item.title,
        'rawTitle': item.title,
        'image': thumb,
        'subtitle': 'Popular Radio',
        'isRadio': true,
      };
      if (RecommendationEngine.isPreferredPersonalTaste(
        radioItem,
        strict: false,
      )) {
        seenIds.add(ytid);
        items.add(radioItem);
      }
    }
    if (items.length >= limit) break;
  }
  return items;
}

Future<List> getPopularRadioStations({bool forceRefresh = false}) async {
  try {
    if (!forceRefresh &&
        _popularRadioCache.isNotEmpty &&
        _popularRadioCacheTime != null &&
        DateTime.now().difference(_popularRadioCacheTime!).inMinutes < 30) {
      return _popularRadioCache;
    }

    final seenIds = <String>{};
    final radioItems = <Map<String, dynamic>>[];
    _popularRadioSearchCursor = null;
    _popularRadioQueryIndex = 1;

    try {
      final searchResults = await ytClient.search
          .searchContent(
            _radioSearchQueries.first,
            filter: TypeFilters.playlist,
          )
          .timeout(const Duration(seconds: 8));
      _popularRadioSearchCursor = searchResults;
      radioItems.addAll(
        _extractRadioItemsFromSearchResults(searchResults, seenIds, limit: 12),
      );
    } catch (_) {}

    if (radioItems.length < 4) {
      final popularArtists = [
        {'name': 'Arijit Singh', 'sub': 'Arijit Singh, Pritam, Atif Aslam...'},
        {
          'name': 'Sidhu Moose Wala',
          'sub': 'Sidhu Moose Wala, Karan Aujla, AP Dhillon...',
        },
        {
          'name': 'Diljit Dosanjh',
          'sub': 'Diljit Dosanjh, Badshah, Yo Yo Honey Singh...',
        },
        {
          'name': 'Shreya Ghoshal',
          'sub': 'Shreya Ghoshal, Sunidhi Chauhan, Neha Kakkar...',
        },
        {'name': 'Pritam', 'sub': 'Pritam, Sachin-Jigar, Mithoon...'},
        {'name': 'Atif Aslam', 'sub': 'Atif Aslam, Rahat Fateh Ali Khan, KK...'},
      ];

      final results = await Future.wait(
        popularArtists.map((artist) async {
          try {
            final res = await ytClient.search.search(
              '${artist['name']} mix playlist',
            );
            if (res.isNotEmpty) {
              final video = res.first;
              return {
                'ytid': video.id.toString(),
                'title': '${artist['name']} Radio',
                'artist': artist['name'],
                'image': video.thumbnails.standardResUrl,
                'subtitle': artist['sub'],
                'isRadio': true,
              };
            }
          } catch (_) {}
          return null;
        }),
      );

      for (final r in results) {
        if (r != null) {
          final id = r['ytid']?.toString().trim() ?? '';
          if (id.isEmpty || seenIds.add(id)) {
            radioItems.add(r);
          }
        }
      }
    }

    if (radioItems.isNotEmpty) {
      _popularRadioCache = radioItems;
      _popularRadioCacheTime = DateTime.now();
    }
    return radioItems;
  } catch (e, stackTrace) {
    logger.log(
      'Error in getPopularRadioStations',
      error: e,
      stackTrace: stackTrace,
    );
    if (_popularRadioCache.isNotEmpty) return _popularRadioCache;
    return [];
  }
}

/// Loads the next deduplicated page of popular radio stations for infinite scroll.
Future<Map<String, dynamic>> getMorePopularRadioStations({
  required Set<String> excludeYtIds,
  int limit = 12,
}) async {
  try {
    final seenIds = <String>{...excludeYtIds};
    final added = <Map<String, dynamic>>[];

    if (_popularRadioSearchCursor != null) {
      final nextPage = await _popularRadioSearchCursor!
          .nextPage()
          .timeout(const Duration(seconds: 8));
      _popularRadioSearchCursor = nextPage;
      if (nextPage != null) {
        added.addAll(
          _extractRadioItemsFromSearchResults(nextPage, seenIds, limit: limit),
        );
      }
    }

    while (added.length < limit &&
        _popularRadioQueryIndex < _radioSearchQueries.length) {
      final query = _radioSearchQueries[_popularRadioQueryIndex++];
      final searchResults = await ytClient.search
          .searchContent(query, filter: TypeFilters.playlist)
          .timeout(const Duration(seconds: 8));
      _popularRadioSearchCursor = searchResults;
      final remaining = limit - added.length;
      added.addAll(
        _extractRadioItemsFromSearchResults(
          searchResults,
          seenIds,
          limit: remaining,
        ),
      );
      if (added.isNotEmpty) break;
    }

    final hasMore =
        _popularRadioSearchCursor != null ||
        _popularRadioQueryIndex < _radioSearchQueries.length;

    return {'stations': added, 'hasMore': hasMore};
  } catch (e, stackTrace) {
    logger.log(
      'Error in getMorePopularRadioStations',
      error: e,
      stackTrace: stackTrace,
    );
    return {'stations': const <Map<String, dynamic>>[], 'hasMore': false};
  }
}

List _popularArtistsCache = [];
DateTime? _popularArtistsCacheTime;

Future<List> getPopularArtistsList() async {
  try {
    if (_popularArtistsCache.isNotEmpty &&
        _popularArtistsCacheTime != null &&
        DateTime.now().difference(_popularArtistsCacheTime!).inMinutes < 30) {
      return _popularArtistsCache;
    }

    final topArtists = [
      'Arijit Singh',
      'Sidhu Moose Wala',
      'Diljit Dosanjh',
      'Shreya Ghoshal',
      'Pritam',
      'Atif Aslam',
      'Karan Aujla',
      'Yo Yo Honey Singh',
      'Badshah',
      'Anirudh Ravichander',
      'A.R. Rahman',
      'Neha Kakkar',
    ];

    // Check if trending songs have more recent popular artists
    final dynamicArtists = <String>[];
    if (_trendingCache.isNotEmpty) {
      for (final song in _trendingCache) {
        if (song is! Map ||
            !RecommendationEngine.isPreferredPersonalTaste(song)) {
          continue;
        }
        final artist = song['artist']?.toString().trim();
        if (artist != null &&
            artist.isNotEmpty &&
            !artist.toLowerCase().contains('various') &&
            !RecommendationEngine.isBhojpuriContent({'artist': artist}) &&
            !RecommendationEngine.isExplicitEnglishOrForeignContent({'artist': artist}) &&
            !dynamicArtists.contains(artist)) {
          dynamicArtists.add(artist);
        }
      }
    }

    final mergedArtistNames = {...dynamicArtists, ...topArtists}.take(12).toList();

    final artistResults = await Future.wait(
      mergedArtistNames.map((name) async {
        try {
          final res = await searchVerifiedArtists(name, limit: 1);
          if (res.isNotEmpty) {
            final artist = res.first;
            final image = artist['image']?.toString();
            if (image != null && image.isNotEmpty) {
              return artist;
            }
          }
          final fallback = await ytClient.search
              .search(name)
              .timeout(const Duration(seconds: 6));
          if (fallback.isNotEmpty) {
            final video = fallback.first;
            return {
              'ytid': name,
              'title': name,
              'image': video.thumbnails.standardResUrl,
              'videoAuthor': video.author,
              'isArtist': true,
            };
          }
        } catch (_) {}
        return null;
      }),
    );

    final validArtists = artistResults.whereType<Map<String, dynamic>>().toList();

    if (validArtists.isNotEmpty) {
      _popularArtistsCache = validArtists;
      _popularArtistsCacheTime = DateTime.now();
    }
    return validArtists;
  } catch (e, stackTrace) {
    logger.log('Error in getPopularArtistsList', error: e, stackTrace: stackTrace);
    if (_popularArtistsCache.isNotEmpty) return _popularArtistsCache;
    return [];
  }
}

final Map<String, List> _moodTracksCache = {};
final Map<String, List> _moodPlaylistsCache = {};

const Map<String, String> _personalMoodTrackQueries = {
  'Podcasts': 'hindi motivational audio story podcast',
  'Romance': 'hindi punjabi romantic hit songs',
  'Feel good': 'hindi punjabi feel good drive songs',
  'Work out': 'punjabi haryanvi hindi motivational workout songs',
  'Relax': 'hindi sad slowed and reverb lofi songs',
  'Energize': 'haryanvi punjabi motivational energetic hit songs',
  'Commute': 'hindi punjabi haryanvi sad slowed reverb drive songs',
};

const Map<String, List<String>> _personalMoodPlaylistQueries = {
  'Commute': [
    'hindi punjabi long drive songs playlist',
    'haryanvi hit songs playlist',
    'hindi sad slowed and reverb songs playlist',
    'hindi motivational songs playlist',
  ],
  'Podcasts': ['hindi motivational speech podcast playlist'],
  'Romance': ['hindi punjabi romantic love songs playlist'],
  'Feel good': ['hindi punjabi feel good drive playlist'],
  'Work out': ['hindi punjabi haryanvi motivational workout playlist'],
  'Relax': ['hindi sad slowed and reverb lofi playlist'],
  'Energize': ['haryanvi punjabi high energy hit songs playlist'],
};

List<Map<String, dynamic>> _filterSongsByTaste(
  List<Map<String, dynamic>> raw, {
  bool allowLong = false,
}) {
  final strict = raw
      .where(
        (s) =>
            RecommendationEngine.isCleanMusicCandidate(s, allowLong: allowLong) &&
            RecommendationEngine.isPreferredPersonalTaste(s),
      )
      .toList();
  if (strict.isNotEmpty) return strict;
  return raw
      .where(
        (s) =>
            RecommendationEngine.isCleanMusicCandidate(s, allowLong: allowLong) &&
            RecommendationEngine.isPreferredPersonalTaste(s, strict: false),
      )
      .toList();
}

Future<List> getMoodTracks(String mood) async {
  if (_moodTracksCache.containsKey(mood) && _moodTracksCache[mood]!.isNotEmpty) {
    return _moodTracksCache[mood]!;
  }
  try {
    final query =
        _personalMoodTrackQueries[mood] ?? 'hindi punjabi $mood songs';
    final searchList = await ytClient.search
        .search(query)
        .timeout(const Duration(seconds: 8));
    final rawSongs = searchList
        .take(28)
        .map((video) => returnSongLayout(0, video))
        .toList();
    final songs = _filterSongsByTaste(
      rawSongs,
      allowLong: mood == 'Podcasts',
    ).take(20).toList();
    if (songs.isNotEmpty) {
      _moodTracksCache[mood] = songs;
    }
    return songs;
  } catch (e, stackTrace) {
    logger.log('Error in getMoodTracks($mood)', error: e, stackTrace: stackTrace);
    return _moodTracksCache[mood] ?? [];
  }
}

Future<List> getMoodPlaylists(String mood) async {
  if (_moodPlaylistsCache.containsKey(mood) && _moodPlaylistsCache[mood]!.isNotEmpty) {
    return _moodPlaylistsCache[mood]!;
  }
  try {
    final queries =
        _personalMoodPlaylistQueries[mood] ?? ['hindi punjabi $mood playlist'];
    final searchLists = await Future.wait(
      queries.map((query) async {
        try {
          return await ytClient.search
              .searchContent(query, filter: TypeFilters.playlist)
              .timeout(const Duration(seconds: 8));
        } catch (_) {
          return <dynamic>[];
        }
      }),
    );

    final perQueryStrict = <List<Map<String, dynamic>>>[];
    final fallbackNonForeign = <Map<String, dynamic>>[];

    for (final list in searchLists) {
      final bucket = <Map<String, dynamic>>[];
      for (final item in list) {
        if (item is SearchPlaylist) {
          final thumb = item.thumbnails.isNotEmpty
              ? item.thumbnails.first.url.toString()
              : '';
          if (thumb.isEmpty) continue;
          final entry = <String, dynamic>{
            'ytid': item.id.toString(),
            'title': item.title,
            'image': thumb,
            'artist': 'Playlist',
            'songCount': item.videoCount,
            'isPlaylist': true,
          };
          if (RecommendationEngine.isPreferredPersonalTaste(entry)) {
            bucket.add(entry);
          } else if (RecommendationEngine.isPreferredPersonalTaste(
            entry,
            strict: false,
          )) {
            fallbackNonForeign.add(entry);
          }
        }
      }
      perQueryStrict.add(bucket);
    }

    // Round-robin interleave across queries so Commute shows Hindi, Punjabi,
    // Haryanvi, Sad, Motivational, and Slowed/Reverb together up front.
    final playlists = <Map<String, dynamic>>[];
    final seenIds = <String>{};
    var cursor = 0;
    while (playlists.length < 10) {
      var anyMoreInBuckets = false;
      for (final bucket in perQueryStrict) {
        if (cursor < bucket.length) {
          anyMoreInBuckets = true;
          final candidate = bucket[cursor];
          final id = candidate['ytid'].toString();
          if (seenIds.add(id)) {
            playlists.add(candidate);
            if (playlists.length >= 10) break;
          }
        }
      }
      if (!anyMoreInBuckets) break;
      cursor++;
    }

    if (playlists.length < 4) {
      for (final fallback in fallbackNonForeign) {
        final id = fallback['ytid'].toString();
        if (seenIds.add(id)) {
          playlists.add(fallback);
          if (playlists.length >= 10) break;
        }
      }
    }

    if (playlists.length < 4) {
      for (final dbItem in await getPersonalCuratedMixPlaylists(limit: 10)) {
        final id = dbItem['ytid']?.toString() ?? '';
        if (id.isNotEmpty && seenIds.add(id)) {
          playlists.add(Map<String, dynamic>.from(dbItem));
          if (playlists.length >= 10) break;
        }
      }
    }

    if (playlists.isNotEmpty) {
      _moodPlaylistsCache[mood] = playlists;
    }
    if (mood == 'Commute') {
      logger.log(
        '[RECO_COMMUTE] picked=${playlists.length} '
        'titles=[${playlists.take(6).map((p) => p['title']).join(' | ')}]',
      );
    }
    return playlists;
  } catch (e, stackTrace) {
    logger.log('Error in getMoodPlaylists($mood)', error: e, stackTrace: stackTrace);
    return _moodPlaylistsCache[mood] ?? [];
  }
}

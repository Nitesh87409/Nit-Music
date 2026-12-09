// ignore_for_file: experimental_member_use

import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:just_audio/just_audio.dart';

/// Cached initial audio bytes for an upcoming song so playback can start
/// before waiting on a fresh network download.
class PrebufferedAudioData {
  PrebufferedAudioData({
    required this.ytid,
    required this.url,
    required this.prefixBytes,
    required this.totalLength,
    required this.contentType,
    this.headers,
    DateTime? cachedAt,
  }) : cachedAt = cachedAt ?? DateTime.now();

  static const Duration maxAge = Duration(hours: 2);

  final String ytid;
  final String url;
  final Uint8List prefixBytes;
  final int totalLength;
  final String contentType;
  final Map<String, String>? headers;
  final DateTime cachedAt;

  bool get isExpired => DateTime.now().difference(cachedAt) > maxAge;

  bool get isComplete => prefixBytes.length >= totalLength;
}

/// Extracts total entity size from an HTTP `Content-Range` header value
/// (for example `bytes 0-524287/3456789`). Returns null if missing or unknown.
int? parseTotalLengthFromContentRange(String? contentRange) {
  if (contentRange == null || contentRange.isEmpty) return null;
  final slashIndex = contentRange.lastIndexOf('/');
  if (slashIndex == -1 || slashIndex == contentRange.length - 1) return null;
  final rawTotal = contentRange.substring(slashIndex + 1).trim();
  if (rawTotal == '*') return null;
  final parsed = int.tryParse(rawTotal);
  return (parsed != null && parsed > 0) ? parsed : null;
}

/// Bounded in-memory LRU cache that pre-fetches only the first prefix bytes
/// (default 512 KB) of upcoming songs.
class SongAudioPrebufferCache {
  SongAudioPrebufferCache({
    this.maxEntries = 4,
    this.prefixByteLimit = 512 * 1024,
    HttpClient Function()? httpClientFactory,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final int maxEntries;
  final int prefixByteLimit;
  final HttpClient Function() _httpClientFactory;

  final LinkedHashMap<String, PrebufferedAudioData> _entries =
      LinkedHashMap<String, PrebufferedAudioData>();
  final Map<String, Future<PrebufferedAudioData?>> _inFlight =
      <String, Future<PrebufferedAudioData?>>{};

  PrebufferedAudioData? getIfValid(String ytid, String expectedUrl) {
    final entry = _entries.remove(ytid);
    if (entry == null) return null;
    if (entry.isExpired || entry.url != expectedUrl || entry.prefixBytes.isEmpty) {
      return null;
    }
    // Refresh LRU order on read.
    _entries[ytid] = entry;
    return entry;
  }

  void invalidate(String ytid) {
    _entries.remove(ytid);
  }

  void clear() {
    _entries.clear();
  }

  void retainOnly(Set<String> activeYtIds) {
    _entries.removeWhere((ytid, _) => !activeYtIds.contains(ytid));
  }

  bool hasValidEntry(String ytid, String expectedUrl) {
    final entry = _entries[ytid];
    return entry != null && !entry.isExpired && entry.url == expectedUrl;
  }

  Future<PrebufferedAudioData?> prefetch(
    String ytid,
    String url, {
    Map<String, String>? headers,
    Duration timeout = const Duration(seconds: 6),
  }) {
    if (ytid.isEmpty || url.isEmpty) return Future.value();
    if (hasValidEntry(ytid, url)) return Future.value(_entries[ytid]);

    final flightKey = '$ytid::$url';
    final existingFlight = _inFlight[flightKey];
    if (existingFlight != null) return existingFlight;

    final future = _prefetchInternal(
      ytid,
      url,
      headers: headers,
      timeout: timeout,
    ).whenComplete(() {
      _inFlight.remove(flightKey);
    });
    _inFlight[flightKey] = future;
    return future;
  }

  Future<PrebufferedAudioData?> _prefetchInternal(
    String ytid,
    String url, {
    Map<String, String>? headers,
    required Duration timeout,
  }) async {
    final client = _httpClientFactory();
    try {
      final uri = Uri.parse(url);
      final request = await client.getUrl(uri).timeout(timeout);
      headers?.forEach(request.headers.set);
      request.headers.set(
        HttpHeaders.rangeHeader,
        'bytes=0-${prefixByteLimit - 1}',
      );

      final response = await request.close().timeout(timeout);
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.partialContent) {
        return null;
      }

      final acceptRanges =
          response.headers.value(HttpHeaders.acceptRangesHeader)?.toLowerCase();
      final supportsRanges =
          response.statusCode == HttpStatus.partialContent ||
          (acceptRanges != null && acceptRanges != 'none');

      final contentRangeTotal = parseTotalLengthFromContentRange(
        response.headers.value(HttpHeaders.contentRangeHeader),
      );
      final rawContentLength = response.contentLength > 0
          ? response.contentLength
          : null;
      final queryClen = int.tryParse(uri.queryParameters['clen'] ?? '');
      final totalLength =
          contentRangeTotal ??
          (response.statusCode == HttpStatus.ok ? rawContentLength : null) ??
          queryClen;

      // Require a known total length and range support (unless full file fits
      // inside prefixByteLimit) so ExoPlayer range responses stay exact.
      if (totalLength == null || totalLength <= 0) {
        return null;
      }
      if (!supportsRanges && totalLength > prefixByteLimit) {
        return null;
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in response.timeout(timeout)) {
        final remaining = prefixByteLimit - builder.length;
        if (remaining <= 0) break;
        if (chunk.length <= remaining) {
          builder.add(chunk);
        } else {
          builder.add(Uint8List.sublistView(Uint8List.fromList(chunk), 0, remaining));
          break;
        }
      }

      final prefixBytes = builder.takeBytes();
      if (prefixBytes.isEmpty) return null;

      final contentType = response.headers.contentType?.mimeType ?? 'audio/mp4';
      final entry = PrebufferedAudioData(
        ytid: ytid,
        url: url,
        prefixBytes: prefixBytes,
        totalLength: math.max(totalLength, prefixBytes.length),
        contentType: contentType,
        headers: headers == null ? null : Map<String, String>.unmodifiable(headers),
      );

      _entries.remove(ytid);
      while (_entries.length >= maxEntries) {
        _entries.remove(_entries.keys.first);
      }
      _entries[ytid] = entry;
      return entry;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}

/// Serves pre-buffered initial bytes instantly from RAM and streams any
/// remaining bytes cleanly from the origin URI over HTTP byte ranges.
class PrebufferedStreamAudioSource extends StreamAudioSource {
  PrebufferedStreamAudioSource(
    this.entry, {
    super.tag,
    this.httpTimeout = const Duration(seconds: 15),
    HttpClient Function()? httpClientFactory,
  }) : _httpClientFactory = httpClientFactory ?? HttpClient.new;

  final PrebufferedAudioData entry;
  final Duration httpTimeout;
  final HttpClient Function() _httpClientFactory;

  @override
  Future<StreamAudioResponse> request([int? start, int? end]) async {
    final total = entry.totalLength;
    final effectiveStart = (start ?? 0).clamp(0, total);
    final effectiveEnd = (end ?? total).clamp(effectiveStart, total);
    final responseLength = effectiveEnd - effectiveStart;

    if (responseLength <= 0) {
      throw RangeError(
        'Empty byte range requested: $effectiveStart..$effectiveEnd (total: $total)',
      );
    }

    final prefixLength = entry.prefixBytes.length;

    if (effectiveStart < prefixLength) {
      final prefixEnd = math.min(effectiveEnd, prefixLength);
      final prefixSlice = Uint8List.sublistView(
        entry.prefixBytes,
        effectiveStart,
        prefixEnd,
      );

      final stream = prefixEnd >= effectiveEnd
          ? Stream<List<int>>.value(prefixSlice)
          : _prefixThenRemoteTail(prefixSlice, prefixEnd, effectiveEnd);

      return StreamAudioResponse(
        sourceLength: start != null ? total : null,
        contentLength: responseLength,
        offset: start != null ? effectiveStart : null,
        contentType: entry.contentType,
        stream: stream,
      );
    }

    // Request starts at or beyond cached prefix: validate upstream HTTP response
    // before replying to just_audio's proxy so 403/5xx fails fast for retry.
    final remoteResponse = await _openRemoteRange(effectiveStart, effectiveEnd);
    return StreamAudioResponse(
      sourceLength: start != null ? total : null,
      contentLength: responseLength,
      offset: start != null ? effectiveStart : null,
      contentType: entry.contentType,
      stream: remoteResponse,
    );
  }

  Stream<List<int>> _prefixThenRemoteTail(
    Uint8List prefixSlice,
    int tailStart,
    int tailEnd,
  ) async* {
    // Emit cached prefix immediately so ExoPlayer starts decoding in <1ms.
    yield prefixSlice;
    final tailStream = await _openRemoteRange(tailStart, tailEnd);
    yield* tailStream;
  }

  Future<Stream<List<int>>> _openRemoteRange(int start, int end) async {
    final client = _httpClientFactory();
    try {
      final request = await client
          .getUrl(Uri.parse(entry.url))
          .timeout(httpTimeout);
      entry.headers?.forEach(request.headers.set);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=$start-${end - 1}');
      final response = await request.close().timeout(httpTimeout);
      if (response.statusCode != HttpStatus.partialContent &&
          response.statusCode != HttpStatus.ok) {
        client.close(force: true);
        throw HttpException(
          'Unexpected HTTP ${response.statusCode} streaming byte range $start-${end - 1}',
        );
      }

      return _autoClosingStream(client, response);
    } catch (_) {
      client.close(force: true);
      rethrow;
    }
  }

  Stream<List<int>> _autoClosingStream(
    HttpClient client,
    HttpClientResponse response,
  ) async* {
    try {
      yield* response;
    } finally {
      client.close(force: true);
    }
  }
}

/// Captures user seek actions requested while an async track transition is
/// still loading, so the seek is displayed immediately and applied once
/// `setAudioSource` completes.
class PendingSeekTracker {
  int _activeTransitionId = -1;
  Duration? _pendingPosition;
  int _seekVersion = 0;

  bool get isLoadingTransition => _activeTransitionId != -1;

  int get activeTransitionId => _activeTransitionId;

  int get seekVersion => _seekVersion;

  Duration? get activePendingPosition =>
      _activeTransitionId != -1 ? _pendingPosition : null;

  void beginTransition(int transitionId, {Duration? initialPosition}) {
    _activeTransitionId = transitionId;
    _pendingPosition = initialPosition;
  }

  /// Records [position] if a transition is currently loading. Returns true when
  /// captured as a pending transition seek.
  bool recordSeekIfLoading(Duration position) {
    if (_activeTransitionId == -1) return false;
    _pendingPosition = position < Duration.zero ? Duration.zero : position;
    _seekVersion++;
    return true;
  }

  Duration? pendingInitialPositionFor(int transitionId) {
    if (_activeTransitionId != transitionId) return null;
    return _pendingPosition;
  }

  Duration? seekUpdateSince(int transitionId, int baselineSeekVersion) {
    if (_activeTransitionId != transitionId) return null;
    if (_seekVersion == baselineSeekVersion) return null;
    return _pendingPosition;
  }

  void endTransition(int transitionId) {
    if (_activeTransitionId == transitionId) {
      _activeTransitionId = -1;
      _pendingPosition = null;
    }
  }
}

/// Computes a gentle software attenuation multiplier in `[0.40, 1.0]` for low
/// Android hardware media steps (`2..6` on a 16-step curve) so pressing Volume Up
/// from the minimum audible step rises gradually instead of jumping sharply,
/// while keeping step 1 untouched and mid-to-max steps at full 1.0 gain.
double computeSmoothHardwareVolumeMultiplier(int index, int maxIndex) {
  if (maxIndex <= 3 || index <= 1) return 1;
  final lowBandEnd = math.max(3, (maxIndex * 0.4375).round());
  if (index >= lowBandEnd) return 1;

  const minStepTwoGain = 0.40;
  final progress = (index - 2) / (lowBandEnd - 2);
  return (minStepTwoGain + (1.0 - minStepTwoGain) * progress)
      .clamp(minStepTwoGain, 1.0);
}

const int defaultMinUpcomingQueueCount = 25;

/// Returns whether the Up Next queue should fetch more recommended songs
/// to keep at least [minUpcoming] tracks ahead of [currentIndex].
bool shouldRefillUpcomingQueue({
  required int queueLength,
  required int currentIndex,
  required bool isOffline,
  required bool autoPlayEnabled,
  required bool repeatAll,
  bool forceAppend = false,
  int minUpcoming = defaultMinUpcomingQueueCount,
}) {
  if (isOffline || queueLength <= 0) return false;
  if (forceAppend) return true;
  if (!autoPlayEnabled || repeatAll) return false;
  final clampedIndex = currentIndex.clamp(0, queueLength - 1);
  final upcomingCount = (queueLength - 1) - clampedIndex;
  return upcomingCount < minUpcoming;
}

/// Picks the next untried `ytid` from [queueList] to seed recommendations.
String? selectNextQueueSeedYtid({
  required List<Map> queueList,
  required int currentIndex,
  required Set<String> triedSeedYtIds,
  bool preferTail = false,
}) {
  if (queueList.isEmpty) return null;

  if (!preferTail && currentIndex >= 0 && currentIndex < queueList.length) {
    final currentYtid = queueList[currentIndex]['ytid']?.toString().trim();
    if (currentYtid != null &&
        currentYtid.isNotEmpty &&
        !triedSeedYtIds.contains(currentYtid)) {
      return currentYtid;
    }
  }

  for (var i = queueList.length - 1; i >= 0; i--) {
    final ytid = queueList[i]['ytid']?.toString().trim();
    if (ytid != null &&
        ytid.isNotEmpty &&
        !triedSeedYtIds.contains(ytid)) {
      return ytid;
    }
  }
  return null;
}

/// Filters [candidates] to unique valid tracks not already in [existingQueue].
List<Map> filterUniqueQueueCandidates(
  Iterable<dynamic> candidates,
  Iterable<dynamic> existingQueue, {
  int? maxCount,
}) {
  final seenYtIds = <String>{};
  for (final song in existingQueue) {
    if (song is Map) {
      final ytid = song['ytid']?.toString().trim();
      if (ytid != null && ytid.isNotEmpty) {
        seenYtIds.add(ytid);
      }
    }
  }

  final unique = <Map>[];
  for (final candidate in candidates) {
    if (maxCount != null && unique.length >= maxCount) break;
    if (candidate is! Map) continue;
    final ytid = candidate['ytid']?.toString().trim();
    if (ytid == null || ytid.isEmpty) continue;
    if (seenYtIds.add(ytid)) {
      unique.add(candidate);
    }
  }
  return unique;
}

/// Default idle duration after which a paused player's remote audio source is
/// treated as stale when returning from the background.
const Duration defaultStalePausedAudioIdleDuration = Duration(seconds: 90);

/// Returns true when resuming from background should drop a paused or stuck
/// player source so the next Play action resolves fresh URLs cleanly.
bool shouldRefreshPausedAudioOnResume({
  required bool isPlaying,
  required bool hasAudioSource,
  required bool isStuckBuffering,
  required Duration idleDuration,
  Duration staleIdleThreshold = defaultStalePausedAudioIdleDuration,
}) {
  if (isPlaying || !hasAudioSource) return false;
  if (isStuckBuffering) return true;
  return idleDuration >= staleIdleThreshold;
}



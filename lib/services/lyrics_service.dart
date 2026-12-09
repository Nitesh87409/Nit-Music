import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:musify/main.dart';

class LyricsService {
  static const String _baseUrl = 'https://lrclib.net/api/get';
  static const Map<String, String> _headers = {
    'User-Agent': 'MusifyFlutterApp (https://github.com/Nitesh87409/Nit-Music)',
  };

  /// Holds the active track key when lyrics are confirmed available.
  static final ValueNotifier<String?> availableLyricsKeyNotifier =
      ValueNotifier<String?>(null);

  static final Map<String, Map<String, dynamic>?> _cache = {};
  static final Map<String, Future<Map<String, dynamic>?>> _inFlight = {};
  static String _activeTrackKey = '';

  static String trackKeyFor(String trackName, String? artistName) =>
      '${trackName.trim()}|${artistName?.trim() ?? ''}';

  static void setActiveTrack(String trackName, String? artistName) {
    final key = trackKeyFor(trackName, artistName);
    _activeTrackKey = key;
    final cached = _cache[key];
    availableLyricsKeyNotifier.value = _hasValidLyrics(cached) ? key : null;
  }

  static bool _hasValidLyrics(Map<String, dynamic>? result) {
    if (result == null) return false;
    final synced = result['syncedLyrics']?.toString().trim() ?? '';
    final plain = result['plainLyrics']?.toString().trim() ?? '';
    return synced.isNotEmpty || plain.isNotEmpty;
  }

  static final RegExp _ytNoisePattern = RegExp(
    r'\b(?:official|full|lyrical?|music|4k|hd|uhd)?\s*(?:video|audio|song|mv)\b',
    caseSensitive: false,
  );

  static final RegExp _labelNoisePattern = RegExp(
    r'^(?:t-?series|zee\s*music(?:\s*company)?|tips\s*official|speed\s*records|'
    r'sony\s*music(?:\s*india)?|saregama(?:\s*music)?|yrf|white\s*hill\s*music|'
    r'geet\s*mp3|desi\s*music\s*factory|humble\s*music|jatt\s*records|'
    r'single\s*track\s*studios|vevo|various\s*artists|unknown(?:\s*artist)?)$',
    caseSensitive: false,
  );

  @visibleForTesting
  static String cleanArtistName(String? rawArtist) {
    if (rawArtist == null) return '';
    var cleaned = rawArtist
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]'), '')
        .trim();
    // Keep primary artist before collaborator separators.
    cleaned = cleaned
        .split(RegExp(r'\s*(?:,|&|\bfeat\.?\b|\bft\.?\b|\bx\b)\s*', caseSensitive: false))
        .first
        .trim();
    if (cleaned.isEmpty || _labelNoisePattern.hasMatch(cleaned)) {
      return '';
    }
    return cleaned;
  }

  @visibleForTesting
  static ({List<String> trackCandidates, String artist}) buildSearchCandidates(
    String trackName,
    String? artistName,
  ) {
    final artist = cleanArtistName(artistName);
    var cleaned = trackName
        .replaceAll(RegExp(r'\(.*?\)|\[.*?\]|【.*?】'), ' ')
        .split('|')
        .first
        .replaceAll(RegExp(r'#\S+'), ' ')
        .replaceAll(_ytNoisePattern, ' ')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();

    final candidates = <String>[];
    final dashParts = cleaned.split(RegExp(r'\s+[-–—]\s+'));
    if (dashParts.length >= 2) {
      final left = dashParts.first.trim();
      final right = dashParts.sublist(1).join(' - ').trim();
      final artistLower = artist.toLowerCase();
      final leftIsArtist =
          artistLower.isNotEmpty &&
          (left.toLowerCase().contains(artistLower) ||
              artistLower.contains(left.toLowerCase()));
      if (leftIsArtist) {
        if (right.isNotEmpty) candidates.add(right);
        if (left.isNotEmpty) candidates.add(left);
      } else {
        if (left.isNotEmpty) candidates.add(left);
        if (right.isNotEmpty && !candidates.contains(right)) {
          candidates.add(right);
        }
      }
    } else if (cleaned.isNotEmpty) {
      candidates.add(cleaned);
    }

    if (candidates.isEmpty && trackName.trim().isNotEmpty) {
      candidates.add(trackName.trim());
    }
    return (trackCandidates: candidates, artist: artist);
  }

  /// Fetches synced/plain lyrics from LRCLIB and updates [availableLyricsKeyNotifier].
  static Future<Map<String, dynamic>?> fetchLyrics({
    required String trackName,
    String? artistName,
    Duration? duration,
  }) async {
    final key = trackKeyFor(trackName, artistName);
    if (_cache.containsKey(key)) {
      final cached = _cache[key];
      if (_activeTrackKey == key) {
        availableLyricsKeyNotifier.value = _hasValidLyrics(cached) ? key : null;
      }
      return cached;
    }
    final existingFuture = _inFlight[key];
    if (existingFuture != null) {
      return existingFuture;
    }

    final future = _fetchAndCacheLyrics(
      key: key,
      trackName: trackName,
      artistName: artistName,
      duration: duration,
    );
    _inFlight[key] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[key], future)) {
        _inFlight.remove(key);
      }
    }
  }

  static Future<Map<String, dynamic>?> _fetchAndCacheLyrics({
    required String key,
    required String trackName,
    String? artistName,
    Duration? duration,
  }) async {
    Map<String, dynamic>? resolved;
    try {
      final candidates = buildSearchCandidates(trackName, artistName);
      final primaryTrack = candidates.trackCandidates.first;
      final cleanArtist = candidates.artist;

      final uri = Uri.parse(_baseUrl).replace(
        queryParameters: {
          'track_name': primaryTrack,
          if (cleanArtist.isNotEmpty) 'artist_name': cleanArtist,
          if (duration != null && duration.inSeconds > 0)
            'duration': duration.inSeconds.toString(),
        },
      );

      final response = await http
          .get(uri, headers: _headers)
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final data = jsonDecode(response.body) as Map<String, dynamic>;
        if (_hasValidLyrics(data)) {
          resolved = data;
        }
      }

      if (resolved == null && cleanArtist.isNotEmpty) {
        resolved = await _searchQuery('$primaryTrack $cleanArtist');
      }
      if (resolved == null) {
        for (final trackCandidate in candidates.trackCandidates.take(2)) {
          resolved = await _searchQuery(trackCandidate);
          if (resolved != null) break;
        }
      }
    } catch (e, stackTrace) {
      logger.log('Error fetching lyrics', error: e, stackTrace: stackTrace);
    }

    if (_cache.length >= 30 && _cache.isNotEmpty) {
      _cache.remove(_cache.keys.first);
    }
    _cache[key] = resolved;
    if (_activeTrackKey == key) {
      availableLyricsKeyNotifier.value = _hasValidLyrics(resolved) ? key : null;
    }
    return resolved;
  }

  static Future<Map<String, dynamic>?> _searchQuery(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return null;
    try {
      final searchUri = Uri.parse(
        'https://lrclib.net/api/search',
      ).replace(queryParameters: {'q': trimmed});
      final response = await http
          .get(searchUri, headers: _headers)
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final List data = jsonDecode(response.body);
        final validItems = data
            .whereType<Map<String, dynamic>>()
            .where(_hasValidLyrics)
            .toList();
        if (validItems.isNotEmpty) {
          return validItems.firstWhere(
            (item) =>
                (item['syncedLyrics']?.toString().trim() ?? '').isNotEmpty,
            orElse: () => validItems.first,
          );
        }
      }
    } catch (_) {}
    return null;
  }
}

/// Helper to parse LRC time format
class LrcLine {
  final Duration time;
  final String text;

  LrcLine(this.time, this.text);
}

List<LrcLine> parseLrc(String lrcContent) {
  final lines = lrcContent.split('\n');
  final result = <LrcLine>[];
  
  final regex = RegExp(r'\[(\d{2}):(\d{2})\.(\d{2,3})\](.*)');

  for (final line in lines) {
    final match = regex.firstMatch(line);
    if (match != null) {
      final minutes = int.parse(match.group(1)!);
      final seconds = int.parse(match.group(2)!);
      
      String msString = match.group(3)!;
      // If 2 digits, it's 10s of milliseconds (e.g. 50 = 500ms). If 3 digits, it's milliseconds.
      if (msString.length == 2) msString += '0';
      final milliseconds = int.parse(msString);

      final text = match.group(4)?.trim() ?? '';
      
      final time = Duration(
        minutes: minutes,
        seconds: seconds,
        milliseconds: milliseconds,
      );
      
      if (text.isNotEmpty) {
        result.add(LrcLine(time, text));
      }
    }
  }
  
  // LRCLIB sometimes includes lines like [00:15.00] (Instrumental)
  return result;
}

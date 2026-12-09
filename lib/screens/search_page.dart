import 'dart:async';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:musify/constants/app_constants.dart';
import 'package:musify/extensions/l10n.dart';
import 'package:musify/main.dart';
import 'package:musify/screens/bottom_navigation_page.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/services/data_manager.dart';
import 'package:musify/services/playlists_manager.dart';
import 'package:musify/services/recommendation_engine.dart';
import 'package:musify/services/router_service.dart';
import 'package:musify/services/taste_profile_service.dart';
import 'package:musify/utilities/app_utils.dart';
import 'package:musify/widgets/artist_bar.dart';
import 'package:musify/widgets/confirmation_dialog.dart';
import 'package:musify/widgets/custom_search_bar.dart';
import 'package:musify/widgets/mini_player_bottom_space.dart';
import 'package:musify/widgets/playlist_bar.dart';
import 'package:musify/widgets/section_title.dart';
import 'package:musify/widgets/skeleton_loader.dart';
import 'package:musify/widgets/song_bar.dart';

class SearchPage extends StatefulWidget {
  const SearchPage({super.key});

  @override
  _SearchPageState createState() => _SearchPageState();
}

const int maxSearchHistoryEntries = 20;
const int maxSearchSuggestions = 6;
const int maxLocalSearchSuggestions = 3;

enum SuggestionSource { history, library, remote }

typedef SearchSuggestionEntry = ({String query, SuggestionSource source});

class LocalSuggestionEntry {
  const LocalSuggestionEntry({
    required this.displayText,
    required this.lowerText,
    required this.foldedText,
    required this.foldedTokens,
    required this.source,
    required this.priority,
  });

  final String displayText;
  final String lowerText;
  final String foldedText;
  final List<String> foldedTokens;
  final SuggestionSource source;
  final int priority;
}

/// Trims, case-insensitively deduplicates (preserving first occurrence), and
/// caps search history at [maxEntries].
List<String> dedupeSearchHistory(
  Iterable<dynamic> raw, {
  int maxEntries = maxSearchHistoryEntries,
}) {
  final deduped = <String>[];
  final seen = <String>{};
  for (final item in raw) {
    final cleaned = item?.toString().trim() ?? '';
    if (cleaned.isEmpty) continue;
    if (seen.add(cleaned.toLowerCase())) {
      deduped.add(cleaned);
      if (deduped.length >= maxEntries) break;
    }
  }
  return deduped;
}

/// Folds Hinglish / Indic Roman spelling variations for local-only matching.
String foldIndicRoman(String input) {
  var s = input.trim().toLowerCase();
  if (s.isEmpty) return '';
  s = s.replaceAll(
    RegExp(r'\bslowed\s*(?:&|\+|and)\s*reverb\b'),
    'slowed reverb',
  );
  s = s.replaceAll(RegExp(r'[^a-z0-9\u0900-\u097F\u0A00-\u0A7F]+'), ' ');
  s = s
      .replaceAll('aa', 'a')
      .replaceAll('ee', 'i')
      .replaceAll('oo', 'u')
      .replaceAll('ph', 'f')
      .replaceAll('z', 'j')
      .replaceAll('v', 'w');
  s = s.replaceAllMapped(RegExp(r'([a-z])\1+'), (m) => m.group(1)!);
  return s.replaceAll(RegExp(r'\s+'), ' ').trim();
}

List<LocalSuggestionEntry> buildLocalSuggestionIndex({
  required Iterable<dynamic> searchHistory,
  required List<Map<String, dynamic>> topAffinityArtists,
  required Iterable<dynamic> likedSongs,
  required Iterable<dynamic> recentlyPlayed,
  required Iterable<dynamic> offlineSongs,
}) {
  final entries = <LocalSuggestionEntry>[];
  final seenLower = <String>{};

  void addCandidate(
    String rawText, {
    required SuggestionSource source,
    required int priority,
  }) {
    final display = rawText.trim();
    if (display.length < 2) return;
    final lower = display.toLowerCase();
    if (lower == 'unknown' ||
        lower == 'unknown artist' ||
        lower == 'various artists') {
      return;
    }
    if (!seenLower.add(lower)) return;
    final folded = foldIndicRoman(display);
    if (folded.isEmpty) return;
    entries.add(
      LocalSuggestionEntry(
        displayText: display,
        lowerText: lower,
        foldedText: folded,
        foldedTokens: folded.split(' '),
        source: source,
        priority: priority,
      ),
    );
  }

  for (final query in dedupeSearchHistory(searchHistory)) {
    addCandidate(query, source: SuggestionSource.history, priority: 0);
  }

  for (final artist in topAffinityArtists) {
    final name =
        artist['name']?.toString().trim() ??
        artist['key']?.toString().trim() ??
        '';
    if (name.isNotEmpty) {
      addCandidate(name, source: SuggestionSource.library, priority: 1);
    }
  }

  void addSongs(Iterable<dynamic> songs, int basePriority) {
    for (final song in songs) {
      if (song is! Map) continue;
      final primaryArtist = TasteProfileService.extractPrimaryArtistName(song);
      if (primaryArtist.isNotEmpty) {
        addCandidate(
          primaryArtist,
          source: SuggestionSource.library,
          priority: basePriority,
        );
      }
      final rawArtists = song['artist']?.toString() ?? '';
      if (rawArtists.isNotEmpty) {
        for (final part in rawArtists.split(
          RegExp(r'\s*(?:,|&|•|\||feat\.?|ft\.?)\s*', caseSensitive: false),
        )) {
          if (part.trim().isNotEmpty) {
            addCandidate(
              part,
              source: SuggestionSource.library,
              priority: basePriority,
            );
          }
        }
      }
      final title = song['title']?.toString() ?? '';
      if (title.isNotEmpty) {
        addCandidate(
          title,
          source: SuggestionSource.library,
          priority: basePriority + 1,
        );
      }
    }
  }

  addSongs(likedSongs, 2);
  addSongs(recentlyPlayed, 4);
  addSongs(offlineSongs, 6);

  return entries;
}

List<SearchSuggestionEntry> matchLocalSuggestions(
  String query,
  List<LocalSuggestionEntry> index, {
  int limit = maxLocalSearchSuggestions,
}) {
  final trimmed = query.trim();
  if (trimmed.isEmpty || index.isEmpty || limit <= 0) return const [];

  final lowerQuery = trimmed.toLowerCase();
  final foldedQuery = foldIndicRoman(trimmed);
  if (foldedQuery.isEmpty) return const [];
  final queryTokens = foldedQuery.split(' ');

  final scored =
      <({LocalSuggestionEntry entry, int tier, int rawPrefixBias, int idx})>[];

  for (var i = 0; i < index.length; i++) {
    final entry = index[i];
    final isRawPrefix = entry.lowerText.startsWith(lowerQuery);
    final isFoldedPrefix = entry.foldedText.startsWith(foldedQuery);
    final isWordPrefix = entry.foldedTokens.any(
      (token) => token.startsWith(foldedQuery),
    );

    int? tier;
    if (isRawPrefix || isFoldedPrefix) {
      tier = 0;
    } else if (isWordPrefix) {
      tier = 1;
    } else if (queryTokens.length > 1 &&
        queryTokens.every(
          (qt) =>
              entry.foldedTokens.any((et) => et.startsWith(qt)) ||
              entry.foldedText.contains(qt),
        )) {
      tier = 2;
    } else if (foldedQuery.length >= 3 &&
        entry.foldedText.contains(foldedQuery)) {
      tier = 3;
    }

    if (tier != null) {
      scored.add((
        entry: entry,
        tier: tier,
        rawPrefixBias: isRawPrefix ? 0 : 1,
        idx: i,
      ));
    }
  }

  scored.sort((a, b) {
    final tierCmp = a.tier.compareTo(b.tier);
    if (tierCmp != 0) return tierCmp;
    final priorityCmp = a.entry.priority.compareTo(b.entry.priority);
    if (priorityCmp != 0) return priorityCmp;
    final rawCmp = a.rawPrefixBias.compareTo(b.rawPrefixBias);
    if (rawCmp != 0) return rawCmp;
    return a.idx.compareTo(b.idx);
  });

  return [
    for (final hit in scored.take(limit))
      (query: hit.entry.displayText, source: hit.entry.source),
  ];
}

final RegExp _alphaNumericUnicodePattern = RegExp(
  r'[\p{L}\p{N}]',
  unicode: true,
);
final RegExp _emojiSuggestionPattern = RegExp(
  r'[\u{1F300}-\u{1FAFF}\u{2600}-\u{27BF}]',
  unicode: true,
);
final RegExp _bhojpuriIntentHintPattern = RegExp(
  r'\b(bhojpu\w*|khesar\w*|nirahua|amrapali|magahi|maithili|khortha|chhath)\b',
  caseSensitive: false,
);
final RegExp _foreignIntentHintPattern = RegExp(
  r'\b(english|k-?pop|billboard|spotify|taylor|ariana|weeknd|billie|'
  r'eminem|drake|bieber|sheeran|coldplay|shawn|dua\s*lipa|bruno\s*mars|'
  r'lady\s*gaga|sabrina|kendrick|travis\s*scott|post\s*malone|korean|'
  r'spanish|french)\b',
  caseSensitive: false,
);

final List<({String keyword, RegExp regex})> _junkSuggestionRules = [
  (keyword: 'ringtone', regex: RegExp(r'\bringtones?\b', caseSensitive: false)),
  (
    keyword: 'song maker',
    regex: RegExp(r'\bsong\s+maker\b', caseSensitive: false),
  ),
  (
    keyword: 'song generator',
    regex: RegExp(r'\bsong\s+generator\b', caseSensitive: false),
  ),
  (
    keyword: 'whatsapp status',
    regex: RegExp(r'\bwhatsapp\s+status\b', caseSensitive: false),
  ),
  (
    keyword: 'status video',
    regex: RegExp(r'\bstatus\s+video\b', caseSensitive: false),
  ),
  (keyword: 'karaoke', regex: RegExp(r'\bkaraoke\b', caseSensitive: false)),
  (keyword: 'reaction', regex: RegExp(r'\breactions?\b', caseSensitive: false)),
  (
    keyword: 'lyrics list',
    regex: RegExp(r'\blyrics\s+list\b', caseSensitive: false),
  ),
];

bool isAllowedRemoteSuggestion(
  String candidate, {
  required String typedQuery,
}) {
  final clean = candidate.trim();
  if (clean.isEmpty) return false;

  final queryClean = typedQuery.trim();
  final queryLower = queryClean.toLowerCase();
  final hasEmojiInQuery = _emojiSuggestionPattern.hasMatch(queryClean);
  if (!hasEmojiInQuery && _emojiSuggestionPattern.hasMatch(clean)) {
    return false;
  }
  if (!hasEmojiInQuery && !_alphaNumericUnicodePattern.hasMatch(clean)) {
    return false;
  }

  for (final rule in _junkSuggestionRules) {
    if (rule.regex.hasMatch(clean) && !queryLower.contains(rule.keyword)) {
      return false;
    }
  }

  final candidateMap = <String, dynamic>{'title': clean};
  final queryMap = <String, dynamic>{'title': queryClean};

  final allowBhojpuri =
      RecommendationEngine.isBhojpuriContent(queryMap) ||
      _bhojpuriIntentHintPattern.hasMatch(queryClean);
  if (!allowBhojpuri && RecommendationEngine.isBhojpuriContent(candidateMap)) {
    return false;
  }

  final allowForeign =
      RecommendationEngine.isExplicitEnglishOrForeignContent(queryMap) ||
      _foreignIntentHintPattern.hasMatch(queryClean);
  if (!allowForeign &&
      RecommendationEngine.isExplicitEnglishOrForeignContent(candidateMap)) {
    return false;
  }

  return true;
}

List<SearchSuggestionEntry> blendSearchSuggestions({
  required String typedQuery,
  required List<LocalSuggestionEntry> localIndex,
  required List<String> remoteSuggestions,
  int maxTotal = maxSearchSuggestions,
  int maxLocal = maxLocalSearchSuggestions,
}) {
  final blended = <SearchSuggestionEntry>[];
  final seenLower = <String>{};

  for (final local in matchLocalSuggestions(
    typedQuery,
    localIndex,
    limit: maxLocal,
  )) {
    final clean = local.query.trim();
    if (clean.isEmpty) continue;
    if (seenLower.add(clean.toLowerCase())) {
      blended.add((query: clean, source: local.source));
      if (blended.length >= maxTotal) return blended;
    }
  }

  for (final remote in remoteSuggestions) {
    final clean = remote.trim();
    if (clean.isEmpty) continue;
    if (!isAllowedRemoteSuggestion(clean, typedQuery: typedQuery)) continue;
    if (seenLower.add(clean.toLowerCase())) {
      blended.add((query: clean, source: SuggestionSource.remote));
      if (blended.length >= maxTotal) break;
    }
  }

  return blended;
}

/// Splits [suggestion] into matched typed prefix + predictive suffix when
/// safe to slice at UTF-16 code unit boundary; returns `null` for fuzzy or
/// Unicode-expanding matches so callers fall back cleanly to neutral text.
({String typedPrefix, String remaining})? splitSuggestionHighlightPrefix(
  String suggestion,
  String typedQuery,
) {
  final currentLower = typedQuery.trimLeft().toLowerCase();
  if (currentLower.isEmpty || currentLower.length > suggestion.length) {
    return null;
  }
  if (!suggestion.toLowerCase().startsWith(currentLower)) {
    return null;
  }
  return (
    typedPrefix: suggestion.substring(0, currentLower.length),
    remaining: suggestion.substring(currentLower.length),
  );
}

// Global ValueNotifier for search history to make it reactive
final ValueNotifier<List> searchHistoryNotifier = ValueNotifier<List>(
  dedupeSearchHistory(
    (Hive.box('user').get('searchHistory', defaultValue: const [])
            as Iterable?) ??
        const [],
  ),
);

// Backward compatibility - keep the global variable for existing code
List get searchHistory => searchHistoryNotifier.value;
set searchHistory(List value) {
  searchHistoryNotifier.value = value;
}

void reloadSearchHistoryFromStorage() {
  searchHistoryNotifier.value = dedupeSearchHistory(
    (Hive.box('user').get('searchHistory', defaultValue: const [])
            as Iterable?) ??
        const [],
  );
}

// ─── Mood Chip definitions ───
const List<Map<String, String>> _moodChips = [
  {'label': 'Sad', 'query': 'sad songs hindi'},
  {'label': 'Punjabi', 'query': 'punjabi hit songs'},
  {'label': 'Haryanvi', 'query': 'haryanvi hit songs'},
  {'label': 'Slowed & Reverb', 'query': 'hindi slowed and reverb songs'},
  {'label': 'Motivational', 'query': 'hindi motivational songs'},
  {'label': 'Bollywood', 'query': 'bollywood hits'},
  {'label': 'Drive', 'query': 'punjabi hindi drive songs'},
  {'label': 'Bhakti', 'query': 'bhakti songs hindi'},
];

/// Interleaves 1 then 2 playlists after every [chunkSize] songs for search `'All'`.
List<({bool isPlaylist, int index})> buildInterleavedSongPlaylistOrder({
  required int songCount,
  required int playlistCount,
  int chunkSize = 4,
}) {
  final items = <({bool isPlaylist, int index})>[];
  var nextPlaylist = 0;
  var batch = 0;

  for (var i = 0; i < songCount; i++) {
    items.add((isPlaylist: false, index: i));
    if ((i + 1) % chunkSize == 0 && nextPlaylist < playlistCount) {
      final takeCount = batch.isEven ? 1 : 2;
      for (var j = 0; j < takeCount && nextPlaylist < playlistCount; j++) {
        items.add((isPlaylist: true, index: nextPlaylist));
        nextPlaylist++;
      }
      batch++;
    }
  }
  return items;
}

class _SearchPageState extends State<SearchPage> {
  final TextEditingController _searchBar = TextEditingController();
  final FocusNode _inputNode = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _fetchingSongs = ValueNotifier(false);
  final ValueNotifier<bool> _loadingMoreSongsNotifier = ValueNotifier(false);
  dynamic _songsNextPage;
  int _searchSessionToken = 0;
  final Set<String> _loadedSongIds = {};
  List<({bool isPlaylist, int index})> _cachedInterleavedItems = const [];
  int _cachedNextPlaylistIndex = 0;
  int maxSongsInList = 15;
  List<dynamic> _songsSearchResult = [];
  List<Map<String, dynamic>> _artistsSearchResult = [];
  List<dynamic> _albumsSearchResult = [];
  List<dynamic> _playlistsSearchResult = [];
  final ValueNotifier<List<SearchSuggestionEntry>> _suggestionsNotifier =
      ValueNotifier<List<SearchSuggestionEntry>>(const []);
  List<LocalSuggestionEntry> _localIndex = const [];
  Timer? _debounce;
  int _latestSuggestionRequest = 0;

  // Search Stack (Industry back navigation)
  final List<String> _searchStack = [];
  bool _isHandlingBack = false;

  // Search filters
  final List<Map<String, String>> _searchFilters = [
    {'label': 'All', 'value': 'All'},
    {'label': 'Songs', 'value': 'Songs'},
    {'label': 'Artists', 'value': 'Artists'},
    {'label': 'Albums', 'value': 'Albums'},
    {'label': 'Playlists', 'value': 'Playlists'},
  ];
  String _activeFilter = 'All';

  // Smart recommendations
  List<dynamic> _recommendations = [];
  bool _isLoadingRecommendations = true;
  final ValueNotifier<bool> _loadingMoreRecommendationsNotifier = ValueNotifier(
    false,
  );
  final Set<String> _loadedRecommendationIds = {};
  final Set<String> _usedRecommendationSeedIds = {};
  dynamic _recommendationsSearchCursor;
  int _recommendationsQueryIndex = 0;
  bool _hasMoreRecommendations = true;

  // History visibility (Google-style: show only on focus)
  bool _isHistoryVisible = false;

  @override
  void initState() {
    super.initState();
    _rebuildLocalIndex();
    searchHistoryNotifier.addListener(_rebuildLocalIndex);
    userLikedSongsList.addListener(_rebuildLocalIndex);
    userRecentlyPlayed.addListener(_rebuildLocalIndex);
    userOfflineSongs.addListener(_rebuildLocalIndex);
    _inputNode.addListener(_onFocusChange);
    _scrollController.addListener(_onScroll);
    searchTabReselectNotifier.addListener(_onReselectTab);
    _loadRecommendations();
  }

  void _rebuildLocalIndex() {
    _localIndex = buildLocalSuggestionIndex(
      searchHistory: searchHistoryNotifier.value,
      topAffinityArtists: tasteProfileService.topAffinityArtists(),
      likedSongs: userLikedSongsList.value,
      recentlyPlayed: userRecentlyPlayed.value,
      offlineSongs: userOfflineSongs.value,
    );
  }

  bool _listContentsEqual(List a, List b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _updateSuggestions(List<SearchSuggestionEntry> next) {
    final prev = _suggestionsNotifier.value;
    if (prev.isEmpty && next.isEmpty) return;
    final wasEmpty = prev.isEmpty;
    _suggestionsNotifier.value = next;
    if (mounted && wasEmpty != next.isEmpty) {
      setState(() {});
    }
  }

  void _clearSearchSession({bool clearText = false, bool resetFilter = true}) {
    if (clearText) {
      _searchBar.clear();
    }
    _debounce?.cancel();
    _latestSuggestionRequest++;
    _searchSessionToken++;
    _fetchingSongs.value = false;
    _loadingMoreSongsNotifier.value = false;
    _songsSearchResult = [];
    _artistsSearchResult = [];
    _albumsSearchResult = [];
    _playlistsSearchResult = [];
    _loadedSongIds.clear();
    _songsNextPage = null;
    if (resetFilter) {
      _activeFilter = 'All';
    }
    _rebuildInterleavedOrder();
    _suggestionsNotifier.value = const [];
    if (mounted) {
      setState(() {});
    }
  }

  void _onSearchQueryChanged(String value) {
    _debounce?.cancel();
    final requestId = ++_latestSuggestionRequest;
    final trimmed = value.trim();

    if (trimmed.isEmpty) {
      _clearSearchSession();
      return;
    }

    final localHits = matchLocalSuggestions(trimmed, _localIndex);
    _updateSuggestions(localHits);

    if (trimmed.length < 2) return;

    _debounce = Timer(const Duration(milliseconds: 220), () async {
      final remoteSuggestions = await getSearchSuggestions(trimmed);
      if (!mounted ||
          requestId != _latestSuggestionRequest ||
          _searchBar.text.trim() != trimmed) {
        return;
      }

      final blended = blendSearchSuggestions(
        typedQuery: trimmed,
        localIndex: _localIndex,
        remoteSuggestions: remoteSuggestions,
      );
      _updateSuggestions(blended);
    });
  }

  void _populateQuery(String q) {
    final trimmed = q.trim();
    _searchBar.value = TextEditingValue(
      text: trimmed,
      selection: TextSelection.collapsed(offset: trimmed.length),
    );
    _inputNode.requestFocus();
    _onSearchQueryChanged(trimmed);
  }

  void _rebuildInterleavedOrder() {
    final songsCount = _songsSearchResult.length;
    final playlistsCount = _playlistsSearchResult.length > maxSongsInList
        ? maxSongsInList
        : _playlistsSearchResult.length;
    final effectivePlaylistsCount =
        _activeFilter == 'All' ? playlistsCount : 0;
    _cachedInterleavedItems = buildInterleavedSongPlaylistOrder(
      songCount: songsCount,
      playlistCount: effectivePlaylistsCount,
    );
    var maxPlaylistIdx = -1;
    for (final entry in _cachedInterleavedItems) {
      if (entry.isPlaylist && entry.index > maxPlaylistIdx) {
        maxPlaylistIdx = entry.index;
      }
    }
    _cachedNextPlaylistIndex = maxPlaylistIdx + 1;
  }

  void _onReselectTab() {
    if (mounted) {
      _clearSearchSession(clearText: true);
      _inputNode.unfocus();
    }
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 350) {
      if (_hasSearchResults) {
        _loadMoreSongs();
      } else if (_suggestionsNotifier.value.isEmpty &&
          !_isLoadingRecommendations) {
        _loadMoreRecommendations();
      }
    }
  }

  Future<void> _loadMoreSongs() async {
    if (_loadingMoreSongsNotifier.value ||
        _songsNextPage == null ||
        (_activeFilter != 'Songs' && _activeFilter != 'All')) {
      return;
    }

    final sessionToken = _searchSessionToken;
    _loadingMoreSongsNotifier.value = true;

    try {
      final results = await fetchNextSongsList(_songsNextPage);
      if (!mounted || sessionToken != _searchSessionToken) return;

      final rawNextSongs = results['songs'] as List<dynamic>? ?? const [];
      final newSongs = <dynamic>[];
      for (final song in rawNextSongs) {
        final id = song is Map ? (song['ytid']?.toString().trim() ?? '') : '';
        if (id.isEmpty || _loadedSongIds.add(id)) {
          newSongs.add(song);
        }
      }

      if (mounted && sessionToken == _searchSessionToken) {
        setState(() {
          if (newSongs.isNotEmpty) {
            _songsSearchResult.addAll(newSongs);
          }
          _songsNextPage = results['nextPage'];
          _rebuildInterleavedOrder();
        });
      }
    } finally {
      if (mounted && sessionToken == _searchSessionToken) {
        _loadingMoreSongsNotifier.value = false;
      }
    }
  }

  void _onFocusChange() {
    if (mounted) {
      setState(() {
        _isHistoryVisible = _inputNode.hasFocus;
      });
    }
  }

  Future<void> _loadRecommendations() async {
    try {
      final results = await getRecommendedSongs();
      if (mounted) {
        setState(() {
          _recommendations = List<dynamic>.from(results);
          _loadedRecommendationIds
            ..clear()
            ..addAll(
              _recommendations
                  .whereType<Map>()
                  .map((s) => s['ytid']?.toString().trim() ?? '')
                  .where((id) => id.isNotEmpty),
            );
          _usedRecommendationSeedIds.clear();
          _recommendationsSearchCursor = null;
          _recommendationsQueryIndex = 0;
          _hasMoreRecommendations = true;
          _isLoadingRecommendations = false;
        });
        if (results.isNotEmpty) {
          unawaited(
            audioHandler.warmUpCandidateSongs(
              results,
              urlCount: 3,
              prebufferCount: 1,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingRecommendations = false;
        });
      }
    }
  }

  Future<void> _loadMoreRecommendations() async {
    if (_loadingMoreRecommendationsNotifier.value ||
        !_hasMoreRecommendations ||
        _isLoadingRecommendations) {
      return;
    }

    _loadingMoreRecommendationsNotifier.value = true;
    try {
      final result = await getMoreRecommendedSongs(
        excludeYtIds: _loadedRecommendationIds,
        usedSeedIds: _usedRecommendationSeedIds,
        currentRecommendations: _recommendations,
        searchCursor: _recommendationsSearchCursor,
        queryIndex: _recommendationsQueryIndex,
      );
      if (!mounted) return;

      final rawNext = result['songs'] as List<dynamic>? ?? const [];
      final newSongs = <dynamic>[];
      for (final song in rawNext) {
        final id = song is Map ? (song['ytid']?.toString().trim() ?? '') : '';
        if (id.isNotEmpty && _loadedRecommendationIds.add(id)) {
          newSongs.add(song);
        }
      }

      setState(() {
        if (newSongs.isNotEmpty) {
          _recommendations.addAll(newSongs);
        }
        final used = result['usedSeedIds'];
        if (used is Iterable) {
          _usedRecommendationSeedIds.addAll(used.map((e) => e.toString()));
        }
        _recommendationsSearchCursor = result['nextSearchCursor'];
        _recommendationsQueryIndex =
            (result['nextQueryIndex'] as int?) ?? _recommendationsQueryIndex;
        _hasMoreRecommendations = (result['hasMore'] as bool?) ?? false;
      });
    } finally {
      if (mounted) {
        _loadingMoreRecommendationsNotifier.value = false;
      }
    }
  }

  Future<void> _submitSearch([String? query]) async {
    if (query != null) {
      final trimmed = query.trim();
      _searchBar.value = TextEditingValue(
        text: trimmed,
        selection: TextSelection.collapsed(offset: trimmed.length),
      );
    }

    _latestSuggestionRequest++;
    _debounce?.cancel();
    _updateSuggestions(const []);

    await search();
    _inputNode.unfocus();
  }

  @override
  void dispose() {
    searchHistoryNotifier.removeListener(_rebuildLocalIndex);
    userLikedSongsList.removeListener(_rebuildLocalIndex);
    userRecentlyPlayed.removeListener(_rebuildLocalIndex);
    userOfflineSongs.removeListener(_rebuildLocalIndex);
    searchTabReselectNotifier.removeListener(_onReselectTab);
    _inputNode.removeListener(_onFocusChange);
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchBar.dispose();
    _inputNode.dispose();
    _fetchingSongs.dispose();
    _loadingMoreSongsNotifier.dispose();
    _loadingMoreRecommendationsNotifier.dispose();
    _suggestionsNotifier.dispose();
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> search() async {
    final query = _searchBar.text.trim();

    if (query.isEmpty) {
      _clearSearchSession();
      return;
    }

    final sessionToken = ++_searchSessionToken;
    _loadingMoreSongsNotifier.value = false;
    _fetchingSongs.value = true;

    if (!_isHandlingBack) {
      if (_searchStack.isEmpty ||
          _searchStack.last.toLowerCase() != query.toLowerCase()) {
        _searchStack.add(query);
      }
    }
    _isHandlingBack = false;

    final updatedHistory = dedupeSearchHistory([
      query,
      ...searchHistoryNotifier.value,
    ]);
    if (!_listContentsEqual(searchHistoryNotifier.value, updatedHistory)) {
      searchHistoryNotifier.value = updatedHistory;
      unawaited(addOrUpdateData<List>('user', 'searchHistory', updatedHistory));
    }

    try {
      final results = await Future.wait<dynamic>([
        fetchSongsListWithPagination(query).timeout(
          const Duration(seconds: 8),
          onTimeout: () => {'songs': <dynamic>[], 'nextPage': null},
        ),
        searchArtists(query).timeout(
          const Duration(seconds: 4),
          onTimeout: () => <Map<String, dynamic>>[],
        ),
        Future.value(<dynamic>[]),
        getPlaylists(query: query).timeout(
          const Duration(seconds: 10),
          onTimeout: () => <dynamic>[],
        ),
      ]);

      if (sessionToken != _searchSessionToken) {
        return;
      }

      final songData = results[0] as Map<String, dynamic>;
      _songsSearchResult = List<dynamic>.from(songData['songs'] ?? []);
      _songsNextPage = songData['nextPage'];

      _artistsSearchResult = (results[1] as List)
          .whereType<Map>()
          .map(Map<String, dynamic>.from)
          .toList();
      if (_songsSearchResult.isEmpty && _artistsSearchResult.isNotEmpty) {
        _songsSearchResult = await _fetchSongsForResolvedArtist(query);
        if (!mounted || sessionToken != _searchSessionToken) return;
      }
      _loadedSongIds
        ..clear()
        ..addAll(
          _songsSearchResult
              .whereType<Map>()
              .map((s) => s['ytid']?.toString().trim() ?? '')
              .where((id) => id.isNotEmpty),
        );
      _albumsSearchResult = results[2];
      _playlistsSearchResult = results[3];
      _rebuildInterleavedOrder();
      if (_songsSearchResult.isNotEmpty) {
        unawaited(
          audioHandler.warmUpCandidateSongs(
            _songsSearchResult,
            urlCount: 3,
            prebufferCount: 1,
          ),
        );
      }
    } catch (e, stackTrace) {
      logger.log(
        'Error while searching online songs',
        error: e,
        stackTrace: stackTrace,
      );
    } finally {
      if (mounted && sessionToken == _searchSessionToken) {
        _fetchingSongs.value = false;
        setState(() {});
      }
    }
  }

  Future<List<dynamic>> _fetchSongsForResolvedArtist(String query) async {
    final artistName = _artistsSearchResult.first['title']?.toString().trim();
    if (artistName == null || artistName.isEmpty) return [];

    final fallbackQueries = <String>{
      if (artistName.toLowerCase() != query.trim().toLowerCase()) artistName,
      '$artistName songs',
      '$artistName music',
    };

    for (final fallbackQuery in fallbackQueries) {
      final songs = await fetchSongsList(fallbackQuery);
      if (songs.isNotEmpty) return songs;
    }

    return [];
  }

  bool get _hasSearchResults =>
      _songsSearchResult.isNotEmpty ||
      _artistsSearchResult.isNotEmpty ||
      _albumsSearchResult.isNotEmpty ||
      _playlistsSearchResult.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final primaryColor = Theme.of(context).colorScheme.primary;
    final colorScheme = Theme.of(context).colorScheme;

    return PopScope(
      canPop:
          _searchStack.isEmpty &&
          _suggestionsNotifier.value.isEmpty &&
          !_inputNode.hasFocus,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;

        if (_inputNode.hasFocus || _suggestionsNotifier.value.isNotEmpty) {
          _inputNode.unfocus();
          _debounce?.cancel();
          _latestSuggestionRequest++;
          if (_suggestionsNotifier.value.isNotEmpty) {
            _suggestionsNotifier.value = const [];
          }
          setState(() {});
          return;
        }

        if (_searchStack.isNotEmpty) {
          _searchStack.removeLast(); // Remove current search
          if (_searchStack.isNotEmpty) {
            _isHandlingBack = true;
            final previous = _searchStack.last;
            _searchBar.value = TextEditingValue(
              text: previous,
              selection: TextSelection.collapsed(offset: previous.length),
            );
            unawaited(search());
          } else {
            _clearSearchSession(clearText: true);
          }
        }
      },
      child: Scaffold(
        body: SafeArea(
        child: GestureDetector(
          onTap: _inputNode.unfocus,
          behavior: HitTestBehavior.translucent,
          child: CustomScrollView(
            controller: _scrollController,
            slivers: [
              SliverPadding(
                padding: commonSingleChildScrollViewPadding,
                sliver: SliverMainAxisGroup(
                  slivers: <Widget>[
                    // ─── Search Bar ───
                    SliverToBoxAdapter(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          final isWide = constraints.maxWidth > 600;
                          final bar = ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: isWide ? 600 : double.infinity,
                            ),
                            child: CustomSearchBar(
                              loadingProgressNotifier: _fetchingSongs,
                              controller: _searchBar,
                              focusNode: _inputNode,
                              labelText: '${context.l10n!.search}...',
                              onChanged: _onSearchQueryChanged,
                              onSubmitted: (String value) {
                                _submitSearch();
                              },
                            ),
                          );
                          if (isWide) {
                            return Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [bar],
                            );
                          } else {
                            return bar;
                          }
                        },
                      ),
                    ),

                    // ─── Main Content Area ───
                    if (_suggestionsNotifier.value.isNotEmpty ||
                        _hasSearchResults) ...[
                      if (_hasSearchResults)
                        SliverToBoxAdapter(
                          child: _buildSearchFilters(colorScheme),
                        ),
                      SliverToBoxAdapter(
                        child: ValueListenableBuilder<List<SearchSuggestionEntry>>(
                          valueListenable: _suggestionsNotifier,
                          builder: (context, suggestions, _) {
                            if (suggestions.isEmpty) {
                              return const SizedBox.shrink();
                            }
                            return _buildSuggestionsList(
                              suggestions,
                              colorScheme,
                            );
                          },
                        ),
                      ),
                      if (_hasSearchResults)
                        ..._buildSearchResultSlivers(context, primaryColor),
                    ] else
                      ..._buildHomeContentSlivers(
                        context,
                        primaryColor,
                        colorScheme,
                      ),
                    const SliverMiniPlayerBottomSpace(),
                  ],
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  // ─── Search Filters (Categories) ───
  Widget _buildSearchFilters(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: SizedBox(
        height: 36,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _searchFilters.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final filter = _searchFilters[index];
            final isSelected = _activeFilter == filter['value'];
            
            return ActionChip(
              label: Text(
                filter['label']!,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                  color: isSelected ? colorScheme.onPrimary : colorScheme.onSurface,
                ),
              ),
              backgroundColor: isSelected ? colorScheme.primary : colorScheme.surfaceContainerHigh,
              side: BorderSide(
                color: isSelected ? Colors.transparent : colorScheme.primary.withValues(alpha: 0.2),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              onPressed: () {
                setState(() {
                  _activeFilter = filter['value']!;
                  _rebuildInterleavedOrder();
                });
                _inputNode.unfocus();
              },
            );
          },
        ),
      ),
    );
  }

  // ─── Suggestions List (while typing) ───
  Widget _buildSuggestionsList(
    List<SearchSuggestionEntry> suggestions,
    ColorScheme colorScheme,
  ) {
    final currentText = _searchBar.text;

    return Column(
      children: [
        for (var index = 0; index < suggestions.length; index++)
          Builder(
            builder: (context) {
              final entry = suggestions[index];
              final query = entry.query;
              final highlight = splitSuggestionHighlightPrefix(
                query,
                currentText,
              );

              final Widget titleWidget;
              if (highlight != null) {
                titleWidget = Text.rich(
                  TextSpan(
                    text: highlight.typedPrefix,
                    style: TextStyle(
                      color: colorScheme.onSurfaceVariant,
                      fontSize: 16,
                    ),
                    children: [
                      TextSpan(
                        text: highlight.remaining,
                        style: TextStyle(
                          color: colorScheme.onSurface,
                          fontWeight: FontWeight.bold,
                          fontSize: 16,
                        ),
                      ),
                    ],
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                );
              } else {
                titleWidget = Text(
                  query,
                  style: TextStyle(color: colorScheme.onSurface, fontSize: 16),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                );
              }

              final leadingIcon = switch (entry.source) {
                SuggestionSource.history => FluentIcons.history_24_regular,
                SuggestionSource.library => FluentIcons.music_note_1_24_regular,
                SuggestionSource.remote => FluentIcons.search_24_regular,
              };

              return ListTile(
                leading: Icon(
                  leadingIcon,
                  color: colorScheme.onSurfaceVariant,
                  size: 22,
                ),
                title: titleWidget,
                trailing: _buildPopulateTrailingButton(query, colorScheme),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                visualDensity: const VisualDensity(vertical: -4),
                dense: true,
                onTap: () async {
                  await _submitSearch(query);
                },
              );
            },
          ),
      ],
    );
  }

  // ─── Home Content (no search results, empty search bar) ───
  List<Widget> _buildHomeContentSlivers(
    BuildContext context,
    Color primaryColor,
    ColorScheme colorScheme,
  ) {
    return [
      SliverToBoxAdapter(
        child: Column(
          key: const ValueKey('home-content-header'),
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // ─── Compact Google-style History Dropdown (only on focus) ───
            _buildCompactHistory(colorScheme),

            // ─── Mood & Genre Chips ───
            _buildMoodChips(colorScheme),
          ],
        ),
      ),
      ..._buildRecommendationSlivers(primaryColor),
    ];
  }

  Widget _buildPopulateTrailingButton(String query, ColorScheme colorScheme) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _populateQuery(query),
      child: SizedBox(
        width: 40,
        height: 40,
        child: Center(
          child: Icon(
            FluentIcons.arrow_up_left_24_regular,
            color: colorScheme.onSurfaceVariant,
            size: 22,
          ),
        ),
      ),
    );
  }

  // ─── Compact Search History (Google-style) ───
  Widget _buildCompactHistory(ColorScheme colorScheme) {
    if (!_isHistoryVisible) {
      return const SizedBox.shrink();
    }

    return ListenableBuilder(
      listenable: Listenable.merge([searchHistoryNotifier, _searchBar]),
      builder: (context, _) {
        if (_searchBar.text.trim().isNotEmpty) {
          return const SizedBox.shrink();
        }

        final history = searchHistoryNotifier.value;
        final displayItems = dedupeSearchHistory(history).take(5).toList();
        if (displayItems.isEmpty) {
          return const SizedBox.shrink();
        }

        return AnimatedSize(
          duration: const Duration(milliseconds: 200),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < displayItems.length; i++)
                ListTile(
                  leading: Icon(
                    FluentIcons.history_24_regular,
                    color: colorScheme.onSurfaceVariant,
                    size: 22,
                  ),
                  title: Text(
                    displayItems[i],
                    style: TextStyle(
                      color: colorScheme.onSurface,
                      fontSize: 16,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: _buildPopulateTrailingButton(
                    displayItems[i],
                    colorScheme,
                  ),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                  visualDensity: const VisualDensity(vertical: -4),
                  dense: true,
                  onTap: () async {
                    await _submitSearch(displayItems[i]);
                  },
                  onLongPress: () async {
                    final confirm = await _showConfirmationDialog(context) ?? false;
                    if (confirm) {
                      final targetLower = displayItems[i].toLowerCase();
                      final updatedHistory = dedupeSearchHistory(
                        history.where(
                          (e) =>
                              e?.toString().trim().toLowerCase() != targetLower,
                        ),
                      );
                      searchHistoryNotifier.value = updatedHistory;
                      unawaited(
                        addOrUpdateData<List>(
                          'user',
                          'searchHistory',
                          updatedHistory,
                        ),
                      );
                    }
                  },
                ),

              // Clear All button
              if (displayItems.length > 2)
                InkWell(
                  onTap: () async {
                    final confirm = await _showConfirmationDialog(context) ?? false;
                    if (confirm) {
                      searchHistoryNotifier.value = [];
                      unawaited(
                        addOrUpdateData<List>('user', 'searchHistory', []),
                      );
                    }
                  },
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          FluentIcons.delete_24_regular,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Clear All',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  // ─── Mood & Genre Chips ───
  Widget _buildMoodChips(ColorScheme colorScheme) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: SizedBox(
        height: 42,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: _moodChips.length,
          separatorBuilder: (_, __) => const SizedBox(width: 8),
          itemBuilder: (context, index) {
            final chip = _moodChips[index];
            return ActionChip(
              label: Text(
                chip['label']!,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: colorScheme.onSurface,
                ),
              ),
              backgroundColor: colorScheme.surfaceContainerHigh,
              side: BorderSide(
                color: const Color(0xFFE11D48).withValues(alpha: 0.3),
              ),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              onPressed: () async {
                await _submitSearch(chip['query'] ?? '');
              },
            );
          },
        ),
      ),
    );
  }

  Widget _buildLoadMoreSliver(
    ValueNotifier<bool> notifier,
    Color primaryColor,
  ) {
    return SliverToBoxAdapter(
      child: ValueListenableBuilder<bool>(
        valueListenable: notifier,
        builder: (_, isLoadingMore, __) {
          if (!isLoadingMore) return const SizedBox.shrink();
          return Padding(
            padding: const EdgeInsets.symmetric(vertical: 20),
            child: Center(
              child: SizedBox(
                height: 30,
                width: 30,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: primaryColor,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  // ─── Smart Recommendations Section ───
  List<Widget> _buildRecommendationSlivers(Color primaryColor) {
    if (_isLoadingRecommendations) {
      return [
        SliverList.builder(
          itemCount: 4,
          itemBuilder: (_, __) => const SongBarSkeleton(),
        ),
      ];
    }

    if (_recommendations.isEmpty) {
      return const [];
    }

    return [
      SliverList.builder(
        itemCount: _recommendations.length,
        itemBuilder: (context, index) => SongBar(
          _recommendations[index],
          true,
          key: listItemKey('rec_song', index, _recommendations[index]),
          showMusicDuration: true,
          backgroundColor: Colors.transparent,
          borderRadius: BorderRadius.zero,
          barPadding: const EdgeInsetsDirectional.symmetric(
            vertical: 8,
            horizontal: 4,
          ),
        ),
      ),
      _buildLoadMoreSliver(_loadingMoreRecommendationsNotifier, primaryColor),
    ];
  }

  Widget _buildSearchPlaylistItem(
    dynamic playlist, {
    required Key key,
    required BorderRadius borderRadius,
  }) {
    return PlaylistBar(
      key: key,
      playlist['title'],
      playlistId: playlist['ytid'],
      playlistArtwork: playlist['image'],
      cubeIcon: FluentIcons.apps_list_24_filled,
      menuIcon: FluentIcons.text_bullet_list_24_regular,
      borderRadius: borderRadius,
    );
  }

  List<Widget> _buildSearchResultSlivers(
    BuildContext context,
    Color primaryColor,
  ) {
    final slivers = <Widget>[];
    final playlistsCount = _playlistsSearchResult.length > maxSongsInList
        ? maxSongsInList
        : _playlistsSearchResult.length;

    // Artists section
    if (_artistsSearchResult.isNotEmpty &&
        (_activeFilter == 'All' || _activeFilter == 'Artists')) {
      final artists = _artistsSearchResult.take(3).toList();
      slivers.add(
        SliverToBoxAdapter(
          child: SectionTitle(
            context.l10n!.artists,
            primaryColor,
            icon: FluentIcons.person_24_filled,
          ),
        ),
      );
      slivers.add(
        SliverList.builder(
          itemCount: artists.length,
          itemBuilder: (context, index) {
            final artist = Map<String, dynamic>.from(artists[index]);
            final artistId =
                artist['ytid']?.toString() ?? artist['title']?.toString() ?? '';
            if (artistId.isEmpty) return const SizedBox.shrink();

            final borderRadius = getItemBorderRadius(index, artists.length);
            return ArtistBar(
              key: listItemKey('search_artist', index, artist),
              artist: artist,
              borderRadius: borderRadius,
              onTap: () {
                context.push(
                  '${NavigationManager.searchPath}/artist/${Uri.encodeComponent(artistId)}',
                  extra: artist,
                );
              },
            );
          },
        ),
      );
    }

    // Songs section (lazily built via SliverList.builder without resetting item state on pagination)
    if (_songsSearchResult.isNotEmpty &&
        (_activeFilter == 'All' || _activeFilter == 'Songs')) {
      slivers.add(
        SliverToBoxAdapter(
          child: SectionTitle(
            context.l10n!.songs,
            primaryColor,
            icon: FluentIcons.music_note_1_24_filled,
          ),
        ),
      );

      final interleavedItems = _cachedInterleavedItems;
      slivers.add(
        SliverList.builder(
          itemCount: interleavedItems.length,
          itemBuilder: (context, idx) {
            final item = interleavedItems[idx];
            if (item.isPlaylist) {
              if (item.index >= _playlistsSearchResult.length) {
                return const SizedBox.shrink();
              }
              final playlist = _playlistsSearchResult[item.index];
              return _buildSearchPlaylistItem(
                playlist,
                key: listItemKey('search_song_playlist', item.index, playlist),
                borderRadius: BorderRadius.zero,
              );
            }
            if (item.index >= _songsSearchResult.length) {
              return const SizedBox.shrink();
            }
            final song = _songsSearchResult[item.index];
            return SongBar(
              song,
              true,
              key: listItemKey('search_song', item.index, song),
              showMusicDuration: true,
              backgroundColor: Colors.transparent,
              borderRadius: BorderRadius.zero,
              barPadding: const EdgeInsetsDirectional.symmetric(
                vertical: 8,
                horizontal: 4,
              ),
            );
          },
        ),
      );

      slivers.add(
        _buildLoadMoreSliver(_loadingMoreSongsNotifier, primaryColor),
      );
    }

    // Albums section
    if (_albumsSearchResult.isNotEmpty &&
        (_activeFilter == 'All' || _activeFilter == 'Albums')) {
      final albumsCount = _albumsSearchResult.length > maxSongsInList
          ? maxSongsInList
          : _albumsSearchResult.length;
      slivers.add(
        SliverToBoxAdapter(
          child: SectionTitle(
            context.l10n!.albums,
            primaryColor,
            icon: FluentIcons.album_24_filled,
          ),
        ),
      );
      slivers.add(
        SliverList.builder(
          itemCount: albumsCount,
          itemBuilder: (context, index) {
            final playlist = _albumsSearchResult[index];
            final borderRadius = getItemBorderRadius(index, albumsCount);

            return PlaylistBar(
              key: listItemKey('search_album', index, playlist),
              playlist['title'],
              playlistId: playlist['ytid'],
              playlistArtwork: playlist['image'],
              cubeIcon: FluentIcons.cd_16_filled,
              isAlbum: true,
              borderRadius: borderRadius,
            );
          },
        ),
      );
    }

    // Playlists section
    if (_playlistsSearchResult.isNotEmpty &&
        (_activeFilter == 'All' || _activeFilter == 'Playlists')) {
      final playlistStartIndex =
          _activeFilter == 'All' ? _cachedNextPlaylistIndex : 0;
      final remainingPlaylistsCount = playlistsCount - playlistStartIndex;
      if (remainingPlaylistsCount > 0) {
        slivers.add(
          SliverToBoxAdapter(
            child: SectionTitle(
              context.l10n!.playlists,
              primaryColor,
              icon: FluentIcons.text_bullet_list_24_filled,
            ),
          ),
        );
        slivers.add(
          SliverList.builder(
            itemCount: remainingPlaylistsCount,
            itemBuilder: (context, offset) {
              final index = playlistStartIndex + offset;
              final playlist = _playlistsSearchResult[index];
              final isLast = index == playlistsCount - 1;
              final borderRadius = getItemBorderRadius(
                offset,
                remainingPlaylistsCount,
              );

              return Padding(
                padding:
                    isLast ? commonListViewBottomPadding : EdgeInsets.zero,
                child: _buildSearchPlaylistItem(
                  playlist,
                  key: listItemKey('search_playlist', index, playlist),
                  borderRadius: borderRadius,
                ),
              );
            },
          ),
        );
      }
    }

    return slivers;
  }

  Future<bool?> _showConfirmationDialog(BuildContext context) {
    return showDialog<bool>(
      context: context,
      builder: (BuildContext context) {
        return ConfirmationDialog(
          confirmationMessage: context.l10n!.removeSearchQueryQuestion,
          submitMessage: context.l10n!.confirm,
          onCancel: () {
            Navigator.of(context).pop(false);
          },
          onSubmit: () {
            Navigator.of(context).pop(true);
          },
        );
      },
    );
  }
}

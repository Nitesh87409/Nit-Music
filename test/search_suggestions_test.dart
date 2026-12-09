import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/screens/search_page.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/widgets/custom_search_bar.dart';
import 'package:youtube_music_explode_dart/youtube_music_explode_dart.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('nit_music_suggest_test_');
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox('settings'),
      Hive.openBox('user'),
      Hive.openBox('userNoBackup'),
      Hive.openBox('cache'),
    ]);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('MusicClient.parseSearchSuggestionsResponse', () {
    test(
      'parses searchSuggestionRenderer runs, ignores entity renderers and dedupes case-insensitively',
      () {
        final payload = <String, dynamic>{
          'contents': [
            {
              'searchSuggestionsSectionRenderer': {
                'contents': [
                  {
                    'searchSuggestionRenderer': {
                      'suggestion': {
                        'runs': [
                          {'text': 'ari', 'bold': true},
                          {'text': 'jit singh'},
                        ],
                      },
                    },
                  },
                  {
                    'searchSuggestionRenderer': {
                      'suggestion': {
                        'runs': [
                          {'text': 'Arijit Singh'},
                        ],
                      },
                    },
                  },
                  {
                    'searchSuggestionRenderer': {
                      'suggestion': {
                        'runs': [
                          {'text': '   '},
                        ],
                      },
                    },
                  },
                  {
                    'searchSuggestionRenderer': {
                      'suggestion': {
                        'runs': [
                          {'text': 'ari', 'bold': true},
                          {'text': 'jit singh sad songs'},
                        ],
                      },
                    },
                  },
                ],
              },
            },
            {
              'searchSuggestionsSectionRenderer': {
                'contents': [
                  {
                    'musicResponsiveListItemRenderer': {
                      'flexColumns': [
                        {
                          'musicResponsiveListItemFlexColumnRenderer': {
                            'text': {
                              'runs': [
                                {'text': 'Arijit Singh Artist Shortcut'},
                              ],
                            },
                          },
                        },
                      ],
                    },
                  },
                ],
              },
            },
          ],
        };

        final parsed = MusicClient.parseSearchSuggestionsResponse(payload);
        expect(parsed, ['arijit singh', 'arijit singh sad songs']);
      },
    );

    test('returns empty list on empty or missing payload sections', () {
      expect(MusicClient.parseSearchSuggestionsResponse({}), isEmpty);
      expect(
        MusicClient.parseSearchSuggestionsResponse({'contents': []}),
        isEmpty,
      );
    });
  });

  group('getSearchSuggestions cache, min length & fallback', () {
    setUp(clearSearchSuggestionsCache);

    test('skips remote calls when trimmed query length < 2', () async {
      var primaryCalls = 0;
      var fallbackCalls = 0;

      for (final shortQuery in ['', '   ', 'a', ' s ']) {
        final result = await getSearchSuggestions(
          shortQuery,
          fetchPrimary: (_) async {
            primaryCalls++;
            return ['should not run'];
          },
          fetchFallback: (_) async {
            fallbackCalls++;
            return ['should not run'];
          },
        );
        expect(result, isEmpty);
      }

      expect(primaryCalls, 0);
      expect(fallbackCalls, 0);
    });

    test('uses primary YTM results and caches by trimmed lowercase query for 3m TTL', () async {
      var primaryCalls = 0;
      var fallbackCalls = 0;
      var now = DateTime(2026, 12, 9, 10);

      final first = await getSearchSuggestions(
        '  Arijit  ',
        clock: () => now,
        fetchPrimary: (q) async {
          primaryCalls++;
          expect(q, 'Arijit');
          return ['arijit singh', 'arijit singh songs'];
        },
        fetchFallback: (_) async {
          fallbackCalls++;
          return ['fallback'];
        },
      );
      expect(first, ['arijit singh', 'arijit singh songs']);
      expect(primaryCalls, 1);
      expect(fallbackCalls, 0);

      // Hit within 3 minutes with different casing hits LRU cache.
      now = now.add(const Duration(minutes: 2, seconds: 59));
      final second = await getSearchSuggestions(
        'arijit',
        clock: () => now,
        fetchPrimary: (_) async {
          primaryCalls++;
          return ['fresh'];
        },
      );
      expect(second, ['arijit singh', 'arijit singh songs']);
      expect(primaryCalls, 1);

      // At 3 minutes, TTL expires and re-fetches.
      now = now.add(const Duration(seconds: 1));
      final third = await getSearchSuggestions(
        'arijit',
        clock: () => now,
        fetchPrimary: (_) async {
          primaryCalls++;
          return ['arijit singh live'];
        },
      );
      expect(third, ['arijit singh live']);
      expect(primaryCalls, 2);
    });

    test('falls back to general query suggestions only when primary returns empty or throws', () async {
      var fallbackCalls = 0;

      final fromEmpty = await getSearchSuggestions(
        'diljit',
        fetchPrimary: (_) async => const [],
        fetchFallback: (q) async {
          fallbackCalls++;
          return ['diljit dosanjh'];
        },
      );
      expect(fromEmpty, ['diljit dosanjh']);
      expect(fallbackCalls, 1);

      clearSearchSuggestionsCache();
      final fromError = await getSearchSuggestions(
        'sidhu',
        fetchPrimary: (_) async => throw Exception('network'),
        fetchFallback: (_) async {
          fallbackCalls++;
          return ['sidhu moose wala'];
        },
      );
      expect(fromError, ['sidhu moose wala']);
      expect(fallbackCalls, 2);

      // Both failing returns [] cleanly and does not cache empty results.
      clearSearchSuggestionsCache();
      final bothFail = await getSearchSuggestions(
        'karan',
        fetchPrimary: (_) async => throw Exception('primary fail'),
        fetchFallback: (_) async => throw Exception('fallback fail'),
      );
      expect(bothFail, isEmpty);

      final retried = await getSearchSuggestions(
        'karan',
        fetchPrimary: (_) async => ['karan aujla'],
      );
      expect(retried, ['karan aujla']);
    });

    test('evicts least-recently-used entry past 64 cached queries', () async {
      var fetchCount = 0;
      final baseTime = DateTime(2026, 12, 9, 12);

      for (var i = 0; i < 64; i++) {
        await getSearchSuggestions(
          'query_$i',
          clock: () => baseTime,
          fetchPrimary: (q) async {
            fetchCount++;
            return [q];
          },
        );
      }
      expect(fetchCount, 64);

      // Touch query_0 so query_1 becomes the LRU item.
      await getSearchSuggestions(
        'query_0',
        clock: () => baseTime,
        fetchPrimary: (q) async {
          fetchCount++;
          return [q];
        },
      );
      expect(fetchCount, 64);

      // Inserting query_64 should evict query_1, not query_0.
      await getSearchSuggestions(
        'query_64',
        clock: () => baseTime,
        fetchPrimary: (q) async {
          fetchCount++;
          return [q];
        },
      );
      expect(fetchCount, 65);

      await getSearchSuggestions(
        'query_0',
        clock: () => baseTime,
        fetchPrimary: (q) async {
          fetchCount++;
          return [q];
        },
      );
      expect(fetchCount, 65); // Still cached!

      await getSearchSuggestions(
        'query_1',
        clock: () => baseTime,
        fetchPrimary: (q) async {
          fetchCount++;
          return [q];
        },
      );
      expect(fetchCount, 66); // Was evicted!
    });
  });

  group('Indic Roman folding & local pre-normalized index', () {
    test('foldIndicRoman normalizes Hinglish vowel, consonant, double-char and slowed & reverb variants', () {
      expect(foldIndicRoman('Guzaarish'), foldIndicRoman('Goozarish'));
      expect(foldIndicRoman('Guzaarish'), foldIndicRoman('Gujarish'));
      expect(foldIndicRoman('Phir Bhi'), foldIndicRoman('Fir Bhi'));
      expect(foldIndicRoman('Bewafa'), foldIndicRoman('Bevaafa'));
      expect(foldIndicRoman('Mohabbat'), foldIndicRoman('Mohabat'));
      expect(foldIndicRoman('Channa Mereya'), foldIndicRoman('Chana Mereya'));
      expect(foldIndicRoman('Aashiqui'), foldIndicRoman('Ashiqui'));
      expect(
        foldIndicRoman('Tera Fitoor Slowed & Reverb'),
        foldIndicRoman('Tera Fitoor slowed + reverb'),
      );
      expect(
        foldIndicRoman('Hindi Slowed and Reverb'),
        foldIndicRoman('Hindi Slowed & Reverb'),
      );
    });

    test('matches local index synchronously prioritizing history over library and folding typos', () {
      final index = buildLocalSuggestionIndex(
        searchHistory: ['  apna bana le  ', 'arijit singh', 'Apna Bana Le'],
        topAffinityArtists: [
          {'name': 'Arijit Singh', 'key': 'arijit singh'},
          {'name': 'Sidhu Moose Wala', 'key': 'sidhu moose wala'},
        ],
        likedSongs: [
          {'title': 'Guzaarish', 'artist': 'Javed Ali'},
          {'title': 'Agar Tum Saath Ho', 'artist': 'Alka Yagnik & Arijit Singh'},
        ],
        recentlyPlayed: [
          {'title': 'Tera Fitoor (Slowed & Reverb)', 'artist': 'Arijit Singh'},
        ],
        offlineSongs: [
          {'title': '295', 'artist': 'Sidhu Moose Wala'},
        ],
      );

      final hitsForA = matchLocalSuggestions('a', index, limit: 3);
      expect(hitsForA.length, 3);
      expect(hitsForA[0].query, 'apna bana le');
      expect(hitsForA[0].source, SuggestionSource.history);
      expect(hitsForA[1].query, 'arijit singh');
      expect(hitsForA[1].source, SuggestionSource.history);
      expect(hitsForA[2].source, SuggestionSource.library);

      // Single-char query must not match unrelated mid-word substrings like '295'.
      expect(hitsForA.any((e) => e.query == '295'), isFalse);

      // Hinglish spelling variant hits Guzaarish locally.
      final hitsForGujarish = matchLocalSuggestions('gujarish', index);
      expect(hitsForGujarish.map((e) => e.query), contains('Guzaarish'));

      // 'slowed+reverb' matches 'Tera Fitoor (Slowed & Reverb)'.
      final hitsForSlowed = matchLocalSuggestions('slowed+reverb', index);
      expect(
        hitsForSlowed.map((e) => e.query),
        contains('Tera Fitoor (Slowed & Reverb)'),
      );
    });
  });

  group('Taste, Bhojpuri/English, junk filtering & blending', () {
    test('blocks Bhojpuri and Western/English suggestions unless explicitly typed', () {
      expect(
        isAllowedRemoteSuggestion('Pawan Singh Bhojpuri', typedQuery: 'sad'),
        isFalse,
      );
      expect(
        isAllowedRemoteSuggestion(
          'Pawan Singh Bhojpuri',
          typedQuery: 'bhojpuri',
        ),
        isTrue,
      );
      expect(
        isAllowedRemoteSuggestion('Pawan Singh Hit', typedQuery: 'pawan singh'),
        isTrue,
      );

      expect(
        isAllowedRemoteSuggestion('ariana grande', typedQuery: 'ari'),
        isFalse,
      );
      expect(
        isAllowedRemoteSuggestion('ariana grande', typedQuery: 'ariana'),
        isTrue,
      );
      expect(
        isAllowedRemoteSuggestion('taylor swift', typedQuery: 'love'),
        isFalse,
      );
      expect(
        isAllowedRemoteSuggestion('taylor swift', typedQuery: 'taylor'),
        isTrue,
      );
      expect(
        isAllowedRemoteSuggestion('english songs', typedQuery: 'sad'),
        isFalse,
      );
      expect(
        isAllowedRemoteSuggestion('english songs', typedQuery: 'english'),
        isTrue,
      );
      expect(
        isAllowedRemoteSuggestion('arijit singh', typedQuery: 'ari'),
        isTrue,
      );
    });

    test('drops junk suffixes and emoji spam unless explicitly typed', () {
      for (final junk in [
        'kesariya ringtone',
        'slowed reverb song maker',
        'sad song generator',
        'arijit whatsapp status',
        'sad status video',
        'tum hi ho karaoke',
        '295 reaction',
        'diljit lyrics list',
        'sad song 😭😭',
        '😭😭😭',
        '...',
      ]) {
        expect(
          isAllowedRemoteSuggestion(junk, typedQuery: 'sad'),
          isFalse,
          reason: 'Expected "$junk" to be filtered out for typedQuery "sad"',
        );
      }

      // Explicitly typed junk/emoji should remain allowed.
      expect(
        isAllowedRemoteSuggestion(
          'kesariya ringtone',
          typedQuery: 'kesariya ringtone',
        ),
        isTrue,
      );
      expect(
        isAllowedRemoteSuggestion('tum hi ho karaoke', typedQuery: 'karaoke'),
        isTrue,
      );
      expect(
        isAllowedRemoteSuggestion('sad song 😭😭', typedQuery: 'sad 😭'),
        isTrue,
      );
    });

    test('blendSearchSuggestions caps at 6 items, preserves sources and dedupes case-insensitively', () {
      final index = buildLocalSuggestionIndex(
        searchHistory: ['Arijit Singh', 'arijit singh sad', 'apna bana le'],
        topAffinityArtists: [
          {'name': 'Arijit Singh Sad Songs', 'key': 'arijit singh sad songs'},
        ],
        likedSongs: const [],
        recentlyPlayed: const [],
        offlineSongs: const [],
      );

      final blended = blendSearchSuggestions(
        typedQuery: 'ari',
        localIndex: index,
        remoteSuggestions: [
          'arijit singh', // dup with history
          'ariana grande', // foreign blocked
          'arijit singh ringtone', // junk blocked
          'arijit singh lofi',
          'arijit singh romantic songs',
          'arijit singh mashup',
          'arijit singh live',
        ],
      );

      expect(blended.length, 6);
      expect(blended[0], (query: 'Arijit Singh', source: SuggestionSource.history));
      expect(blended[1], (
        query: 'arijit singh sad',
        source: SuggestionSource.history,
      ));
      expect(blended[2], (
        query: 'Arijit Singh Sad Songs',
        source: SuggestionSource.library,
      ));
      expect(blended[3], (query: 'arijit singh lofi', source: SuggestionSource.remote));
      expect(
        blended.map((e) => e.query.toLowerCase()).toSet().length,
        blended.length,
      );
      expect(blended.any((e) => e.query.contains('ariana')), isFalse);
      expect(blended.any((e) => e.query.contains('ringtone')), isFalse);
    });
  });

  group('dedupeSearchHistory', () {
    test('trims, case-insensitively dedupes move-to-top, and caps at 20', () {
      final polluted = [
        '  shyam baba  ',
        'shyam baba',
        'SHYAM BABA ',
        '   ',
        'Diljit Dosanjh',
        'diljit dosanjh',
      ];
      expect(dedupeSearchHistory(polluted), ['shyam baba', 'Diljit Dosanjh']);

      // Simulate move-to-top on new search submit.
      final movedToTop = dedupeSearchHistory(['Diljit Dosanjh', ...polluted]);
      expect(movedToTop, ['Diljit Dosanjh', 'shyam baba']);

      // Cap at 20 entries.
      final many = [for (var i = 0; i < 30; i++) 'query_$i'];
      final capped = dedupeSearchHistory(many);
      expect(capped.length, 20);
      expect(capped.first, 'query_0');
      expect(capped.last, 'query_19');
    });
  });

  group('splitSuggestionHighlightPrefix', () {
    test('splits prefix cleanly and falls back safely on fuzzy or Unicode case-fold expansion', () {
      expect(
        splitSuggestionHighlightPrefix('Arijit Singh', '  ari'),
        (typedPrefix: 'Ari', remaining: 'jit Singh'),
      );
      expect(
        splitSuggestionHighlightPrefix('Guzaarish', 'gujarish'),
        isNull,
      );
      // Turkish capital I-dot expands on toLowerCase() from length 1 to 2.
      expect(
        splitSuggestionHighlightPrefix('\u0130', 'i\u0307'),
        isNull,
      );
      expect(splitSuggestionHighlightPrefix('Arijit Singh', '   '), isNull);
    });
  });

  group('CustomSearchBar widget behavior', () {
    testWidgets('omits dead mic icon and reacts to programmatic text fill + clear button', (
      tester,
    ) async {
      final controller = TextEditingController();
      final focusNode = FocusNode();
      String? lastChanged;
      String? submitted;

      addTearDown(() {
        controller.dispose();
        focusNode.dispose();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CustomSearchBar(
              controller: controller,
              focusNode: focusNode,
              labelText: 'Search...',
              onChanged: (v) => lastChanged = v,
              onSubmitted: (v) => submitted = v,
            ),
          ),
        ),
      );

      // No dead mic icon and no clear X when empty.
      expect(find.byIcon(FluentIcons.mic_24_regular), findsNothing);
      expect(find.byIcon(FluentIcons.dismiss_24_regular), findsNothing);

      // Programmatic fill (like tapping arrow_up_left) shows X immediately.
      controller.value = const TextEditingValue(
        text: 'arijit singh',
        selection: TextSelection.collapsed(offset: 12),
      );
      await tester.pump();
      expect(find.byIcon(FluentIcons.dismiss_24_regular), findsOneWidget);

      // Tapping X clears text and invokes onChanged('').
      await tester.tap(find.byIcon(FluentIcons.dismiss_24_regular));
      await tester.pump();
      expect(controller.text, isEmpty);
      expect(lastChanged, '');
      expect(submitted, isNull);
      expect(find.byIcon(FluentIcons.dismiss_24_regular), findsNothing);
    });
  });
}

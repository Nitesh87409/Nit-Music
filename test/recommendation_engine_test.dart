import 'package:flutter_test/flutter_test.dart';
import 'package:musify/services/recommendation_engine.dart';
import 'package:musify/services/taste_profile_service.dart';
import 'package:youtube_music_explode_dart/youtube_music_explode_dart.dart';

Map<String, dynamic> _song({
  required String id,
  required String title,
  required String artist,
  String? artistId,
  int durationSec = 210,
  bool isLive = false,
  int listeningCount = 0,
}) {
  return <String, dynamic>{
    'ytid': id,
    'id': id,
    'title': title,
    'artist': artist,
    'artistId': artistId,
    'duration': durationSec,
    'isLive': isLive,
    'listeningCount': listeningCount,
  };
}

void main() {
  group('MusicClient.parseRelatedRadioResponse', () {
    late YoutubeMusicExplode ytMusic;

    setUp(() {
      ytMusic = YoutubeMusicExplode();
    });

    tearDown(() {
      ytMusic.close();
    });

    test(
      'parses playlistPanelVideoRenderer tracks, artist channelId, duration and skips seed',
      () {
        final payload = <String, dynamic>{
          'contents': {
            'singleColumnMusicWatchNextResultsRenderer': {
              'tabbedRenderer': {
                'watchNextTabbedResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'musicQueueRenderer': {
                            'content': {
                              'playlistPanelRenderer': {
                                'contents': [
                                  {
                                    'playlistPanelVideoRenderer': {
                                      'videoId': 'seed1234567',
                                      'title': {
                                        'runs': [
                                          {'text': 'Seed Song'},
                                        ],
                                      },
                                      'longBylineText': {
                                        'runs': [
                                          {'text': 'Arijit Singh'},
                                        ],
                                      },
                                      'lengthText': {
                                        'runs': [
                                          {'text': '4:10'},
                                        ],
                                      },
                                    },
                                  },
                                  {
                                    'playlistPanelVideoRenderer': {
                                      'videoId': 'bad_short',
                                      'title': {
                                        'runs': [
                                          {'text': 'Malformed ID'},
                                        ],
                                      },
                                    },
                                  },
                                  {
                                    'playlistPanelVideoRenderer': {
                                      'videoId': 'trackA12345',
                                      'title': {
                                        'runs': [
                                          {'text': 'Agar Tum Saath Ho'},
                                        ],
                                      },
                                      'longBylineText': {
                                        'runs': [
                                          {
                                            'text': 'Alka Yagnik',
                                            'navigationEndpoint': {
                                              'browseEndpoint': {
                                                'browseId':
                                                    'UC1111111111111111111111',
                                              },
                                            },
                                          },
                                          {'text': ' & Arijit Singh'},
                                          {'text': ' • Tamasha • 2015'},
                                        ],
                                      },
                                      'lengthText': {
                                        'runs': [
                                          {'text': '5:41'},
                                        ],
                                      },
                                    },
                                  },
                                  {
                                    'playlistPanelVideoRenderer': {
                                      'videoId': 'trackA12345',
                                      'title': {
                                        'runs': [
                                          {'text': 'Duplicate Track'},
                                        ],
                                      },
                                      'longBylineText': {
                                        'runs': [
                                          {'text': 'Alka Yagnik'},
                                        ],
                                      },
                                    },
                                  },
                                  {
                                    'playlistPanelVideoRenderer': {
                                      'videoId': 'trackB12345',
                                      'title': {
                                        'runs': [
                                          {'text': 'Channa Mereya'},
                                        ],
                                      },
                                      'shortBylineText': {
                                        'runs': [
                                          {'text': 'Arijit Singh • 500M views'},
                                        ],
                                      },
                                      'lengthText': {
                                        'runs': [
                                          {'text': '4:49'},
                                        ],
                                      },
                                    },
                                  },
                                ],
                              },
                            },
                          },
                        },
                      },
                    },
                  ],
                },
              },
            },
          },
        };

        final tracks = ytMusic.music.parseRelatedRadioResponse(
          payload,
          seedVideoId: 'seed1234567',
        );

        expect(tracks, hasLength(2));
        expect(tracks[0].id.value, 'trackA12345');
        expect(tracks[0].title, 'Agar Tum Saath Ho');
        expect(tracks[0].author, 'Alka Yagnik & Arijit Singh');
        expect(tracks[0].channelId.value, 'UC1111111111111111111111');
        expect(tracks[0].duration, const Duration(minutes: 5, seconds: 41));

        expect(tracks[1].id.value, 'trackB12345');
        expect(tracks[1].author, 'Arijit Singh');
        expect(tracks[1].duration, const Duration(minutes: 4, seconds: 49));
      },
    );
  });

  group('TasteProfileService', () {
    late Map<String, dynamic>? stored;
    late DateTime now;
    late TasteProfileService service;

    setUp(() {
      stored = null;
      now = DateTime(2026, 6, 1, 12);
      service = TasteProfileService(
        readProfile: () => stored,
        writeProfile: (data) async {
          stored = data;
        },
        clock: () => now,
        persistDebounce: Duration.zero,
        enableLogging: false,
      );
    });

    test(
      'early skip applies negative track and artist scores and sets cooldown',
      () {
        final track = _song(
          id: 'sk1',
          title: 'Random Song',
          artist: 'Artist One',
        );

        service.recordSessionOutcome(
          song: track,
          listened: const Duration(seconds: 12),
          totalDuration: const Duration(seconds: 210),
          completed: false,
        );

        expect(service.trackAffinity('sk1'), -3.0);
        expect(service.artistAffinity(track), -1.5);
        expect(service.isRecentlySkipped('sk1'), isTrue);
        expect(service.lastNegativeUpdateAt, now);
      },
    );

    test(
      'completion and replay build positive affinity without false skip on micro abort',
      () {
        final track = _song(
          id: 'ok1',
          title: 'Kesariya',
          artist: 'Arijit Singh',
          artistId: 'UCabc123456789012345678',
          durationSec: 250,
        );

        // Non-manual <2s transition should be ignored cleanly.
        service.recordSessionOutcome(
          song: track,
          listened: const Duration(seconds: 1),
          totalDuration: const Duration(seconds: 250),
          completed: false,
        );
        expect(service.trackAffinity('ok1'), 0.0);

        service.recordSessionOutcome(
          song: track,
          listened: const Duration(seconds: 245),
          totalDuration: const Duration(seconds: 250),
          completed: true,
        );
        expect(service.trackAffinity('ok1'), 4.0);
        expect(service.artistAffinity(track), 2.0);
        expect(service.isRecentlyPlayed('ok1'), isTrue);

        service.recordReplay(track);
        expect(service.trackAffinity('ok1'), 8.0);
        expect(service.artistAffinity(track), 4.5);

        service.recordLikeChange(track, true);
        expect(service.trackAffinity('ok1'), 13.0);
        expect(service.artistAffinity(track), 7.5);
      },
    );

    test('markPlayedNow sets 24h cooldown without boosting score and reloads cleanly', () async {
      final track = _song(id: 'cd1', title: 'Track', artist: 'Artist');
      service.markPlayedNow(track);

      expect(service.trackAffinity('cd1'), 0.0);
      expect(service.isRecentlyPlayed('cd1'), isTrue);

      now = now.add(const Duration(hours: 25));
      expect(service.isRecentlyPlayed('cd1'), isFalse);

      service.recordLikeChange(track, true);
      await service.flush();
      expect(stored, isNotNull);

      final reloaded = TasteProfileService(
        readProfile: () => stored,
        writeProfile: (data) async => stored = data,
        clock: () => now,
        persistDebounce: Duration.zero,
        enableLogging: false,
      )..reloadFromStorage();
      expect(reloaded.trackAffinity('cd1'), 5.0);
    });

    test('caps track history at maxTracks LRU entries', () {
      for (var i = 0; i < 165; i++) {
        now = now.add(const Duration(seconds: 1));
        service.markPlayedNow(
          _song(id: 'id_$i', title: 'Song $i', artist: 'Artist $i'),
        );
      }

      final snapshot = service.getProfileSnapshot();
      final tracks = snapshot['tracks'] as Map<String, dynamic>;
      expect(tracks.length, TasteProfileService.maxTracks);
      expect(tracks.containsKey('id_0'), isFalse);
      expect(tracks.containsKey('id_164'), isTrue);
    });
  });

  group('RecommendationEngine', () {
    late DateTime now;
    late TasteProfileService taste;

    setUp(() {
      now = DateTime(2026, 6, 1, 14);
      taste = TasteProfileService(
        readProfile: () => null,
        writeProfile: (_) async {},
        clock: () => now,
        persistDebounce: Duration.zero,
        enableLogging: false,
      );
    });

    test('filters out shorts, long mixes, live streams and non-music titles', () {
      expect(
        RecommendationEngine.isCleanMusicCandidate(
          _song(id: '1', title: 'Apna Bana Le', artist: 'Arijit Singh'),
        ),
        isTrue,
      );
      expect(
        RecommendationEngine.isCleanMusicCandidate(
          _song(id: '2', title: 'Tera Fitoor (Slowed & Reverb)', artist: 'X'),
        ),
        isTrue,
      );
      expect(
        RecommendationEngine.isCleanMusicCandidate(
          _song(id: '3', title: 'Clip', artist: 'X', durationSec: 20),
        ),
        isFalse,
      );
      expect(
        RecommendationEngine.isCleanMusicCandidate(
          _song(id: '4', title: '2 Hour Lofi Study Mix', artist: 'X', durationSec: 240),
        ),
        isFalse,
      );
      expect(
        RecommendationEngine.isCleanMusicCandidate(
          _song(id: '5', title: 'WhatsApp Status Video', artist: 'X', durationSec: 180),
        ),
        isFalse,
      );
      expect(
        RecommendationEngine.isCleanMusicCandidate(
          _song(id: '6', title: 'Live Radio', artist: 'X', isLive: true),
        ),
        isFalse,
      );
      expect(
        RecommendationEngine.isCleanMusicCandidate(
          _song(id: '7', title: 'Tum Hi Ho Karaoke Instrumental', artist: 'X'),
        ),
        isFalse,
      );
      expect(
        RecommendationEngine.isCleanMusicCandidate(
          _song(id: '8', title: 'Best Ringtone #shorts', artist: 'X'),
        ),
        isFalse,
      );
    });

    test('excludes skipped tracks, penalizes cooldowns and enforces artist diversity', () {
      final skippedSong = _song(id: 'bad1', title: 'Skip Me', artist: 'Shaan');
      taste.recordSessionOutcome(
        song: skippedSong,
        listened: const Duration(seconds: 6),
        totalDuration: const Duration(seconds: 210),
        completed: false,
      );

      final recentSong = _song(id: 'rec1', title: 'Heard Today', artist: 'Atif Aslam');
      taste.markPlayedNow(recentSong);

      final candidates = [
        _song(id: 'seed0', title: 'Seed Song', artist: 'Seed Artist'),
        skippedSong,
        _song(id: 'a1', title: 'Song A1', artist: 'Arijit Singh'),
        _song(id: 'a2', title: 'Song A2', artist: 'Arijit Singh'),
        _song(id: 'a3', title: 'Song A3', artist: 'Arijit Singh'),
        _song(id: 'a1dup', title: 'Song A1 (Official Video)', artist: 'Arijit Singh'),
        _song(id: 'b1', title: 'Song B1', artist: 'Pritam'),
        _song(id: 'c1', title: 'Song C1', artist: 'Shreya Ghoshal'),
        recentSong,
      ];

      final ranked = RecommendationEngine.rankCandidates(
        candidates: candidates,
        taste: taste,
        seedYtid: 'seed0',
        limit: 10,
      );

      final ids = ranked.map((s) => s['ytid']).toList();
      expect(ids, isNot(contains('seed0')));
      expect(ids, isNot(contains('bad1')));
      expect(ids, isNot(contains('a1dup')));
      // Cooldown song should sink behind fresh tracks.
      expect(ids.last, 'rec1');
      // Arijit Singh capped at 2 and never back-to-back at the top.
      expect(
        ranked.where((s) => s['artist'] == 'Arijit Singh').length,
        lessThanOrEqualTo(2),
      );
      expect(ranked[0]['artist'], 'Arijit Singh');
      expect(ranked[1]['artist'], isNot('Arijit Singh'));
    });

    test('selectSeeds ignores early-skipped recent songs and avoids duplicate artists', () {
      final badRecent = _song(id: 'sk_rec', title: 'Bad Track', artist: 'Arijit Singh');
      taste.recordSessionOutcome(
        song: badRecent,
        listened: const Duration(seconds: 5),
        totalDuration: const Duration(seconds: 200),
        completed: false,
      );

      final good1 = _song(id: 'g1', title: 'Good 1', artist: 'Pritam', listeningCount: 3);
      final good2 = _song(id: 'g2', title: 'Good 2', artist: 'Pritam', listeningCount: 2);
      final good3 = _song(id: 'g3', title: 'Good 3', artist: 'Diljit Dosanjh', listeningCount: 1);

      final seeds = RecommendationEngine.selectSeeds(
        recentlyPlayed: [badRecent, good1, good2, good3],
        likedSongs: const [],
        taste: taste,
        count: 2,
      );

      expect(seeds.map((s) => s['ytid']).toList(), ['g1', 'g3']);
    });

    test('personal taste filter blocks Bhojpuri and Western/English while allowing Hindi, Punjabi, Haryanvi, Sad, Motivational, and Reverb', () {
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          _song(id: 'bh1', title: 'Lollipop Lagelu (Bhojpuri)', artist: 'Pawan Singh'),
        ),
        isFalse,
      );
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          _song(id: 'bh2', title: 'दिल टूटा भोजपुरी गीत', artist: 'खेसारी लाल यादव'),
        ),
        isFalse,
      );
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          {'title': 'Morning Commute Spotify - Drive To Work', 'artist': 'Playlist'},
        ),
        isFalse,
      );
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          _song(id: 'en1', title: 'Die With A Smile', artist: 'Lady Gaga & Bruno Mars'),
        ),
        isFalse,
      );
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          {'title': 'Avicii - Stories'},
        ),
        isFalse,
      );

      // Accepted user genres
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          _song(id: 'hi1', title: 'Tum Hi Ho', artist: 'Arijit Singh'),
        ),
        isTrue,
      );
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          _song(id: 'pj1', title: 'Softly', artist: 'Karan Aujla'),
        ),
        isTrue,
      );
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          _song(id: 'pj2', title: '295', artist: 'Sidhu Moose Wala'),
        ),
        isTrue,
      );
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          _song(id: 'hr1', title: '52 Gaj Ka Daman', artist: 'Renuka Panwar'),
        ),
        isTrue,
      );
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          _song(id: 'mv1', title: 'Hindi Motivational Study Songs', artist: 'Playlist'),
        ),
        isTrue,
      );
      expect(
        RecommendationEngine.isPreferredPersonalTaste(
          _song(id: 'rv1', title: 'Tera Fitoor (Slowed & Reverb)', artist: 'Arijit Singh'),
        ),
        isTrue,
      );
    });

    test('rankCandidates and selectSeeds keep Home personal and still block Bhojpuri on fallback', () {
      final engTrack = _song(id: 'en_die', title: 'Die With A Smile', artist: 'Lady Gaga');
      final bhojTrack = _song(id: 'bh_pwn', title: 'Pawan Singh New Hit', artist: 'Wave Music');
      final hindiTrack = _song(id: 'hi_1', title: 'Channa Mereya', artist: 'Arijit Singh');
      final haryanviTrack = _song(id: 'hr_1', title: '2 Numbari', artist: 'Masoom Sharma');
      final reverbTrack = _song(id: 'rv_1', title: 'Sad Hindi Slowed & Reverb', artist: 'T-Series');

      final seeds = RecommendationEngine.selectSeeds(
        recentlyPlayed: [engTrack, bhojTrack, haryanviTrack],
        likedSongs: [hindiTrack],
        taste: taste,
      );
      expect(seeds.map((s) => s['ytid']).toList(), ['hr_1', 'hi_1']);

      final homeRanked = RecommendationEngine.rankCandidates(
        candidates: [engTrack, bhojTrack, hindiTrack, haryanviTrack, reverbTrack],
        taste: taste,
      );
      expect(
        homeRanked.map((s) => s['ytid']).toSet(),
        equals({'hi_1', 'hr_1', 'rv_1'}),
      );

      // Even if a non-Indian seed relaxes enforcePersonalTaste for Up Next,
      // Bhojpuri tracks stay excluded.
      final upNextFallback = RecommendationEngine.rankCandidates(
        candidates: [engTrack, bhojTrack, hindiTrack],
        taste: taste,
        enforcePersonalTaste: false,
      );
      expect(upNextFallback.map((s) => s['ytid']).toList(), isNot(contains('bh_pwn')));
      expect(upNextFallback.map((s) => s['ytid']).toList(), contains('en_die'));
    });
  });
}

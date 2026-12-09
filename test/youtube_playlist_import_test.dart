import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:musify/utilities/app_utils.dart';
import 'package:youtube_explode_dart/src/reverse_engineering/pages/playlist_page.dart';

String _wrapInitialDataHtml(Map<String, dynamic> data) =>
    '<html><head><script>var ytInitialData = ${jsonEncode(data)};</script></head><body></body></html>';

void main() {
  group('YouTube & YT Music playlist URL extraction', () {
    test('extracts IDs from YouTube, YT Music, scheme-less, and browse/VL URLs', () {
      expect(
        normalizeYoutubePlaylistInput(
          'https://www.youtube.com/playlist?list=PLcRN7uK9CFpOKBhg_KjRVIFjYNvnMMdRC',
        ),
        'PLcRN7uK9CFpOKBhg_KjRVIFjYNvnMMdRC',
      );
      expect(
        normalizeYoutubePlaylistInput(
          'https://music.youtube.com/playlist?si=abc123&list=RDCLAK5uy_k5OicslPLzEMgpcyeTgam0J1rvvt0h6Ys&feature=share',
        ),
        'RDCLAK5uy_k5OicslPLzEMgpcyeTgam0J1rvvt0h6Ys',
      );
      expect(
        normalizeYoutubePlaylistInput(
          '  https://music.youtube.com/playlist?list=OLAK5uy_nhz6ApAgvQYxZckjSZsdr0lHv1xvm-SNc  ',
        ),
        'OLAK5uy_nhz6ApAgvQYxZckjSZsdr0lHv1xvm-SNc',
      );
      expect(
        normalizeYoutubePlaylistInput(
          'Top Mix\nhttps://music.youtube.com/playlist?list=RDAMPLPL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw',
        ),
        'RDAMPLPL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw',
      );
      expect(
        normalizeYoutubePlaylistInput(
          'music.youtube.com/playlist?list=PL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw',
        ),
        'PL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw',
      );
      expect(
        normalizeYoutubePlaylistInput(
          'https://music.youtube.com/browse/VLPL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw',
        ),
        'PL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw',
      );
      expect(
        normalizeYoutubePlaylistInput('  VLPL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw  '),
        'PL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw',
      );
      expect(
        normalizeYoutubePlaylistInput('PL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw'),
        'PL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw',
      );
      expect(
        extractYoutubePlaylistId('https://music.youtube.com/browse/VLOLAK5uy_abc'),
        'OLAK5uy_abc',
      );
    });

    test('rejects invalid URLs, plain sentences, and non-playlist YT URLs', () {
      expect(normalizeYoutubePlaylistInput('   '), isNull);
      expect(
        normalizeYoutubePlaylistInput('https://www.youtube.com/watch?v=dQw4w9WgXcQ'),
        isNull,
      );
      expect(
        normalizeYoutubePlaylistInput('https://music.youtube.com/browse/MPREb_12345'),
        isNull,
      );
      expect(
        normalizeYoutubePlaylistInput('https://example.com/playlist?list=PL12345'),
        isNull,
      );
      expect(normalizeYoutubePlaylistInput('some random words'), isNull);
    });
  });

  group('PlaylistPage parser support for Mixes, Radios & header fallbacks', () {
    test('parses twoColumnWatchNextResults playlistPanelRenderer mixes', () {
      final page = PlaylistPage.parse(
        _wrapInitialDataHtml({
          'contents': {
            'twoColumnWatchNextResults': {
              'playlist': {
                'playlist': {
                  'title': 'Mix - Diljit',
                  'ownerName': {'simpleText': 'YouTube'},
                  'contents': [
                    {
                      'playlistPanelVideoRenderer': {
                        'videoId': 'abc123def45',
                        'title': {'simpleText': 'G.O.A.T.'},
                        'shortBylineText': {
                          'runs': [
                            {
                              'text': 'Diljit Dosanjh',
                              'navigationEndpoint': {
                                'browseEndpoint': {'browseId': 'UCchannel123'},
                              },
                            },
                          ],
                        },
                        'lengthText': {'simpleText': '3:44'},
                      },
                    },
                  ],
                },
              },
            },
          },
        }),
        'RDEMmKmyqVoovqMEbC3lkv2lGg',
      );

      expect(page.title, 'Mix - Diljit');
      expect(page.author, 'YouTube');
      expect(page.videos, hasLength(1));
      expect(page.videos.first.id, 'abc123def45');
      expect(page.videos.first.title, 'G.O.A.T.');
      expect(page.videos.first.author, 'Diljit Dosanjh');
      expect(page.videos.first.channelId, 'UCchannel123');
      expect(page.videos.first.duration, const Duration(minutes: 3, seconds: 44));
    });

    test('parses WEB_REMIX singleColumnMusicWatchNextResultsRenderer playlists', () {
      final page = PlaylistPage.parse(
        _wrapInitialDataHtml({
          'contents': {
            'singleColumnMusicWatchNextResultsRenderer': {
              'tabbedRenderer': {
                'watchNextTabbedResultsRenderer': {
                  'tabs': [
                    {
                      'tabRenderer': {
                        'content': {
                          'musicQueueRenderer': {
                            'header': {
                              'musicQueueHeaderRenderer': {
                                'subtitle': {
                                  'runs': [
                                    {'text': 'Top 100 Songs India Mix'},
                                  ],
                                },
                              },
                            },
                            'content': {
                              'playlistPanelRenderer': {
                                'contents': [
                                  {
                                    'playlistPanelVideoRenderer': {
                                      'videoId': 'xyz987uvw65',
                                      'title': {
                                        'runs': [
                                          {'text': 'Sahiba'},
                                        ],
                                      },
                                      'longBylineText': {
                                        'runs': [
                                          {
                                            'text': 'Aditya Rikhari',
                                            'navigationEndpoint': {
                                              'browseEndpoint': {'browseId': 'UCartist456'},
                                            },
                                          },
                                          {'text': ' • '},
                                          {'text': 'Sahiba'},
                                        ],
                                      },
                                      'lengthText': {
                                        'runs': [
                                          {'text': '3:11'},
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
        }),
        'RDAMPLPL4fGSI1pDJn4pTWyM3t61lOyZ6_4jcNOw',
      );

      expect(page.title, 'Top 100 Songs India Mix');
      expect(page.videos, hasLength(1));
      expect(page.videos.first.id, 'xyz987uvw65');
      expect(page.videos.first.title, 'Sahiba');
      expect(page.videos.first.author, 'Aditya Rikhari');
      expect(page.videos.first.channelId, 'UCartist456');
      expect(page.videos.first.duration, const Duration(minutes: 3, seconds: 11));
    });

    test('parses pageHeaderRenderer title fallback when playlistMetadataRenderer is absent', () {
      final page = PlaylistPage.parse(
        _wrapInitialDataHtml({
          'header': {
            'pageHeaderRenderer': {'pageTitle': 'Header Only Playlist'},
          },
        }),
        'PLheaderOnly',
      );

      expect(page.title, 'Header Only Playlist');
    });
  });
}

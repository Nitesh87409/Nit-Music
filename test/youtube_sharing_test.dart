import 'package:flutter_test/flutter_test.dart';
import 'package:musify/utilities/app_utils.dart';
import 'package:musify/utilities/formatter.dart';
import 'package:musify/utilities/sharing_intent.dart';

void main() {
  group('YouTube URL & Shorts parsing', () {
    test('parses YouTube Shorts with ?si= and query params', () {
      expect(
        getSongId('https://youtube.com/shorts/dQw4w9WgXcQ?si=abc123XYZ'),
        'dQw4w9WgXcQ',
      );
      expect(
        getSongId('https://www.youtube.com/shorts/dQw4w9WgXcQ?feature=share'),
        'dQw4w9WgXcQ',
      );
      expect(
        getSongId('https://m.youtube.com/shorts/dQw4w9WgXcQ/'),
        'dQw4w9WgXcQ',
      );
    });

    test('extracts YouTube URL cleanly from noisy shared text', () {
      expect(
        extractYoutubeUrlFromSharedText(
          'Mere Dil Wich - Babbu Maan\nhttps://youtu.be/dQw4w9WgXcQ?si=share123',
        ),
        'https://youtu.be/dQw4w9WgXcQ?si=share123',
      );
      expect(
        extractYoutubeUrlFromSharedText(
          'Check this out: (https://youtube.com/shorts/dQw4w9WgXcQ?si=xyz).',
        ),
        'https://youtube.com/shorts/dQw4w9WgXcQ?si=xyz',
      );
      expect(
        extractYoutubeUrlFromSharedText(
          'https://evil-youtube.com/watch?v=dQw4w9WgXcQ',
        ),
        isNull,
      );
      expect(
        extractYoutubeUrlFromSharedText(
          'https://open.spotify.com/track/123456',
        ),
        isNull,
      );
    });

    test('extracts playlist IDs with ?si= or surrounding share text', () {
      expect(
        isYoutubePlaylistUrl(
          'My Mix\nhttps://youtube.com/playlist?list=PL9tY0BWXOZFt&si=abc',
        ),
        isTrue,
      );
      expect(
        extractYoutubePlaylistId(
          'My Mix\nhttps://music.youtube.com/playlist?list=PL9tY0BWXOZFt&si=abc',
        ),
        'PL9tY0BWXOZFt',
      );
      expect(
        extractYoutubePlaylistId(
          'https://evil-youtube.com/playlist?list=PL9tY0BWXOZFt',
        ),
        isNull,
      );
    });
  });

  group('consumeYoutubeSharedTextIntent routing', () {
    test('routes YouTube playlist URL to playlist handler', () async {
      final playedSongs = <String>[];
      final addedPlaylists = <String>[];

      await consumeYoutubeSharedTextIntent(
        'Workout Mix\nhttps://youtube.com/playlist?list=PL_123_abc&si=xyz',
        audioHandler: null,
        loadSong: (songId) async {
          playedSongs.add(songId);
          return {'ytid': songId};
        },
        playSong: (_) async {},
        onPlaylist: (playlistId) async {
          addedPlaylists.add(playlistId);
        },
        onError: (e, _) => fail('Unexpected error: $e'),
      );

      expect(playedSongs, isEmpty);
      expect(addedPlaylists, ['PL_123_abc']);
    });

    test('routes Shorts with ?si= and video URLs with titles to song playback',
        () async {
      final playedSongs = <String>[];
      final addedPlaylists = <String>[];

      await consumeYoutubeSharedTextIntent(
        'Trending Short\nhttps://youtube.com/shorts/yIVRs6YSbOM?si=shortParam',
        audioHandler: null,
        loadSong: (songId) async => {'ytid': songId},
        playSong: (song) async {
          playedSongs.add(song['ytid'].toString());
        },
        onPlaylist: (playlistId) async {
          addedPlaylists.add(playlistId);
        },
        onError: (e, _) => fail('Unexpected error: $e'),
      );

      await consumeYoutubeSharedTextIntent(
        'Song Title\nhttps://www.youtube.com/watch?v=yIVRs6YSbOM&list=RDyIVRs6YSbOM&si=abc',
        audioHandler: null,
        loadSong: (songId) async => {'ytid': songId},
        playSong: (song) async {
          playedSongs.add(song['ytid'].toString());
        },
        onPlaylist: (playlistId) async {
          addedPlaylists.add(playlistId);
        },
        onError: (e, _) => fail('Unexpected error: $e'),
      );

      expect(playedSongs, ['yIVRs6YSbOM', 'yIVRs6YSbOM']);
      expect(addedPlaylists, isEmpty);
    });
  });
}

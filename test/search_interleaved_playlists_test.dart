import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/screens/search_page.dart';
import 'package:musify/widgets/overflow_menu_button.dart';
import 'package:musify/widgets/playlist_bar.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('nit_music_search_test_');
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

  group('buildInterleavedSongPlaylistOrder', () {
    test('interleaves 1 then 2 playlists every 4 songs without dropping songs', () {
      final result = buildInterleavedSongPlaylistOrder(
        songCount: 15,
        playlistCount: 6,
      );

      final tags = result
          .map((e) => e.isPlaylist ? 'P${e.index}' : 'S${e.index}')
          .toList();

      expect(tags, [
        'S0', 'S1', 'S2', 'S3',
        'P0',
        'S4', 'S5', 'S6', 'S7',
        'P1', 'P2',
        'S8', 'S9', 'S10', 'S11',
        'P3',
        'S12', 'S13', 'S14',
      ]);
    });

    test('handles <4 songs, fewer playlists than slots, and empty inputs', () {
      expect(
        buildInterleavedSongPlaylistOrder(songCount: 2, playlistCount: 3)
            .map((e) => '${e.isPlaylist ? 'P' : 'S'}${e.index}')
            .toList(),
        ['S0', 'S1'],
      );

      expect(
        buildInterleavedSongPlaylistOrder(songCount: 10, playlistCount: 1)
            .where((e) => e.isPlaylist)
            .map((e) => e.index)
            .toList(),
        [0],
      );

      expect(
        buildInterleavedSongPlaylistOrder(songCount: 6, playlistCount: 0)
            .every((e) => !e.isPlaylist),
        isTrue,
      );

      expect(
        buildInterleavedSongPlaylistOrder(songCount: 0, playlistCount: 5),
        isEmpty,
      );
    });
  });

  group('PlaylistBar menuIcon', () {
    testWidgets('shows playlist icon instead of 3-dot icon when menuIcon is set', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                PlaylistBar(
                  'Search Playlist',
                  playlistId: 'PL123',
                  menuIcon: FluentIcons.text_bullet_list_24_regular,
                ),
                PlaylistBar(
                  'Default Album',
                  playlistId: 'AL123',
                  isAlbum: true,
                ),
              ],
            ),
          ),
        ),
      );

      final playlistTile = find.byWidgetPredicate(
        (w) => w is PlaylistBar && w.playlistTitle == 'Search Playlist',
      );
      final albumTile = find.byWidgetPredicate(
        (w) => w is PlaylistBar && w.playlistTitle == 'Default Album',
      );

      expect(
        find.descendant(
          of: playlistTile,
          matching: find.byIcon(FluentIcons.text_bullet_list_24_regular),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: playlistTile,
          matching: find.byIcon(FluentIcons.more_vertical_24_regular),
        ),
        findsNothing,
      );
      expect(
        find.descendant(
          of: albumTile,
          matching: find.byType(OverflowMenuButton<String>),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: albumTile,
          matching: find.byIcon(FluentIcons.more_vertical_24_regular),
        ),
        findsOneWidget,
      );
    });
  });
}

import 'dart:io';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/services/data_manager.dart';
import 'package:musify/services/playlists_manager.dart';
import 'package:musify/widgets/playlist_artwork.dart';
import 'package:musify/widgets/playlist_bar.dart';
import 'package:musify/widgets/song_artwork.dart';

Map<String, dynamic> _song(String id) => {
  'ytid': id,
  'title': 'Track $id',
  'artist': 'Artist $id',
  'lowResImage': 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
  'image': 'https://i.ytimg.com/vi/$id/sddefault.jpg',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('musify_collage_test_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, (call) async {
          switch (call.method) {
            case 'getTemporaryDirectory':
            case 'getApplicationSupportDirectory':
            case 'getApplicationDocumentsDirectory':
              return tempDir.path;
            default:
              return null;
          }
        });
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox('settings'),
      Hive.openBox('user'),
      Hive.openBox('userNoBackup'),
      Hive.openBox('cache'),
    ]);
  });

  tearDownAll(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(pathProviderChannel, null);
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('pickPlaylistCollageSongs', () {
    test('returns empty list for null or empty song list', () {
      expect(pickPlaylistCollageSongs(null), isEmpty);
      expect(pickPlaylistCollageSongs({'ytid': 'p1', 'list': []}), isEmpty);
    });

    test('deduplicates songs by ytid and skips invalid entries', () {
      final picked = pickPlaylistCollageSongs({
        'ytid': 'custom_1',
        'list': [
          {'ytid': '', 'title': 'No Art'},
          _song('s1'),
          _song('s1'),
          _song('s2'),
        ],
      });

      expect(picked.map((s) => s['ytid']).toList(), ['s1', 's2']);
    });

    test('picks up to 4 varied songs deterministically without rebuild jitter', () {
      final playlist = {
        'ytid': 'custom_nitesh',
        'title': 'Nitesh Play',
        'list': [_song('a'), _song('b'), _song('c'), _song('d'), _song('e'), _song('f')],
      };

      final firstPick = pickPlaylistCollageSongs(playlist);
      final secondPick = pickPlaylistCollageSongs(playlist);

      expect(firstPick.length, 4);
      expect(
        firstPick.map((s) => s['ytid']).toList(),
        secondPick.map((s) => s['ytid']).toList(),
      );
      expect(firstPick.map((s) => s['ytid']).toSet().length, 4);
    });

    test('falls back to previewSongs when list is empty', () {
      final playlist = {
        'ytid': 'yt_added_1',
        'title': 'Added Playlist',
        'source': 'user-youtube',
        'list': [],
        'previewSongs': [_song('p1'), _song('p2'), _song('p3'), _song('p4')],
      };

      final picked = pickPlaylistCollageSongs(playlist);

      expect(picked.map((s) => s['ytid']).toList(), ['p1', 'p2', 'p3', 'p4']);
      expect(playlist['list'], isEmpty);
    });
  });

  group('PlaylistCollageArtwork & PlaylistBar card', () {
    testWidgets('renders 2x2 grid of 4 thumbnails for 4 songs and fallback for 0', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                PlaylistCollageArtwork(
                  songs: [_song('a'), _song('b'), _song('c'), _song('d')],
                  width: 120,
                  height: 120,
                ),
                const PlaylistCollageArtwork(
                  songs: [],
                  width: 120,
                  height: 120,
                  fallback: Icon(FluentIcons.text_bullet_list_24_filled),
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(FallbackNetworkArtwork), findsNWidgets(4));
      expect(
        find.byIcon(FluentIcons.text_bullet_list_24_filled),
        findsOneWidget,
      );
    });

    testWidgets('renders 2-song and 3-song collage layouts cleanly', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                PlaylistCollageArtwork(
                  songs: [_song('x1'), _song('x2')],
                  width: 120,
                  height: 120,
                ),
                PlaylistCollageArtwork(
                  songs: [_song('y1'), _song('y2'), _song('y3')],
                  width: 120,
                  height: 120,
                ),
              ],
            ),
          ),
        ),
      );

      expect(find.byType(FallbackNetworkArtwork), findsNWidgets(5));
    });

    testWidgets(
      'PlaylistBar card shows collage instead of list icon when image is null',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 180,
                height: 220,
                child: PlaylistBar(
                  'Nitesh Play',
                  playlistId: 'custom_nitesh',
                  isCard: true,
                  showBuildActions: false,
                  playlistData: {
                    'ytid': 'custom_nitesh',
                    'title': 'Nitesh Play',
                    'source': 'user-created',
                    'list': [_song('a'), _song('b'), _song('c'), _song('d')],
                  },
                ),
              ),
            ),
          ),
        );

        expect(find.byType(PlaylistCollageArtwork), findsOneWidget);
        expect(find.byType(FallbackNetworkArtwork), findsNWidgets(4));
        expect(find.byIcon(FluentIcons.text_bullet_list_24_filled), findsNothing);
      },
    );

    testWidgets(
      'PlaylistBar card renders collage for user-youtube playlist using previewSongs',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 180,
                height: 220,
                child: PlaylistBar(
                  'Added Mix',
                  playlistId: 'PL_added_1',
                  isCard: true,
                  showBuildActions: false,
                  playlistData: {
                    'ytid': 'PL_added_1',
                    'title': 'Added Mix',
                    'image': null,
                    'source': 'user-youtube',
                    'list': [],
                    'previewSongs': [_song('u1'), _song('u2'), _song('u3')],
                  },
                ),
              ),
            ),
          ),
        );

        expect(find.byType(PlaylistCollageArtwork), findsOneWidget);
        expect(find.byType(FallbackNetworkArtwork), findsNWidgets(3));
        expect(find.byIcon(FluentIcons.text_bullet_list_24_filled), findsNothing);
      },
    );

    testWidgets(
      'PlaylistCollageArtwork prefers 16:9 mqdefault URL and fits 1.15 landscape card without overflow',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 158,
                height: 158 / 1.15,
                child: PlaylistBar(
                  'Widescreen Collage',
                  playlistId: 'PL_wide_1',
                  isCard: true,
                  playlistData: {
                    'ytid': 'PL_wide_1',
                    'title': 'Widescreen Collage',
                    'image': null,
                    'source': 'user-youtube',
                    'list': [],
                    'previewSongs': [
                      _song('v1'),
                      _song('v2'),
                      _song('v3'),
                      _song('v4'),
                    ],
                  },
                ),
              ),
            ),
          ),
        );

        final tiles = tester
            .widgetList<FallbackNetworkArtwork>(
              find.byType(FallbackNetworkArtwork),
            )
            .toList();
        expect(tiles.length, 4);
        expect(
          tiles.first.urls.first,
          'https://i.ytimg.com/vi/v1/mqdefault.jpg',
        );
        expect(tester.takeException(), isNull);
      },
    );

    test(
      'getUserPlaylists reuses Hive playlistMeta + playlistPreview cache and removeUserPlaylist deletes single entry',
      () async {
        await addOrUpdateData<Map>('cache', 'playlistMetaPL_A', {
          'ytid': 'PL_A',
          'title': 'First Added',
          'image': '',
        });
        await addOrUpdateData<Map>('cache', 'playlistMetaPL_B', {
          'ytid': 'PL_B',
          'title': 'Second Added',
          'image': '',
        });
        await addOrUpdateData<List>('cache', 'playlistPreviewPL_A', [
          _song('a1'),
          _song('a2'),
        ]);
        await addOrUpdateData<List>('cache', 'playlistPreviewPL_B', [
          _song('b1'),
          _song('b2'),
        ]);
        await Hive.box('user').put('playlists', ['PL_A', 'PL_B']);
        userPlaylists.value = ['PL_A', 'PL_B'];
        userPlaylistFolders.value = [];

        final firstLoad = await getUserPlaylistsNotInFolders();
        final secondLoad = await getUserPlaylistsNotInFolders();
        expect(firstLoad.map((e) => e['ytid']).toList(), ['PL_A', 'PL_B']);
        expect(identical(firstLoad[0], secondLoad[0]), isTrue);

        // Simulates removal from visible userPlaylists (cache preserves PL_B identity).
        userPlaylists.value = ['PL_B'];
        final afterDelete = await getUserPlaylistsNotInFolders();
        expect(afterDelete.map((e) => e['ytid']).toList(), ['PL_B']);
        expect(identical(afterDelete[0], firstLoad[1]), isTrue);

        // Folder filtering hides PL_B without mutating or dropping cache.
        userPlaylistFolders.value = [
          {
            'id': 'f1',
            'name': 'Folder',
            'playlists': [
              {'ytid': 'PL_B', 'source': 'user-youtube'},
            ],
          },
        ];
        expect(await getUserPlaylistsNotInFolders(), isEmpty);
      },
    );
  });
}

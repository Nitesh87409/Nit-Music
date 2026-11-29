import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/localization/app_localizations.dart';
import 'package:musify/screens/user_songs_page.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/widgets/playlist_cube.dart';
import 'package:musify/widgets/playlist_page/empty_playlist_state.dart';
import 'package:musify/widgets/playlist_page/playlist_header.dart';
import 'package:musify/widgets/playlist_page/search_bar_section.dart';
import 'package:musify/widgets/sort_chips.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('nit_music_history_test_');
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox('settings'),
      Hive.openBox('user'),
      Hive.openBox('userNoBackup'),
      Hive.openBox('cache'),
    ]);
  });

  tearDown(() {
    userRecentlyPlayed.value = [];
    userLikedSongsList.value = [];
    userOfflineSongs.value = [];
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('History chronological grouping', () {
    final now = DateTime(2026, 11, 29, 22, 45);

    test('parses DateTime, epoch ms, and ISO string timestamps safely', () {
      expect(parseHistoryTimestamp(now), now);
      expect(
        parseHistoryTimestamp(now.millisecondsSinceEpoch)?.millisecondsSinceEpoch,
        now.millisecondsSinceEpoch,
      );
      expect(
        parseHistoryTimestamp('2026-08-15T10:30:00.000')?.month,
        8,
      );
      expect(parseHistoryTimestamp(null), isNull);
      expect(parseHistoryTimestamp('not-a-date'), isNull);
    });

    test('groups into Today, Yesterday, Last week, Month YYYY descending, and Earlier', () {
      final groups = groupHistorySongsByDate([
        {'ytid': '1', 'title': 'Legacy Song'},
        {'ytid': '2', 'title': 'Today Track', 'lastPlayed': DateTime(2026, 11, 29, 9)},
        {'ytid': '3', 'title': 'July Track', 'lastPlayed': DateTime(2026, 7, 10, 18)},
        {'ytid': '4', 'title': 'Yesterday Track', 'lastPlayed': DateTime(2026, 11, 28, 23, 50)},
        {'ytid': '5', 'title': 'Week Track', 'lastPlayed': DateTime(2026, 11, 24, 14)},
        {'ytid': '6', 'title': 'Aug Track', 'lastPlayed': DateTime(2026, 8, 20, 12)},
      ], now: now);

      expect(
        groups.map((g) => g.label).toList(),
        ['Today', 'Yesterday', 'Last week', 'August 2026', 'July 2026', 'Earlier'],
      );
      expect(groups[0].songs.single['ytid'], '2');
      expect(groups[1].songs.single['ytid'], '4');
      expect(groups[2].songs.single['ytid'], '5');
      expect(groups[3].songs.single['ytid'], '6');
      expect(groups[4].songs.single['ytid'], '3');
      expect(groups[5].songs.single['ytid'], '1');
    });
  });

  group('UserSongsPage recents History layout', () {
    testWidgets('renders History AppBar and date headers without PlaylistHeader', (
      tester,
    ) async {
      final now = DateTime.now();
      userRecentlyPlayed.value = [
        {
          'ytid': 't1',
          'title': 'Song From Today',
          'artist': 'Artist One',
          'image': '',
          'lowResImage': '',
          'duration': 180,
          'lastPlayed': now,
        },
        {
          'ytid': 'y1',
          'title': 'Song From Yesterday',
          'artist': 'Artist Two',
          'image': '',
          'lowResImage': '',
          'duration': 210,
          'lastPlayed': now.subtract(const Duration(days: 1)),
        },
      ];

      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: UserSongsPage(page: 'recents'),
        ),
      );
      await tester.pump();

      expect(find.text('History'), findsOneWidget);
      expect(find.text('Today'), findsOneWidget);
      expect(find.text('Yesterday'), findsOneWidget);
      expect(find.text('Song From Today'), findsOneWidget);
      expect(find.text('Song From Yesterday'), findsOneWidget);
      expect(find.byType(PlaylistHeader), findsNothing);
      expect(find.byType(SearchBarSection), findsNothing);
    });

    testWidgets('renders EmptyPlaylistState when history is empty', (tester) async {
      userRecentlyPlayed.value = [];

      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: UserSongsPage(page: 'recents'),
        ),
      );
      await tester.pump();

      expect(find.text('History'), findsOneWidget);
      expect(find.byType(EmptyPlaylistState), findsOneWidget);
    });
  });

  group('UserSongsPage liked and offline clean header', () {
    testWidgets('liked page keeps Play/Shuffle with AppBar title and removes header/search', (
      tester,
    ) async {
      userLikedSongsList.value = [
        {
          'ytid': 'l1',
          'title': 'Liked Track One',
          'artist': 'Artist L1',
          'image': '',
          'lowResImage': '',
        },
      ];

      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: UserSongsPage(page: 'liked'),
        ),
      );
      await tester.pump();

      expect(find.text('Liked songs'), findsOneWidget);
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Shuffle'), findsOneWidget);
      expect(find.text('Liked Track One'), findsOneWidget);
      expect(find.byType(PlaylistHeader), findsNothing);
      expect(find.byType(PlaylistCube), findsNothing);
      expect(find.byType(SearchBarSection), findsNothing);
    });

    testWidgets('offline page keeps Play/Shuffle with AppBar title and removes header/search', (
      tester,
    ) async {
      userOfflineSongs.value = [
        {
          'ytid': 'o1',
          'title': 'Offline Track One',
          'artist': 'Artist O1',
          'image': '',
          'lowResImage': '',
          'dateAdded': 100,
        },
        {
          'ytid': 'o2',
          'title': 'Offline Track Two',
          'artist': 'Artist O2',
          'image': '',
          'lowResImage': '',
          'dateAdded': 200,
        },
      ];

      await tester.pumpWidget(
        const MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: UserSongsPage(page: 'offline'),
        ),
      );
      await tester.pump();

      expect(find.text('Offline songs'), findsOneWidget);
      expect(find.text('Play'), findsOneWidget);
      expect(find.text('Shuffle'), findsOneWidget);
      expect(find.text('Offline Track One'), findsOneWidget);
      expect(find.byType(SortChips<OfflineSortType>), findsOneWidget);
      expect(find.byType(PlaylistHeader), findsNothing);
      expect(find.byType(PlaylistCube), findsNothing);
      expect(find.byType(SearchBarSection), findsNothing);
    });
  });
}

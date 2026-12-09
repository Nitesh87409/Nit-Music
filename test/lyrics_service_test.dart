import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/services/lyrics_service.dart';
import 'package:musify/widgets/now_playing/now_playing_controls.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('nit_music_lyrics_test_');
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

  group('LyricsService YouTube sanitization and LRC parsing', () {
    test('extracts track name cleanly from Artist - Track titles', () {
      final res = LyricsService.buildSearchCandidates(
        'Sidhu Moose Wala - 295 (Official Video)',
        'Sidhu Moose Wala - Topic',
      );
      expect(res.artist, 'Sidhu Moose Wala');
      expect(res.trackCandidates.first, '295');
    });

    test('strips channel labels and YouTube suffixes cleanly', () {
      final res = LyricsService.buildSearchCandidates(
        'Pehle Bhi Main (Full Video) | Animal | Vishal Mishra',
        'T-Series',
      );
      expect(res.artist, isEmpty);
      expect(res.trackCandidates.first, 'Pehle Bhi Main');
    });

    test('parseLrc parses 2-digit and 3-digit timestamps', () {
      final lines = parseLrc(
        '[00:11.20] Hum tere bin ab reh nahi sakte\n'
        '[00:15.555] Tere bina kya wajood mera\n'
        '[00:20.00]   \n',
      );
      expect(lines.length, 2);
      expect(lines[0].time, const Duration(seconds: 11, milliseconds: 200));
      expect(lines[0].text, 'Hum tere bin ab reh nahi sakte');
      expect(lines[1].time, const Duration(seconds: 15, milliseconds: 555));
    });
  });

  group('PlayerActionButtons Lyrics icon visibility', () {
    testWidgets('shows small Lyrics icon only when active track has lyrics', (
      tester,
    ) async {
      const item = MediaItem(
        id: 'yt_tum_hi_ho',
        title: 'Tum Hi Ho',
        artist: 'Arijit Singh',
        extras: {'ytid': 'yt_tum_hi_ho'},
      );
      LyricsService.availableLyricsKeyNotifier.value = null;
      var tapped = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 272,
                child: PlayerActionButtons(
                  audioId: 'yt_tum_hi_ho',
                  metadata: item,
                  onLyricsPressed: () => tapped = true,
                ),
              ),
            ),
          ),
        ),
      );

      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);

      LyricsService.availableLyricsKeyNotifier.value = LyricsService.trackKeyFor(
        item.title,
        item.artist,
      );
      await tester.pump();

      final iconFinder = find.byIcon(Icons.lyrics_outlined);
      final carFinder = find.byTooltip('Car Mode');
      expect(iconFinder, findsOneWidget);
      expect(carFinder, findsOneWidget);

      final lyricsRect = tester.getRect(find.byTooltip('Lyrics'));
      final carRect = tester.getRect(carFinder);
      expect(lyricsRect.right, lessThanOrEqualTo(carRect.left));

      await tester.tap(iconFinder);
      expect(tapped, isTrue);

      LyricsService.availableLyricsKeyNotifier.value = 'Other Track|Other Artist';
      await tester.pump();
      expect(find.byIcon(Icons.lyrics_outlined), findsNothing);

      LyricsService.availableLyricsKeyNotifier.value = null;
    });
  });
}

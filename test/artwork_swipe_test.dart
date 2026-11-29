import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_flip_card/flutter_flip_card.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/models/position_data.dart';
import 'package:musify/widgets/now_playing/now_playing_artwork.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('nit_music_artwork_test_');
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

  group('shouldTriggerArtworkSwipe', () {
    const width = 320.0;

    test('ignores accidental micro-touches and short swipes', () {
      expect(
        shouldTriggerArtworkSwipe(
          dragDistance: -8,
          velocity: -700,
          cardWidth: width,
        ),
        0,
      );
      expect(
        shouldTriggerArtworkSwipe(
          dragDistance: 45,
          velocity: 120,
          cardWidth: width,
        ),
        0,
      );
      expect(
        shouldTriggerArtworkSwipe(
          dragDistance: -60,
          velocity: 600,
          cardWidth: width,
        ),
        0,
      );
    });

    test('triggers on deliberate drag distance or fast directional flick', () {
      expect(
        shouldTriggerArtworkSwipe(
          dragDistance: -80,
          velocity: -50,
          cardWidth: width,
        ),
        -1,
      );
      expect(
        shouldTriggerArtworkSwipe(
          dragDistance: 85,
          velocity: 20,
          cardWidth: width,
        ),
        1,
      );
      expect(
        shouldTriggerArtworkSwipe(
          dragDistance: -42,
          velocity: -600,
          cardWidth: width,
        ),
        -1,
      );
      expect(
        shouldTriggerArtworkSwipe(
          dragDistance: 42,
          velocity: 600,
          cardWidth: width,
        ),
        1,
      );
    });
  });

  group('NowPlayingArtwork widget swipe & directional slide', () {
    MediaItem song(String id) => MediaItem(
      id: id,
      title: 'Track $id',
      artist: 'Artist',
      extras: {'ytid': id},
    );

    testWidgets('snaps back on light swipe and slides opposite-side on next', (
      tester,
    ) async {
      var nextCalls = 0;
      var prevCalls = 0;
      final lyricsController = FlipCardController();
      final posStream = Stream<PositionData>.value(
        PositionData(Duration.zero, Duration.zero, const Duration(minutes: 3)),
      ).asBroadcastStream();
      var currentSong = song('track_1');

      Future<void> pumpCard() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Center(
                child: StatefulBuilder(
                  builder: (context, setState) => NowPlayingArtwork(
                    size: const Size(400, 800),
                    metadata: currentSong,
                    lyricsController: lyricsController,
                    positionDataStream: posStream,
                    onSkipNext: () async {
                      nextCalls++;
                      setState(() => currentSong = song('track_2'));
                    },
                    onSkipPrevious: () async {
                      prevCalls++;
                      setState(() => currentSong = song('track_0'));
                    },
                  ),
                ),
              ),
            ),
          ),
        );
      }

      await pumpCard();
      await tester.pump();

      final artworkFinder = find.byType(NowPlayingArtwork);

      // Light accidental drag (~25px left on ~352px card): should NOT skip.
      await tester.drag(artworkFinder, const Offset(-25, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 260));
      expect(nextCalls, 0);
      expect(prevCalls, 0);

      final snapTransform = tester.widget<Transform>(
        find.descendant(
          of: artworkFinder,
          matching: find.byType(Transform),
        ).first,
      );
      expect(snapTransform.transform.getTranslation().x, closeTo(0, 0.5));

      // Deliberate left swipe (~140px left): triggers next + left exit -> right enter.
      await tester.drag(artworkFinder, const Offset(-140, 0));
      await tester.pump();
      expect(nextCalls, 1);

      // Mid-exit should be shifted left (negative x translation).
      await tester.pump(const Duration(milliseconds: 90));
      final exitTransform = tester.widget<Transform>(
        find.descendant(
          of: artworkFinder,
          matching: find.byType(Transform),
        ).first,
      );
      expect(exitTransform.transform.getTranslation().x, lessThan(0));

      // After exit finishes (~210ms) and enter begins, card enters from the right (> 0).
      await tester.pump(const Duration(milliseconds: 160));
      final enterTransform = tester.widget<Transform>(
        find.descendant(
          of: artworkFinder,
          matching: find.byType(Transform),
        ).first,
      );
      expect(enterTransform.transform.getTranslation().x, greaterThan(0));

      await tester.pump(const Duration(milliseconds: 400));
      final settledTransform = tester.widget<Transform>(
        find.descendant(
          of: artworkFinder,
          matching: find.byType(Transform),
        ).first,
      );
      expect(settledTransform.transform.getTranslation().x, closeTo(0, 0.5));
      expect(prevCalls, 0);
    });
  });
}

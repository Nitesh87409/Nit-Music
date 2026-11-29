import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/models/position_data.dart';
import 'package:musify/screens/car_mode_page.dart';
import 'package:musify/widgets/now_playing/now_playing_controls.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('nit_music_car_test_');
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

  group('resolveUpNextTitle', () {
    const queue = [
      MediaItem(id: '1', title: 'Track One'),
      MediaItem(id: '2', title: 'Track Two'),
    ];

    test('returns next item when available and wraps on repeat all', () {
      expect(
        resolveUpNextTitle(queue, 0, AudioServiceRepeatMode.none),
        'Track Two',
      );
      expect(
        resolveUpNextTitle(queue, 1, AudioServiceRepeatMode.none),
        isNull,
      );
      expect(
        resolveUpNextTitle(queue, 1, AudioServiceRepeatMode.all),
        'Track One',
      );
    });
  });

  group('PlayerActionButtons placement', () {
    testWidgets('renders Car Mode button strictly left of Speed icon', (
      tester,
    ) async {
      var openedCarMode = false;
      const item = MediaItem(
        id: 'yt1',
        title: 'Test Track',
        extras: {'ytid': 'yt1'},
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlayerActionButtons(
              audioId: 'yt1',
              metadata: item,
              onCarModePressed: () => openedCarMode = true,
            ),
          ),
        ),
      );

      final carFinder = find.byIcon(FluentIcons.vehicle_car_24_regular);
      final speedFinder = find.byIcon(FluentIcons.top_speed_24_regular);

      expect(carFinder, findsOneWidget);
      expect(speedFinder, findsOneWidget);

      final carRect = tester.getRect(carFinder);
      final speedRect = tester.getRect(speedFinder);
      expect(carRect.left, lessThan(speedRect.left));

      await tester.tap(carFinder);
      expect(openedCarMode, isTrue);
    });
  });

  group('CarModeView UI & controls', () {
    Future<void> pumpCarView(
      WidgetTester tester, {
      required Size surfaceSize,
      VoidCallback? onPause,
      VoidCallback? onNext,
      VoidCallback? onExit,
    }) async {
      tester.view.physicalSize = surfaceSize;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        MaterialApp(
          home: CarModeView(
            metadata: const MediaItem(
              id: 'yt1',
              title: 'Highway Drive Song',
              artist: 'Test Artist',
              extras: {'ytid': 'yt1'},
            ),
            playbackState: PlaybackState(
              playing: true,
              processingState: AudioProcessingState.ready,
            ),
            positionData: PositionData(
              const Duration(seconds: 42),
              const Duration(seconds: 90),
              const Duration(seconds: 210),
            ),
            upNextTitle: 'Next Anthem',
            accentColor: const Color(0xFFE53935),
            isLiked: true,
            shuffleEnabled: false,
            repeatMode: AudioServiceRepeatMode.none,
            hasPrevious: true,
            hasNext: true,
            playbackSpeed: 1.15,
            playbackPitch: 1,
            onPlay: () {},
            onPause: onPause ?? () {},
            onReplay: () {},
            onPrevious: () {},
            onNext: onNext ?? () {},
            onSeek: (_) {},
            onToggleLike: () {},
            onToggleShuffle: () {},
            onCycleRepeat: () {},
            onExit: onExit ?? () {},
          ),
        ),
      );
      await tester.pump();
    }

    testWidgets('renders cleanly in portrait & handles controls', (
      tester,
    ) async {
      var paused = false;
      var skippedNext = false;
      var exited = false;

      await pumpCarView(
        tester,
        surfaceSize: const Size(412, 915),
        onPause: () => paused = true,
        onNext: () => skippedNext = true,
        onExit: () => exited = true,
      );

      expect(tester.takeException(), isNull);
      expect(find.text('CAR MODE'), findsOneWidget);
      expect(find.text('1.15x'), findsOneWidget);
      expect(find.text('Up next: Next Anthem'), findsOneWidget);

      await tester.tap(find.byIcon(FluentIcons.pause_24_filled));
      await tester.tap(find.byIcon(FluentIcons.next_24_filled));
      await tester.tap(find.text('Exit'));

      expect(paused, isTrue);
      expect(skippedNext, isTrue);
      expect(exited, isTrue);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('renders cleanly without overflow in compact & landscape', (
      tester,
    ) async {
      await pumpCarView(tester, surfaceSize: const Size(360, 640));
      expect(tester.takeException(), isNull);

      await pumpCarView(tester, surfaceSize: const Size(844, 390));
      expect(tester.takeException(), isNull);
      expect(find.text('CAR MODE'), findsOneWidget);
      expect(find.byIcon(FluentIcons.next_24_filled), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    });
  });
}

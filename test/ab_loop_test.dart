import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/models/ab_loop_state.dart';
import 'package:musify/models/position_data.dart';
import 'package:musify/widgets/now_playing/now_playing_controls.dart';
import 'package:musify/widgets/position_slider.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('nit_music_ab_loop_test_');
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox('settings'),
      Hive.openBox('user'),
      Hive.openBox('userNoBackup'),
      Hive.openBox('cache'),
    ]);
  });

  tearDownAll(() async {
    abLoopNotifier.value = AbLoopState.empty;
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('AbLoopState logic', () {
    test('validates start/end order, 1s min gap, clamping, and loopback check', () {
      const inactive = AbLoopState(start: Duration(seconds: 45));
      expect(inactive.hasStart, isTrue);
      expect(inactive.isActive, isFalse);
      expect(inactive.shouldLoopBack(const Duration(seconds: 60)), isFalse);

      const active = AbLoopState(
        start: Duration(seconds: 45),
        end: Duration(seconds: 75),
        songId: 'song1',
      );
      expect(active.isActive, isTrue);
      expect(active.shouldLoopBack(const Duration(seconds: 45)), isFalse);
      expect(active.shouldLoopBack(const Duration(seconds: 74)), isFalse);
      expect(active.shouldLoopBack(const Duration(seconds: 75)), isTrue);
      expect(active.shouldLoopBack(const Duration(seconds: 80)), isTrue);

      // Reversed points normalize into ascending [start, end].
      final swapped = AbLoopState.normalizeRange(
        start: const Duration(seconds: 75),
        end: const Duration(seconds: 45),
        trackDuration: const Duration(seconds: 180),
      );
      expect(swapped?.start, const Duration(seconds: 45));
      expect(swapped?.end, const Duration(seconds: 75));

      // Too-close points expand cleanly to minimum 1s loop within track duration.
      final minExpanded = AbLoopState.normalizeRange(
        start: const Duration(seconds: 45),
        end: const Duration(seconds: 45),
        trackDuration: const Duration(seconds: 180),
      );
      expect(minExpanded?.start, const Duration(seconds: 45));
      expect(minExpanded?.end, const Duration(seconds: 46));
    });
  });

  group('PositionSlider A-B loop indicator', () {
    testWidgets('shows A-only badge, active A-B pill, tap & clear callbacks', (
      tester,
    ) async {
      final controller = StreamController<PositionData>.broadcast();
      addTearDown(controller.close);
      final loopNotifier = ValueNotifier<AbLoopState>(AbLoopState.empty);
      addTearDown(loopNotifier.dispose);
      var sheetOpened = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 280),
                child: PositionSlider(
                  positionDataStream: controller.stream,
                  abLoopListenable: loopNotifier,
                  onSeek: (_) async {},
                  onAbLoopTap: () => sheetOpened = true,
                  onClearAbLoop: () => loopNotifier.value = AbLoopState.empty,
                ),
              ),
            ),
          ),
        ),
      );

      controller.add(
        PositionData(
          const Duration(seconds: 50),
          const Duration(seconds: 90),
          const Duration(seconds: 180),
        ),
      );
      await tester.pumpAndSettle();

      // Mark A at 0:45 -> displays A 00:45 • B?
      loopNotifier.value = const AbLoopState(start: Duration(seconds: 45));
      await tester.pumpAndSettle();
      expect(find.text('A 00:45 • B?'), findsOneWidget);

      // Mark B at 1:15 -> displays 00:45 ⇄ 01:15 pill.
      loopNotifier.value = const AbLoopState(
        start: Duration(seconds: 45),
        end: Duration(seconds: 75),
      );
      await tester.pumpAndSettle();
      expect(find.text('00:45 ⇄ 01:15'), findsOneWidget);

      await tester.tap(find.text('00:45 ⇄ 01:15'));
      await tester.pump();
      expect(sheetOpened, isTrue);

      await tester.tap(find.byIcon(FluentIcons.dismiss_16_regular));
      await tester.pumpAndSettle();
      expect(loopNotifier.value, AbLoopState.empty);
      expect(find.text('00:45 ⇄ 01:15'), findsNothing);
    });
  });

  group('PlayerActionButtons A-B button integration', () {
    testWidgets('renders A-B loop button and shows active badge when set', (
      tester,
    ) async {
      abLoopNotifier.value = const AbLoopState(
        start: Duration(seconds: 45),
        end: Duration(seconds: 75),
      );
      const item = MediaItem(
        id: 'yt_ab',
        title: 'Chorus Loop Track',
        extras: {'ytid': 'yt_ab'},
      );

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: PlayerActionButtons(audioId: 'yt_ab', metadata: item),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('AB'), findsOneWidget);
      expect(
        find.byIcon(FluentIcons.arrow_repeat_all_24_filled),
        findsOneWidget,
      );
    });
  });
}

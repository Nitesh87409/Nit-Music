import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musify/models/position_data.dart';
import 'package:musify/widgets/position_slider.dart';

void main() {
  group('PositionSlider reset & mid-load seek UI', () {
    testWidgets(
      'resets position cleanly when track switches to 0:00 and allows scrubbing before playback starts',
      (tester) async {
        final controller = StreamController<PositionData>.broadcast();
        addTearDown(controller.close);
        final soughtPositions = <Duration>[];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PositionSlider(
                positionDataStream: controller.stream,
                onSeek: (pos) async => soughtPositions.add(pos),
              ),
            ),
          ),
        );

        // Track 1 is playing at 01:35 / 04:00.
        controller.add(
          PositionData(
            const Duration(seconds: 95),
            const Duration(seconds: 120),
            const Duration(seconds: 240),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('01:35'), findsOneWidget);
        expect(find.text('04:00'), findsOneWidget);

        // Switch to Track 2 (loading at 00:00 with known metadata 03:00).
        controller.add(
          PositionData(
            Duration.zero,
            Duration.zero,
            const Duration(seconds: 180),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('00:00'), findsOneWidget);
        expect(find.text('03:00'), findsOneWidget);

        // Drag slider to middle-right while still loading at 00:00.
        final sliderBox = tester.getRect(find.byType(Slider));
        await tester.dragFrom(sliderBox.centerLeft + const Offset(10, 0), const Offset(200, 0));
        await tester.pumpAndSettle();

        expect(soughtPositions, hasLength(1));
        expect(soughtPositions.first.inSeconds, greaterThan(30));
      },
    );
  });
}

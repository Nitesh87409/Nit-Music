import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musify/widgets/sliding_player_overlay.dart';

void main() {
  group('resolvePlayerOverlayTarget', () {
    test('snaps by velocity when flicked quickly', () {
      expect(
        resolvePlayerOverlayTarget(
          progress: 0.92,
          velocity: 500,
          draggingDown: true,
        ),
        0,
      );
      expect(
        resolvePlayerOverlayTarget(
          progress: 0.12,
          velocity: -500,
          draggingDown: false,
        ),
        1,
      );
    });

    test('uses directional distance thresholds on slow release', () {
      expect(
        resolvePlayerOverlayTarget(
          progress: 0.85,
          velocity: 20,
          draggingDown: true,
        ),
        1,
      );
      expect(
        resolvePlayerOverlayTarget(
          progress: 0.65,
          velocity: 20,
          draggingDown: true,
        ),
        0,
      );
      expect(
        resolvePlayerOverlayTarget(
          progress: 0.35,
          velocity: -20,
          draggingDown: false,
        ),
        1,
      );
      expect(
        resolvePlayerOverlayTarget(
          progress: 0.15,
          velocity: -20,
          draggingDown: false,
        ),
        0,
      );
    });
  });

  group('SlidingPlayerOverlay live drag & transition', () {
    testWidgets('follows finger downward and settles cleanly into mini player', (
      tester,
    ) async {
      late AnimationController controller;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) {
                return _OverlayHarness(
                  onCreated: (c) => controller = c,
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();

      expect(controller.value, 1.0);
      expect(find.byKey(const Key('expanded_card')), findsOneWidget);
      final miniOpacityWhenOpen = tester.widget<Opacity>(
        find.ancestor(
          of: find.byKey(const Key('mini_card')),
          matching: find.byType(Opacity),
        ).first,
      );
      expect(miniOpacityWhenOpen.opacity, 0.0);

      // Start dragging down ~35% of screen height without releasing yet.
      final gesture = await tester.startGesture(const Offset(200, 250));
      await gesture.moveBy(const Offset(0, 260));
      await tester.pump();

      // Live finger tracking: controller.value dropped proportionally while holding!
      expect(controller.value, lessThan(0.8));
      expect(controller.value, greaterThan(0.2));

      await gesture.up();
      await tester.pumpAndSettle();

      expect(controller.value, 0.0);
      expect(find.byKey(const Key('expanded_card')), findsNothing);
      final miniOpacityWhenClosed = tester.widget<Opacity>(
        find.ancestor(
          of: find.byKey(const Key('mini_card')),
          matching: find.byType(Opacity),
        ).first,
      );
      expect(miniOpacityWhenClosed.opacity, 1.0);

      // Dragging upward on mini player opens full player again cleanly without cancelling mid-drag.
      final upGesture = await tester.startGesture(
        tester.getCenter(find.byKey(const Key('mini_card'))),
      );
      await upGesture.moveBy(const Offset(0, -120));
      await tester.pump();
      await upGesture.moveBy(const Offset(0, -160));
      await tester.pump();
      expect(controller.value, greaterThan(0.25));
      expect(controller.value, lessThan(0.95));

      await upGesture.up();
      await tester.pumpAndSettle();

      expect(controller.value, 1.0);
      expect(find.byKey(const Key('expanded_card')), findsOneWidget);
    });

    testWidgets(
      'collapses expanded overlay cleanly when isVisible becomes false',
      (tester) async {
        late AnimationController controller;
        final isVisible = ValueNotifier<bool>(true);
        addTearDown(isVisible.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: isVisible,
                builder: (context, visible, _) {
                  return _OverlayHarness(
                    isVisible: visible,
                    onCreated: (c) => controller = c,
                  );
                },
              ),
            ),
          ),
        );
        await tester.pump();

        expect(controller.value, 1.0);
        expect(find.byKey(const Key('expanded_card')), findsOneWidget);

        isVisible.value = false;
        await tester.pumpAndSettle();

        expect(controller.value, 0.0);
        expect(find.byKey(const Key('expanded_card')), findsNothing);
        expect(find.byKey(const Key('mini_card')), findsNothing);
      },
    );

    testWidgets(
      'resets expanded overlay immediately when hidden inside disabled TickerMode',
      (tester) async {
        late AnimationController controller;
        final isVisible = ValueNotifier<bool>(true);
        addTearDown(isVisible.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: TickerMode(
                enabled: false,
                child: ValueListenableBuilder<bool>(
                  valueListenable: isVisible,
                  builder: (context, visible, _) {
                    return _OverlayHarness(
                      isVisible: visible,
                      onCreated: (c) => controller = c,
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        expect(controller.value, 1.0);

        isVisible.value = false;
        await tester.pump();
        await tester.pump();

        expect(controller.value, 0.0);
        expect(find.byKey(const Key('expanded_card')), findsNothing);
      },
    );
  });
}

class _OverlayHarness extends StatefulWidget {
  const _OverlayHarness({required this.onCreated, this.isVisible = true});
  final ValueChanged<AnimationController> onCreated;
  final bool isVisible;

  @override
  State<_OverlayHarness> createState() => _OverlayHarnessState();
}

class _OverlayHarnessState extends State<_OverlayHarness>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      value: 1,
      duration: const Duration(milliseconds: 300),
    );
    widget.onCreated(_controller);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SlidingPlayerOverlay(
      animationController: _controller,
      isVisible: widget.isVisible,
      bottomMargin: 56,
      miniPlayerBuilder: (onTap) => GestureDetector(
        key: const Key('mini_card'),
        onTap: onTap,
        child: const SizedBox(height: 68, child: Text('Mini')),
      ),
      expandedPlayerBuilder: (anim, onClose, onStart, onUpdate, onEnd) {
        return GestureDetector(
          key: const Key('expanded_card'),
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: (_) => onStart(),
          onVerticalDragUpdate: (d) => onUpdate(d.primaryDelta ?? 0),
          onVerticalDragEnd: (d) => onEnd(d.primaryVelocity ?? 0),
          child: const SizedBox.expand(child: Center(child: Text('Full'))),
        );
      },
    );
  }
}

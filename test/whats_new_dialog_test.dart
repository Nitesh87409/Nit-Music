import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:musify/constants/version.dart';
import 'package:musify/services/update_manager.dart';

void main() {
  group('What\'s New one-time preview', () {
    late Directory tempDir;

    setUpAll(() async {
      tempDir = await Directory.systemTemp.createTemp('musify_whats_new_test_');
      Hive.init(tempDir.path);
      await Hive.openBox('settings');
    });

    tearDownAll(() async {
      await Hive.close();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('shouldShowWhatsNew only triggers once for the target version', () {
      expect(
        shouldShowWhatsNew(lastSeenVersion: null),
        isTrue,
      );

      expect(
        shouldShowWhatsNew(lastSeenVersion: '10.1.89'),
        isTrue,
      );

      expect(
        shouldShowWhatsNew(lastSeenVersion: '10.1.90'),
        isFalse,
      );

      expect(
        shouldShowWhatsNew(
          lastSeenVersion: null,
          currentVersion: '10.1.91',
        ),
        isFalse,
      );
    });

    testWidgets(
      'maybeShowWhatsNewDialog opens once, marks version seen, and dismisses cleanly',
      (tester) async {
        tester.view.physicalSize = const Size(1080, 2220);
        tester.view.devicePixelRatio = 3.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        late BuildContext capturedContext;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) {
                capturedContext = context;
                return const Scaffold(body: SizedBox.shrink());
              },
            ),
          ),
        );

        final future = maybeShowWhatsNewDialog(capturedContext);
        await tester.pumpAndSettle();

        expect(find.text("What's New"), findsOneWidget);
        expect(find.text('v$whatsNewVersion'), findsOneWidget);
        expect(find.text('16:9 Playlist Collages'), findsOneWidget);
        expect(find.text('Playlist Import & Resume Fixes'), findsOneWidget);
        expect(Hive.box('settings').get(whatsNewSeenKey), appVersion);

        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();
        await future;

        expect(find.text("What's New"), findsNothing);

        // Second call never re-opens the dialog.
        await maybeShowWhatsNewDialog(capturedContext);
        await tester.pumpAndSettle();
        expect(find.text("What's New"), findsNothing);
      },
    );

    testWidgets('WhatsNewDialog fits without overflow on compact screens', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () {
                  showDialog<void>(
                    context: context,
                    builder: (_) => const WhatsNewDialog(),
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('Got it'), findsOneWidget);

      await tester.tap(find.text('Got it'));
      await tester.pumpAndSettle();
      expect(find.text("What's New"), findsNothing);
    });
  });
}

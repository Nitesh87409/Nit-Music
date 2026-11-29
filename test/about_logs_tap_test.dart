import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musify/constants/version.dart';
import 'package:musify/localization/app_localizations.dart';
import 'package:musify/screens/about_page.dart';
import 'package:musify/services/logger_service.dart';

void main() {
  Widget wrapWithApp(Widget child) {
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: child,
    );
  }

  group('AboutPage 7-tap version log copy', () {
    testWidgets('copies logs and shows toast only on the 7th tap', (
      tester,
    ) async {
      var copyCalls = 0;
      final toastMessages = <String>[];

      await tester.pumpWidget(
        wrapWithApp(
          AboutPage(
            copyLogsOverride: (context) async {
              copyCalls++;
              return 'Logs copied successfully.';
            },
            showToastOverride: (context, message) {
              toastMessages.add(message);
            },
          ),
        ),
      );
      await tester.pump();

      final versionFinder = find.text('v$appVersion');
      expect(versionFinder, findsOneWidget);

      for (var i = 0; i < 6; i++) {
        await tester.tap(versionFinder);
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(copyCalls, 0);
      expect(toastMessages, isEmpty);

      await tester.tap(versionFinder);
      await tester.pumpAndSettle();

      expect(copyCalls, 1);
      expect(toastMessages, ['Logs copied successfully.']);

      // Counter resets after triggering so another 7 taps works cleanly.
      for (var i = 0; i < 6; i++) {
        await tester.tap(versionFinder);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(copyCalls, 1);

      await tester.tap(versionFinder);
      await tester.pumpAndSettle();
      expect(copyCalls, 2);
      expect(toastMessages, [
        'Logs copied successfully.',
        'Logs copied successfully.',
      ]);
    });

    testWidgets('accumulates 7 taps cleanly within the tap window', (
      tester,
    ) async {
      var copyCalls = 0;

      await tester.pumpWidget(
        wrapWithApp(
          AboutPage(
            copyLogsOverride: (context) async {
              copyCalls++;
              return 'No logs to copy.';
            },
            showToastOverride: (_, __) {},
          ),
        ),
      );
      await tester.pump();

      final versionFinder = find.text('v$appVersion');

      for (var i = 0; i < 5; i++) {
        await tester.tap(versionFinder);
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(copyCalls, 0);

      await tester.tap(versionFinder);
      await tester.pump(const Duration(milliseconds: 100));
      expect(copyCalls, 0);

      await tester.tap(versionFinder);
      await tester.pumpAndSettle();
      expect(copyCalls, 1);
    });
  });

  group('Logger.copyLogs', () {
    testWidgets('returns empty message when no logs and copies when present', (
      tester,
    ) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copiedText = (call.arguments as Map)['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );

      final testLogger = Logger();
      late BuildContext capturedContext;

      await tester.pumpWidget(
        wrapWithApp(
          Builder(
            builder: (context) {
              capturedContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      );

      final emptyResult = await testLogger.copyLogs(capturedContext);
      expect(emptyResult, 'No logs to copy.');
      expect(copiedText, isNull);

      testLogger.log('Test error location', error: 'Boom');
      final copiedResult = await testLogger.copyLogs(capturedContext);
      expect(copiedResult, 'Logs copied successfully.');
      expect(copiedText, contains('Test error location:Boom'));
    });
  });
}

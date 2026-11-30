import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/localization/app_localizations.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/services/data_manager.dart';
import 'package:musify/services/proxy_manager.dart';
import 'package:musify/widgets/song_bar.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const pathProviderChannel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('musify_tap_skip_test_');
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

  group('Playback tap/skip regression guards', () {
    test('deleteData removes both value and cache timestamp key', () async {
      const cacheKey = 'song_abc123_high_url';
      await addOrUpdateData<String>('cache', cacheKey, 'https://example.com/a');

      final cacheBox = Hive.box('cache');
      expect(cacheBox.get(cacheKey), 'https://example.com/a');
      expect(cacheBox.get('${cacheKey}_date'), isA<DateTime>());

      await deleteData('cache', cacheKey);

      expect(cacheBox.containsKey(cacheKey), isFalse);
      expect(cacheBox.containsKey('${cacheKey}_date'), isFalse);
    });

    test('getResolvedStreamHeaders falls back to primary client headers', () {
      final headers = getResolvedStreamHeaders('unseen_song_id');
      expect(headers, isNotNull);
      expect(headers, isNotEmpty);
    });

    test('fetchSongStreamUrl rejects empty songId cleanly', () async {
      expect(await fetchSongStreamUrl('', false), isNull);
    });

    test('resetDirectClient swaps default client cleanly without error', () {
      final manager = ProxyManager();
      final initialClient = manager.getClientSync();

      manager.resetDirectClient();

      final swappedClient = manager.getClientSync();
      expect(identical(initialClient, swappedClient), isFalse);
    });

    testWidgets(
      'SongBar ignores accidental rapid double-tap within 300ms and allows later tap',
      (tester) async {
        var playCalls = 0;

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: SongBar(
                const {
                  'ytid': 'vid_debounce_1',
                  'title': 'Test Track',
                  'artist': 'Test Artist',
                },
                true,
                onPlay: () => playCalls++,
              ),
            ),
          ),
        );

        final tile = find.text('Test Track');
        await tester.tap(tile);
        await tester.pump();
        await tester.tap(tile);
        await tester.pump();

        expect(playCalls, 1);

        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 320)),
        );
        await tester.tap(tile);
        await tester.pump();

        expect(playCalls, 2);
      },
    );
  });
}

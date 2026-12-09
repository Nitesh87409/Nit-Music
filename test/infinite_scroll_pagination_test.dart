import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/services/recommendation_engine.dart';
import 'package:musify/services/taste_profile_service.dart';

class _OfflineHttpOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    throw const SocketException('Offline test override');
  }
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('nit_music_paging_test_');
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

  group('RecommendationEngine multi-batch seed rotation', () {
    test('selectSeeds returns non-overlapping seeds across pagination batches', () {
      final taste = TasteProfileService();
      final songs = List.generate(
        8,
        (i) => <String, dynamic>{
          'ytid': 'vid_hindi_$i',
          'title': 'Hindi Sad Song $i (Slowed + Reverb)',
          'artist': 'Artist $i',
          'duration': 210,
          'listeningCount': 10 - i,
        },
      );

      final usedSeeds = <String>{};
      final batch1 = RecommendationEngine.selectSeeds(
        recentlyPlayed: songs,
        likedSongs: const [],
        taste: taste,
        excludeYtIds: usedSeeds,
      );
      expect(batch1.length, 3);
      usedSeeds.addAll(batch1.map((s) => s['ytid'].toString()));

      final batch2 = RecommendationEngine.selectSeeds(
        recentlyPlayed: songs,
        likedSongs: const [],
        taste: taste,
        excludeYtIds: usedSeeds,
      );
      expect(batch2.length, 3);
      final batch2Ids = batch2.map((s) => s['ytid'].toString()).toSet();
      expect(batch2Ids.intersection(usedSeeds), isEmpty);

      usedSeeds.addAll(batch2Ids);
      final batch3 = RecommendationEngine.selectSeeds(
        recentlyPlayed: songs,
        likedSongs: const [],
        taste: taste,
        excludeYtIds: usedSeeds,
      );
      expect(batch3.length, 2);
      final batch3Ids = batch3.map((s) => s['ytid'].toString()).toSet();
      expect(batch3Ids.intersection(usedSeeds), isEmpty);
    });
  });

  group('Pagination service fail-safe contracts', () {
    test('getMoreRecommendedSongs degrades safely when offline', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = _OfflineHttpOverrides();
      try {
        final result = await getMoreRecommendedSongs(
          excludeYtIds: {'seed_1'},
          usedSeedIds: {'seed_1'},
          currentRecommendations: const [],
          queryIndex: 0,
        );

        expect(result['songs'], isA<List<dynamic>>());
        expect(result['usedSeedIds'], isA<Set<String>>());
        expect(result['hasMore'], isA<bool>());
      } finally {
        HttpOverrides.global = prevOverrides;
      }
    });

    test('getMorePopularRadioStations degrades safely when offline', () async {
      final prevOverrides = HttpOverrides.current;
      HttpOverrides.global = _OfflineHttpOverrides();
      try {
        final result = await getMorePopularRadioStations(
          excludeYtIds: {'PL_existing'},
        );

        expect(result['stations'], isA<List<dynamic>>());
        expect(result['hasMore'], isA<bool>());
      } finally {
        HttpOverrides.global = prevOverrides;
      }
    });
  });
}

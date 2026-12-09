import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:musify/widgets/skeleton_loader.dart';
import 'package:youtube_explode_dart/src/reverse_engineering/models/youtube_page.dart';
import 'package:youtube_explode_dart/src/reverse_engineering/youtube_http_client.dart';

class _FakePostClient extends http.BaseClient {
  _FakePostClient(this._body);
  final String _body;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.value(utf8.encode(_body)),
      200,
    );
  }
}

void main() {
  group('YoutubePage fast initialData extraction', () {
    test('extracts small var ytInitialData directly', () async {
      final html =
          '<html><body><script>var ytInitialData = {"title":"Small","ok":true};</script></body></html>';
      final result = await YoutubePage.extractInitialDataAsync(html);
      expect(result['title'], 'Small');
      expect(result['ok'], isTrue);
    });

    test('extracts >16KB window["ytInitialData"] cleanly via Isolate.run', () async {
      final bigPadding = List.filled(600, '"track_${'x' * 30}"').join(',');
      final html =
          '<html><head></head><body><script>window["ytInitialData"] = {"items":[$bigPadding],"title":"Big"};</script><script>var junk = {};</script></body></html>';
      expect(html.length, greaterThan(16384));

      final result = await YoutubePage.extractInitialDataAsync(html);
      expect(result['title'], 'Big');
      expect((result['items'] as List).length, 600);
    });

    test('YoutubeHttpClient.sendPost decodes >16KB payload without Isolate capture error', () async {
      final largeBody = jsonEncode({
        'ok': true,
        'items': List.filled(700, 'padding_item_1234567890'),
      });
      expect(largeBody.length, greaterThan(16384));

      final ytHttp = YoutubeHttpClient(_FakePostClient(largeBody));
      try {
        final decoded = await ytHttp.sendPost('next', {'playlistId': 'PL123'});
        expect(decoded['ok'], isTrue);
        expect((decoded['items'] as List).length, 700);
      } finally {
        ytHttp.close();
      }
    });
  });

  group('Lightweight SkeletonLoader', () {
    testWidgets('renders without Shimmer ShaderMask and disposes Ticker cleanly', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                MixCardSkeleton(),
                SongBarSkeleton(),
              ],
            ),
          ),
        ),
      );

      // Advance >50ms to verify shared throttled pulse ticks without throwing.
      await tester.pump(const Duration(milliseconds: 64));
      expect(find.byType(ShaderMask), findsNothing);
      expect(find.byType(Opacity), findsNWidgets(2));

      // Unmount and verify zero active tickers remain.
      await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
      expect(SchedulerBinding.instance.transientCallbackCount, 0);
    });
  });
}

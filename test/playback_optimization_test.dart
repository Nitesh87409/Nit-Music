import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:musify/utilities/playback_prebuffer.dart';

void main() {
  group('parseTotalLengthFromContentRange', () {
    test('parses valid byte content-range headers and ignores unknown', () {
      expect(
        parseTotalLengthFromContentRange('bytes 0-524287/3456789'),
        3456789,
      );
      expect(parseTotalLengthFromContentRange('bytes 0-10/*'), isNull);
      expect(parseTotalLengthFromContentRange(null), isNull);
    });
  });

  group('SongAudioPrebufferCache & PrebufferedStreamAudioSource', () {
    late HttpServer server;
    late Uint8List payload;
    late List<String?> receivedRanges;
    late List<String?> receivedUserAgents;
    var forceStatusOnOffset = false;

    setUp(() async {
      receivedRanges = <String?>[];
      receivedUserAgents = <String?>[];
      forceStatusOnOffset = false;

      payload = Uint8List.fromList(
        List<int>.generate(40000, (i) => (i * 17 + 3) % 256),
      );

      (server = await HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      )).listen((request) async {
        final rangeHeader = request.headers.value(HttpHeaders.rangeHeader);
        receivedRanges.add(rangeHeader);
        receivedUserAgents.add(request.headers.value('user-agent'));

        if (request.uri.path == '/no-range-200') {
          request.response
            ..statusCode = HttpStatus.ok
            ..contentLength = payload.length
            ..add(payload);
          await request.response.close();
          return;
        }

        if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
          final parts = rangeHeader.substring(6).split('-');
          final start = int.parse(parts[0]);
          final end = (parts.length > 1 && parts[1].isNotEmpty)
              ? int.parse(parts[1])
              : payload.length - 1;
          final clampedEnd = end >= payload.length ? payload.length - 1 : end;

          if (forceStatusOnOffset && start > 0) {
            request.response.statusCode = HttpStatus.forbidden;
            await request.response.close();
            return;
          }

          final slice = payload.sublist(start, clampedEnd + 1);
          request.response
            ..statusCode = HttpStatus.partialContent
            ..headers.set(HttpHeaders.contentTypeHeader, 'audio/mp4')
            ..headers.set(HttpHeaders.acceptRangesHeader, 'bytes')
            ..headers.set(
              HttpHeaders.contentRangeHeader,
              'bytes $start-$clampedEnd/${payload.length}',
            )
            ..contentLength = slice.length
            ..add(slice);
          await request.response.close();
          return;
        }

        request.response
          ..statusCode = HttpStatus.ok
          ..contentLength = payload.length
          ..add(payload);
        await request.response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test(
      'prefetches only prefix bytes, serves prefix from RAM, and stitches tail',
      () async {
        final cache = SongAudioPrebufferCache(prefixByteLimit: 10000);
        final url = 'http://127.0.0.1:${server.port}/audio.m4a';

        final entry = await cache.prefetch(
          'vid1',
          url,
          headers: const {'user-agent': 'visionOS-client'},
        );

        expect(entry, isNotNull);
        expect(entry!.prefixBytes.length, 10000);
        expect(entry.totalLength, payload.length);
        expect(receivedRanges, ['bytes=0-9999']);
        expect(receivedUserAgents, ['visionOS-client']);

        final source = PrebufferedStreamAudioSource(entry);

        // Inside prefix -> zero network requests.
        final headResp = await source.request(0, 2048);
        final headBytes = (await headResp.stream.toList())
            .expand((c) => c)
            .toList();
        expect(headBytes, payload.sublist(0, 2048));
        expect(receivedRanges.length, 1);

        // Full stream -> prefix from RAM + tail starts exactly at byte 10000.
        final fullResp = await source.request(0);
        final fullBytes = (await fullResp.stream.toList())
            .expand((c) => c)
            .toList();
        expect(fullBytes.length, payload.length);
        expect(fullBytes, payload);
        expect(receivedRanges, ['bytes=0-9999', 'bytes=10000-39999']);
        expect(receivedUserAgents, ['visionOS-client', 'visionOS-client']);

        // Direct seek past prefix -> fetches exact range.
        final seekResp = await source.request(25000, 26000);
        final seekBytes = (await seekResp.stream.toList())
            .expand((c) => c)
            .toList();
        expect(seekResp.offset, 25000);
        expect(seekResp.contentLength, 1000);
        expect(seekResp.sourceLength, payload.length);
        expect(seekBytes, payload.sublist(25000, 26000));
        expect(receivedRanges.last, 'bytes=25000-25999');
      },
    );

    test(
      'aborts prebuffer on non-range 200 larger than prefix limit and fails fast on 403 seek',
      () async {
        final cache = SongAudioPrebufferCache(prefixByteLimit: 10000);
        final noRangeUrl = 'http://127.0.0.1:${server.port}/no-range-200';
        expect(await cache.prefetch('vidNoRange', noRangeUrl), isNull);

        final rangeUrl = 'http://127.0.0.1:${server.port}/audio.m4a';
        final entry = await cache.prefetch('vid403', rangeUrl);
        expect(entry, isNotNull);

        forceStatusOnOffset = true;
        final source = PrebufferedStreamAudioSource(entry!);
        await expectLater(
          source.request(20000, 22000),
          throwsA(isA<HttpException>()),
        );
      },
    );
  });

  group('PendingSeekTracker', () {
    test(
      'captures seeks while loading, detects in-flight setAudioSource seeks, and ignores stale transitions',
      () {
        final tracker = PendingSeekTracker();

        expect(
          tracker.recordSeekIfLoading(const Duration(seconds: 30)),
          isFalse,
        );

        tracker.beginTransition(1);
        expect(tracker.isLoadingTransition, isTrue);
        expect(tracker.recordSeekIfLoading(const Duration(seconds: 42)), isTrue);
        expect(
          tracker.pendingInitialPositionFor(1),
          const Duration(seconds: 42),
        );

        final baselineVersion = tracker.seekVersion;
        expect(tracker.seekUpdateSince(1, baselineVersion), isNull);

        expect(tracker.recordSeekIfLoading(const Duration(seconds: 75)), isTrue);
        expect(
          tracker.seekUpdateSince(1, baselineVersion),
          const Duration(seconds: 75),
        );

        tracker
          ..beginTransition(2)
          ..endTransition(1);
        expect(tracker.isLoadingTransition, isTrue);
        expect(tracker.activeTransitionId, 2);

        tracker.endTransition(2);
        expect(tracker.isLoadingTransition, isFalse);
        expect(tracker.activePendingPosition, isNull);
      },
    );
  });

  group('computeSmoothHardwareVolumeMultiplier', () {
    test('softens low steps 2..6 smoothly while keeping step 1 and 7..max at 1.0', () {
      // Mute / minimum audible step stay untouched at 1.0.
      expect(computeSmoothHardwareVolumeMultiplier(0, 16), 1.0);
      expect(computeSmoothHardwareVolumeMultiplier(1, 16), 1.0);

      // Low hardware steps rise monotonically from 0.40 up toward 1.0.
      final step2 = computeSmoothHardwareVolumeMultiplier(2, 16);
      final step3 = computeSmoothHardwareVolumeMultiplier(3, 16);
      final step4 = computeSmoothHardwareVolumeMultiplier(4, 16);
      final step5 = computeSmoothHardwareVolumeMultiplier(5, 16);
      final step6 = computeSmoothHardwareVolumeMultiplier(6, 16);
      expect(step2, closeTo(0.40, 0.001));
      expect(step3, greaterThan(step2));
      expect(step4, greaterThan(step3));
      expect(step5, greaterThan(step4));
      expect(step6, greaterThan(step5));
      expect(step6, lessThan(1.0));

      // Mid-to-max steps stay at full 1.0 loudness.
      for (var i = 7; i <= 16; i++) {
        expect(computeSmoothHardwareVolumeMultiplier(i, 16), 1.0);
      }

      // 15-step devices & invalid max bounds handle safely.
      expect(computeSmoothHardwareVolumeMultiplier(2, 15), closeTo(0.40, 0.001));
      expect(computeSmoothHardwareVolumeMultiplier(7, 15), 1.0);
      expect(computeSmoothHardwareVolumeMultiplier(1, 0), 1.0);
    });
  });
}

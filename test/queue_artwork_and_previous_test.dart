import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:musify/widgets/no_artwork_cube.dart';
import 'package:musify/widgets/song_artwork.dart';

void main() {
  group('buildArtworkCandidateUrls', () {
    test('filters null, blank, literal null, and non-HTTP entries while preserving order', () {
      final urls = buildArtworkCandidateUrls(
        urls: [
          null,
          '',
          '   ',
          'null',
          '/storage/emulated/0/Music/cover.jpg',
          'file:///tmp/cover.jpg',
          'https://example.com/a.jpg',
          'http://example.com/b.jpg',
          'https://example.com/a.jpg',
        ],
      );

      expect(urls, [
        'https://example.com/a.jpg',
        'http://example.com/b.jpg',
      ]);
    });

    test('appends YouTube hqdefault and mqdefault fallbacks when ytid is provided', () {
      final urls = buildArtworkCandidateUrls(
        urls: ['https://i.ytimg.com/vi/abc123XYZ/maxresdefault.jpg'],
        ytid: 'abc123XYZ',
      );

      expect(urls, [
        'https://i.ytimg.com/vi/abc123XYZ/maxresdefault.jpg',
        'https://i.ytimg.com/vi/abc123XYZ/hqdefault.jpg',
        'https://i.ytimg.com/vi/abc123XYZ/mqdefault.jpg',
      ]);
    });

    test('extracts video id from ytimg URL when ytid is omitted and avoids duplicates', () {
      final urls = buildArtworkCandidateUrls(
        urls: [
          'https://i.ytimg.com/vi/vid999/sddefault.jpg',
          'https://i.ytimg.com/vi/vid999/hqdefault.jpg',
        ],
      );

      expect(urls, [
        'https://i.ytimg.com/vi/vid999/sddefault.jpg',
        'https://i.ytimg.com/vi/vid999/hqdefault.jpg',
        'https://i.ytimg.com/vi/vid999/mqdefault.jpg',
      ]);
    });
  });

  group('FallbackNetworkArtwork', () {
    testWidgets('renders NullArtworkWidget when no valid HTTP artwork candidate exists', (
      tester,
    ) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FallbackNetworkArtwork(
              urls: [null, '', 'null', '/local/cover.jpg'],
              width: 48,
              height: 48,
              borderRadius: 8,
            ),
          ),
        ),
      );

      expect(find.byType(NullArtworkWidget), findsOneWidget);
    });

    testWidgets('uses themed surface placeholder instead of blank white box while loading', (
      tester,
    ) async {
      const placeholderColor = Color(0xFF223344);

      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: FallbackNetworkArtwork(
              urls: ['https://i.ytimg.com/vi/abc123/maxresdefault.jpg'],
              ytid: 'abc123',
              width: 48,
              height: 48,
              borderRadius: 8,
              placeholderColor: placeholderColor,
            ),
          ),
        ),
      );

      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Container &&
              widget.decoration is BoxDecoration &&
              (widget.decoration! as BoxDecoration).color == placeholderColor,
        ),
        findsOneWidget,
      );
    });
  });
}

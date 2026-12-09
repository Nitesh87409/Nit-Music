import 'dart:convert';
import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

class ArtworkProvider {
  ArtworkProvider._();

  static const int _maxCacheEntries = 250;
  static final Map<String, ImageProvider> _cache = {};

  static ImageProvider get(
    String artwork, {
    int? maxWidth,
    int? maxHeight,
  }) {
    if (artwork.isEmpty) throw ArgumentError('artwork must not be empty');

    final cacheKey = '$artwork|${maxWidth ?? ''}|${maxHeight ?? ''}';
    final cached = _cache[cacheKey];
    if (cached != null) return cached;

    late ImageProvider provider;
    try {
      if (artwork.startsWith('http')) {
        provider = CachedNetworkImageProvider(
          artwork,
          maxWidth: maxWidth,
          maxHeight: maxHeight,
        );
      } else if (artwork.startsWith('data:image')) {
        final commaIdx = artwork.indexOf(',');
        if (commaIdx == -1) throw Exception('invalid base64 image');
        final bytes = base64Decode(artwork.substring(commaIdx + 1));
        provider = MemoryImage(bytes);
      } else if (!kIsWeb &&
          (artwork.startsWith('file://') || artwork.startsWith('/'))) {
        final path = artwork.replaceFirst('file://', '');
        provider = FileImage(File(path));
      } else {
        provider = AssetImage(artwork);
      }
    } catch (_) {
      provider = const AssetImage('assets/placeholder.png');
    }

    if (_cache.length >= _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
    _cache[cacheKey] = provider;
    return provider;
  }

  static void clearCache() => _cache.clear();
}

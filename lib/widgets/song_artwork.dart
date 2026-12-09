import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:musify/widgets/no_artwork_cube.dart';
import 'package:musify/widgets/spinner.dart';

final RegExp _ytImgVideoIdPattern = RegExp(
  r'(?:i\.ytimg\.com|img\.youtube\.com)/vi/([^/?#]+)',
  caseSensitive: false,
);

/// Builds a deduplicated, ordered list of candidate HTTP artwork URLs with
/// reliable YouTube `hqdefault` / `mqdefault` fallbacks when `ytid` is known.
List<String> buildArtworkCandidateUrls({
  required List<String?> urls,
  String? ytid,
}) {
  final result = <String>[];
  var extractedId =
      (ytid != null && ytid.trim().isNotEmpty && ytid.trim() != 'null')
      ? ytid.trim()
      : null;

  void addUnique(String? raw) {
    final value = raw?.trim() ?? '';
    if (value.isEmpty || value == 'null') return;
    final lower = value.toLowerCase();
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) return;
    extractedId ??= _ytImgVideoIdPattern.firstMatch(value)?.group(1);
    if (!result.contains(value)) {
      result.add(value);
    }
  }

  for (final u in urls) {
    addUnique(u);
  }
  if (extractedId != null && !extractedId!.contains('/')) {
    addUnique('https://i.ytimg.com/vi/$extractedId/hqdefault.jpg');
    addUnique('https://i.ytimg.com/vi/$extractedId/mqdefault.jpg');
  }
  return result;
}

/// Renders compact track artwork with sequential multi-URL fallback before
/// falling back to [NullArtworkWidget] (never leaving a blank white box).
class FallbackNetworkArtwork extends StatelessWidget {
  const FallbackNetworkArtwork({
    super.key,
    required this.urls,
    required this.width,
    required this.height,
    required this.borderRadius,
    this.ytid,
    this.iconSize,
    this.placeholderColor,
  });

  final List<String?> urls;
  final String? ytid;
  final double width;
  final double height;
  final double borderRadius;
  final double? iconSize;
  final Color? placeholderColor;

  @override
  Widget build(BuildContext context) {
    final resolved = buildArtworkCandidateUrls(urls: urls, ytid: ytid);
    final effectiveIconSize = iconSize ?? height * 0.48;
    if (resolved.isEmpty) {
      return SizedBox(
        width: width,
        height: height,
        child: NullArtworkWidget(
          size: height,
          borderRadius: borderRadius,
          iconSize: effectiveIconSize,
        ),
      );
    }
    return _FallbackArtworkAttempt(
      urls: resolved,
      index: 0,
      width: width,
      height: height,
      borderRadius: borderRadius,
      iconSize: effectiveIconSize,
      placeholderColor:
          placeholderColor ??
          Theme.of(context).colorScheme.surfaceContainerHighest,
    );
  }
}

class _FallbackArtworkAttempt extends StatelessWidget {
  const _FallbackArtworkAttempt({
    required this.urls,
    required this.index,
    required this.width,
    required this.height,
    required this.borderRadius,
    required this.iconSize,
    required this.placeholderColor,
  });

  final List<String> urls;
  final int index;
  final double width;
  final double height;
  final double borderRadius;
  final double iconSize;
  final Color placeholderColor;

  @override
  Widget build(BuildContext context) {
    return CachedNetworkImage(
      width: width,
      height: height,
      imageUrl: urls[index],
      memCacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
      imageBuilder: (_, imageProvider) => ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: Image(
          image: imageProvider,
          width: width,
          height: height,
          fit: BoxFit.cover,
        ),
      ),
      placeholder: (_, __) => Container(
        width: width,
        height: height,
        decoration: BoxDecoration(
          color: placeholderColor,
          borderRadius: BorderRadius.circular(borderRadius),
        ),
      ),
      errorWidget: (_, __, ___) {
        if (index + 1 < urls.length) {
          return _FallbackArtworkAttempt(
            urls: urls,
            index: index + 1,
            width: width,
            height: height,
            borderRadius: borderRadius,
            iconSize: iconSize,
            placeholderColor: placeholderColor,
          );
        }
        return SizedBox(
          width: width,
          height: height,
          child: NullArtworkWidget(
            size: height,
            borderRadius: borderRadius,
            iconSize: iconSize,
          ),
        );
      },
    );
  }
}

class SongArtworkWidget extends StatelessWidget {
  const SongArtworkWidget({
    super.key,
    required this.size,
    required this.metadata,
    this.width,
    this.height,
    this.borderRadius = 10.0,
    this.errorWidgetIconSize = 20.0,
  });
  final double size;
  final double? width;
  final double? height;
  final MediaItem metadata;
  final double borderRadius;
  final double errorWidgetIconSize;

  @override
  Widget build(BuildContext context) {
    final effectiveWidth = width ?? size;
    final effectiveHeight = height ?? size;

    return metadata.artUri?.scheme == 'file'
        ? SizedBox(
            width: effectiveWidth,
            height: effectiveHeight,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(borderRadius),
              child: Image.file(
                File(metadata.extras?['artWorkPath']),
                fit: BoxFit.cover,
              ),
            ),
          )
        : CachedNetworkImage(
            width: effectiveWidth,
            height: effectiveHeight,
            imageUrl: metadata.artUri.toString(),
            memCacheWidth: (effectiveWidth * MediaQuery.devicePixelRatioOf(context)).round(),
            memCacheHeight: (effectiveHeight * MediaQuery.devicePixelRatioOf(context)).round(),
            imageBuilder: (context, imageProvider) => ClipRRect(
              borderRadius: BorderRadius.circular(borderRadius),
              child: Image(image: imageProvider, fit: BoxFit.cover),
            ),
            placeholder: (context, url) => const Spinner(),
            errorWidget: (context, url, error) =>
                NullArtworkWidget(iconSize: errorWidgetIconSize),
          );
  }
}

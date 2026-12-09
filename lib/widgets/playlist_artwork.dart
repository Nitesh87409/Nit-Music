import 'dart:io';
import 'dart:math';

import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:musify/utilities/artwork_provider.dart';
import 'package:musify/widgets/no_artwork_cube.dart';
import 'package:musify/widgets/song_artwork.dart';

/// Picks up to [maxCount] varied song maps from [playlistData]['list'] that
/// have valid artwork candidates, using a deterministic seed per playlist
/// (keyed by id/title and track count) so the collage updates when songs change
/// without flickering on scroll or rebuilds.
List<Map> pickPlaylistCollageSongs(Map? playlistData, {int maxCount = 4}) {
  if (playlistData == null || maxCount <= 0) return const [];
  final fullList = playlistData['list'];
  final previewList = playlistData['previewSongs'];
  final rawList = (fullList is List && fullList.isNotEmpty)
      ? fullList
      : previewList;
  if (rawList is! List || rawList.isEmpty) return const [];

  final uniqueEntries = <String, Map>{};
  for (final item in rawList) {
    if (item is! Map) continue;
    final ytid = item['ytid']?.toString().trim() ?? '';
    final candidates = buildArtworkCandidateUrls(
      urls: [
        item['lowResImage']?.toString(),
        item['image']?.toString(),
        item['highResImage']?.toString(),
      ],
      ytid: ytid.isEmpty ? null : ytid,
    );
    final localPath = item['artworkPath']?.toString().trim() ?? '';
    if (candidates.isEmpty && localPath.isEmpty) continue;

    final dedupeKey = ytid.isNotEmpty
        ? 'id:$ytid'
        : (candidates.isNotEmpty ? 'url:${candidates.first}' : 'file:$localPath');
    uniqueEntries.putIfAbsent(dedupeKey, () => item);
  }

  if (uniqueEntries.isEmpty) return const [];
  final entries = uniqueEntries.values.toList(growable: false);
  if (entries.length <= maxCount) return entries;

  final seedSource =
      '${playlistData['ytid'] ?? playlistData['title'] ?? ''}|${rawList.length}';
  var seed = 0;
  for (final unit in seedSource.codeUnits) {
    seed = (seed * 31 + unit) & 0x7fffffff;
  }
  final rng = Random(seed);
  final pool = List<Map>.from(entries);
  final selected = <Map>[];
  for (var i = 0; i < maxCount && pool.isNotEmpty; i++) {
    final pickIndex = rng.nextInt(pool.length);
    selected.add(pool.removeAt(pickIndex));
  }
  return selected;
}

/// Renders a 1-to-4 song thumbnail collage inside a rectangular frame when a
/// playlist has no explicit cover image.
class PlaylistCollageArtwork extends StatelessWidget {
  const PlaylistCollageArtwork({
    super.key,
    required this.songs,
    this.width,
    this.height,
    this.borderRadius = 14,
    this.gap = 1.5,
    this.fallback,
  });

  final List<Map> songs;
  final double? width;
  final double? height;
  final double borderRadius;
  final double gap;
  final Widget? fallback;

  @override
  Widget build(BuildContext context) {
    if (songs.isEmpty) {
      return fallback ?? const SizedBox.shrink();
    }

    final tiles = songs.take(4).toList(growable: false);
    final separatorColor = Theme.of(context).colorScheme.surface;

    return SizedBox(
      width: width,
      height: height,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(borderRadius),
        child: ColoredBox(
          color: separatorColor,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth.isFinite
                  ? constraints.maxWidth
                  : (width ?? 120);
              final h = constraints.maxHeight.isFinite
                  ? constraints.maxHeight
                  : (height ?? 120);
              if (w <= 0 || h <= 0) {
                return fallback ?? const SizedBox.shrink();
              }

              if (tiles.length == 1) {
                return _buildSongTile(context, tiles[0], w, h);
              }

              final halfW = ((w - gap) / 2).clamp(1.0, w);
              if (tiles.length == 2) {
                return Row(
                  children: [
                    _buildSongTile(context, tiles[0], halfW, h),
                    SizedBox(width: gap),
                    _buildSongTile(context, tiles[1], halfW, h),
                  ],
                );
              }

              final halfH = ((h - gap) / 2).clamp(1.0, h);
              if (tiles.length == 3) {
                return Column(
                  children: [
                    Row(
                      children: [
                        _buildSongTile(context, tiles[0], halfW, halfH),
                        SizedBox(width: gap),
                        _buildSongTile(context, tiles[1], halfW, halfH),
                      ],
                    ),
                    SizedBox(height: gap),
                    _buildSongTile(context, tiles[2], w, halfH),
                  ],
                );
              }

              return Column(
                children: [
                  Row(
                    children: [
                      _buildSongTile(context, tiles[0], halfW, halfH),
                      SizedBox(width: gap),
                      _buildSongTile(context, tiles[1], halfW, halfH),
                    ],
                  ),
                  SizedBox(height: gap),
                  Row(
                    children: [
                      _buildSongTile(context, tiles[2], halfW, halfH),
                      SizedBox(width: gap),
                      _buildSongTile(context, tiles[3], halfW, halfH),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildSongTile(
    BuildContext context,
    Map song,
    double tileWidth,
    double tileHeight,
  ) {
    final localPath = song['artworkPath']?.toString().trim();
    if (localPath != null && localPath.isNotEmpty) {
      final file = File(localPath);
      if (file.existsSync()) {
        return Image.file(
          file,
          width: tileWidth,
          height: tileHeight,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) =>
              _buildNetworkTile(song, tileWidth, tileHeight),
        );
      }
    }
    return _buildNetworkTile(song, tileWidth, tileHeight);
  }

  Widget _buildNetworkTile(Map song, double tileWidth, double tileHeight) {
    final ytid = song['ytid']?.toString().trim() ?? '';
    final hasValidVideoId =
        ytid.isNotEmpty && ytid != 'null' && !ytid.contains('/');
    // YouTube mqdefault (320x180) is native 16:9 without top/bottom black bars.
    final preferred16x9 = hasValidVideoId
        ? 'https://i.ytimg.com/vi/$ytid/mqdefault.jpg'
        : null;
    return FallbackNetworkArtwork(
      urls: [
        preferred16x9,
        song['highResImage']?.toString(),
        song['image']?.toString(),
        song['lowResImage']?.toString(),
      ],
      ytid: ytid,
      width: tileWidth,
      height: tileHeight,
      borderRadius: 0,
      iconSize: (tileHeight * 0.42).clamp(10.0, 26.0),
    );
  }
}

class PlaylistArtwork extends StatelessWidget {
  const PlaylistArtwork({
    super.key,
    required this.playlistArtwork,
    this.playlistTitle,
    this.cubeIcon = FluentIcons.text_bullet_list_24_filled,
    this.iconSize,
    this.size = 220,
  });

  final String? playlistArtwork;
  final String? playlistTitle;
  final IconData cubeIcon;
  final double? iconSize;
  final double size;

  Widget _nullArtwork() => NullArtworkWidget(
    icon: cubeIcon,
    iconSize: iconSize ?? (size * 0.3), // Default to 30% of container size
    size: size,
    title: playlistTitle,
  );

  @override
  Widget build(BuildContext context) {
    final image = playlistArtwork;
    if (image == null) return _nullArtwork();

    try {
      final provider = ArtworkProvider.get(image);
      return SizedBox(
        width: size,
        height: size,
        child: Image(
          image: provider,
          height: size,
          width: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _nullArtwork(),
        ),
      );
    } catch (_) {
      return _nullArtwork();
    }
  }
}

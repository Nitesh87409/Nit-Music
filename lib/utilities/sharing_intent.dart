import 'package:flutter/widgets.dart';
import 'package:musify/services/audio_service.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/services/playlists_manager.dart';
import 'package:musify/utilities/app_utils.dart';
import 'package:musify/utilities/flutter_toast.dart';
import 'package:musify/utilities/formatter.dart';

final _youtubeUrlRegex = RegExp(
  r'(?:https?:\/\/|(?:^|\s))(?:www\.|m\.|music\.)?(?:youtube\.com|youtu\.be)\/\S+',
  caseSensitive: false,
);

/// Extracts the first YouTube URL token from shared text (ignoring titles/newlines).
String? extractYoutubeUrlFromSharedText(String? value) {
  if (value == null || value.trim().isEmpty) {
    return null;
  }

  final match = _youtubeUrlRegex.firstMatch(value);
  if (match == null) {
    return null;
  }

  final rawUrl = match.group(0)!.trim().replaceAll(RegExp(r'[),.\]>]+$'), '');
  if (rawUrl.isEmpty) {
    return null;
  }

  if (rawUrl.startsWith(RegExp(r'https?:\/\/', caseSensitive: false))) {
    return rawUrl;
  }
  return 'https://$rawUrl';
}

Future<void> _addSharedPlaylist(
  String playlistId, {
  BuildContext? Function()? contextProvider,
  Future<void> Function(String playlistId)? onPlaylist,
}) async {
  if (onPlaylist != null) {
    await onPlaylist(playlistId);
    return;
  }

  final context = contextProvider?.call();
  if (context == null || !context.mounted) {
    return;
  }

  final message = await addUserPlaylist(playlistId, context);
  final latestContext = contextProvider?.call() ?? context;
  if (latestContext.mounted) {
    showToast(latestContext, message);
  }
}

Future<void> handleYoutubeSharedTextIntent(
  String? value, {
  required MusifyAudioHandler? audioHandler,
  BuildContext? Function()? contextProvider,
  Future<Map<String, dynamic>> Function(String songId)? loadSong,
  Future<void> Function(Map song)? playSong,
  Future<void> Function(String playlistId)? onPlaylist,
  required void Function(Object error, StackTrace stackTrace) onError,
}) async {
  final url = extractYoutubeUrlFromSharedText(value);
  if (url == null) {
    return;
  }

  final uri = Uri.tryParse(url);
  final lowerPath = uri?.path.toLowerCase() ?? '';
  final isPlaylistPath =
      lowerPath.contains('/playlist') || lowerPath.contains('/browse/vl');

  try {
    if (isPlaylistPath) {
      final playlistId = extractYoutubePlaylistId(url);
      if (playlistId != null) {
        await _addSharedPlaylist(
          playlistId,
          contextProvider: contextProvider,
          onPlaylist: onPlaylist,
        );
      }
      return;
    }

    final songId = getSongId(url);
    if (songId != null) {
      final song = loadSong != null
          ? await loadSong(songId)
          : await getSongDetails(0, songId);
      if (playSong != null) {
        await playSong(song);
      } else if (audioHandler != null) {
        await audioHandler.addPlaylistToQueue([song], replace: true);
      }
      return;
    }

    final playlistId = extractYoutubePlaylistId(url);
    if (playlistId != null) {
      await _addSharedPlaylist(
        playlistId,
        contextProvider: contextProvider,
        onPlaylist: onPlaylist,
      );
    }
  } catch (e, stackTrace) {
    onError(e, stackTrace);
  }
}

Future<void> consumeYoutubeSharedTextIntent(
  String? value, {
  required MusifyAudioHandler? audioHandler,
  BuildContext? Function()? contextProvider,
  Future<Map<String, dynamic>> Function(String songId)? loadSong,
  Future<void> Function(Map song)? playSong,
  Future<void> Function(String playlistId)? onPlaylist,
  required void Function(Object error, StackTrace stackTrace) onError,
}) async {
  if (value == null || value.isEmpty) {
    return;
  }

  final normalizedValue = value.trim();
  if (normalizedValue.isEmpty) {
    return;
  }

  await handleYoutubeSharedTextIntent(
    normalizedValue,
    audioHandler: audioHandler,
    contextProvider: contextProvider,
    loadSong: loadSong,
    playSong: playSong,
    onPlaylist: onPlaylist,
    onError: onError,
  );
}

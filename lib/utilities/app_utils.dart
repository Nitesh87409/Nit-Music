/*
 *     Copyright (C) 2026 Valeri Gokadze
 *
 *     Musify is free software: you can redistribute it and/or modify
 *     it under the terms of the GNU General Public License as published by
 *     the Free Software Foundation, either version 3 of the License, or
 *     (at your option) any later version.
 *
 *     Musify is distributed in the hope that it will be useful,
 *     but WITHOUT ANY WARRANTY; without even the implied warranty of
 *     MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 *     GNU General Public License for more details.
 *
 *     You should have received a copy of the GNU General Public License
 *     along with this program.  If not, see <https://www.gnu.org/licenses/>.
 *
 *
 *     For more information about Musify, including how to contribute,
 *     please visit: https://github.com/gokadzev/Musify
 */

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:musify/constants/app_constants.dart';
import 'package:musify/services/settings_manager.dart';
import 'package:youtube_explode_dart/youtube_explode_dart.dart';

BorderRadius getItemBorderRadius(
  int index,
  int totalLength, {
  bool hasItemsBefore = false,
  bool hasItemsAfter = false,
}) {
  // Determine if this item is the absolute top or absolute bottom of the visual block
  final isAbsoluteFirst = index == 0 && !hasItemsBefore;
  final isAbsoluteLast = index == totalLength - 1 && !hasItemsAfter;

  if (isAbsoluteFirst && isAbsoluteLast) {
    return commonCustomBarRadius; // Single item in the entire block
  } else if (isAbsoluteFirst) {
    return commonCustomBarRadiusFirst; // Top of the block
  } else if (isAbsoluteLast) {
    return commonCustomBarRadiusLast; // Bottom of the block
  }
  return BorderRadius.zero; // Default for middle items
}

ValueKey<int> listItemKey(String scope, int index, [Object? item]) {
  return ValueKey<int>(Object.hash(scope, index, item));
}

/// Reads a stored/decoded `List` of maps back into typed maps, dropping any
/// entry that is not a map. Returns an empty list for anything else.
List<Map<String, dynamic>> asMapList(dynamic value) {
  if (value is! List) return const [];
  return value.whereType<Map>().map(Map<String, dynamic>.from).toList();
}

/// Validates if a URL or shared text contains a YouTube playlist URL.
bool isYoutubePlaylistUrl(String url) {
  return _youtubePlaylistRegExp.hasMatch(url);
}

/// Extracts the playlist ID from a YouTube or YT Music URL or shared text.
String? extractYoutubePlaylistId(String url) {
  final id = _youtubePlaylistRegExp.firstMatch(url)?.group(1);
  if (id == null || id.isEmpty) return null;
  return _stripPlaylistBrowsePrefix(id);
}

final RegExp _browsePrefixPlaylistRegExp = RegExp(
  '^(PL|RD|OL|UU|LL|FL|WL|LP|EL)',
);

String _stripPlaylistBrowsePrefix(String id) {
  if (id.length > 4 &&
      id.startsWith('VL') &&
      _browsePrefixPlaylistRegExp.hasMatch(id.substring(2))) {
    return id.substring(2);
  }
  return id;
}

/// Extracts and normalizes a YouTube/YT Music playlist ID from a URL, shared text, or raw ID.
String? normalizeYoutubePlaylistInput(String rawInput) {
  final trimmed = rawInput.trim();
  if (trimmed.isEmpty) return null;

  final extracted = extractYoutubePlaylistId(trimmed);
  if (extracted != null) {
    return extracted;
  }

  final looksLikeUrlOrText = trimmed.contains(
    RegExp(r'https?:\/\/|youtube\.|youtu\.be|\s', caseSensitive: false),
  );
  if (looksLikeUrlOrText) {
    return null;
  }

  final normalized = _stripPlaylistBrowsePrefix(trimmed);
  return PlaylistId.validatePlaylistId(normalized) ? normalized : null;
}

double getResponsiveTitleFontSize(Size size) {
  final isDesktop = size.width > 800;
  final isLandscape = size.width > size.height;
  if (isDesktop || isLandscape) return 20;
  if (size.width < 360) return 20;
  if (size.width < 400) return 22;
  return size.height * 0.028;
}

double getResponsiveArtistFontSize(Size size) {
  final isDesktop = size.width > 800;
  final isLandscape = size.width > size.height;
  if (isDesktop || isLandscape) return 14;
  if (size.width < 360) return 14;
  if (size.width < 400) return 15;
  return size.height * 0.018;
}

final RegExp _youtubePlaylistRegExp = RegExp(
  r'(?:https?:\/\/|(?:^|\s))(?:www\.|m\.|music\.)?(?:youtube\.com|youtu\.be)(?:\/\S*?[?&]list=|\/browse\/VL)([a-zA-Z0-9_-]+)',
  caseSensitive: false,
);

bool isSponsorshipAnnouncementUrl(String url) {
  final host = Uri.tryParse(url)?.host.toLowerCase();
  return host != null && (host == 'ko-fi.com' || host.endsWith('.ko-fi.com'));
}

final RegExp _tenDigitMobileRegExp = RegExp(r'^[0-9]{10}$');

/// Input formatters restricting mobile number fields to 10 ASCII digits.
final List<TextInputFormatter> tenDigitMobileInputFormatters = [
  FilteringTextInputFormatter.digitsOnly,
  LengthLimitingTextInputFormatter(10),
];

/// Returns true only when [input] (trimmed) is an exact 10-digit mobile number.
bool isValidTenDigitMobile(String input) {
  return _tenDigitMobileRegExp.hasMatch(input.trim());
}

/// Formats a valid 10-digit mobile number as `+91<digits>`, or `null` if invalid.
String? normalizeTenDigitMobileToE164(String input) {
  final trimmed = input.trim();
  if (!isValidTenDigitMobile(trimmed)) return null;
  return '+91$trimmed';
}

/// Formats a [monthKey] (e.g. "2026-06") into a locale-aware month label
/// such as "June 2026". Falls back to [monthKey] if parsing fails.
String formatMonthPeriodLabel(Locale locale, String monthKey) {
  final parts = monthKey.split('-');
  if (parts.length != 2) return monthKey;

  final year = int.tryParse(parts[0]);
  final month = int.tryParse(parts[1]);
  if (year == null || month == null) return monthKey;

  final label = DateFormat.yMMMM(locale.toString())
      .format(DateTime(year, month));
  return label.isEmpty
      ? monthKey
      : '${label[0].toUpperCase()}${label.substring(1)}';
}

AudioOnlyStreamInfo? selectAudioOnlyStreamForQuality(
  List<AudioOnlyStreamInfo> availableSources,
) {
  if (availableSources.isEmpty) return null;

  final compatibleSources = _filterCompatibleAudioOnlySources(availableSources);
  final selectionPool =
      (compatibleSources.isNotEmpty
            ? compatibleSources
            : List<AudioOnlyStreamInfo>.from(availableSources))
        ..sort((a, b) => b.bitrate.compareTo(a.bitrate));

  final qualitySetting = audioQualitySetting.value;

  if (qualitySetting == 'low') {
    return selectionPool.last;
  } else if (qualitySetting == 'medium') {
    return selectionPool[(selectionPool.length - 1) ~/ 2];
  }

  return selectionPool.first;
}

List<AudioOnlyStreamInfo> _filterCompatibleAudioOnlySources(
  List<AudioOnlyStreamInfo> sources,
) {
  return sources
      .where((stream) => _audioOnlyCompatibilityScore(stream) >= 2)
      .toList();
}

int _audioOnlyCompatibilityScore(AudioOnlyStreamInfo stream) {
  final codec = stream.codec.toString().toLowerCase();
  final container = stream.container.name.toLowerCase();

  if (_isDolbyCodec(codec)) {
    return 0;
  }

  if ((codec.contains('mp4a') || codec.contains('aac')) &&
      (container == 'mp4' || container == 'm4a')) {
    return 3;
  }

  if (codec.contains('opus') || codec.contains('vorbis')) {
    return 2;
  }

  return 1;
}

bool _isDolbyCodec(String codec) {
  return codec.contains('ec-3') ||
      codec.contains('ac-3') ||
      codec.contains('eac3') ||
      codec.contains('dolby');
}

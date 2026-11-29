import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:musify/screens/playlist_page.dart';
import 'package:musify/screens/user_songs_page.dart';
import 'package:musify/utilities/language_utils.dart';

// Preferences

final shouldWeCheckUpdates = ValueNotifier<bool>(
  Hive.box('settings').get('shouldWeCheckUpdates', defaultValue: true),
);

final playNextSongAutomatically = ValueNotifier<bool>(
  Hive.box('settings').get('playNextSongAutomatically', defaultValue: true),
);

final shakeToSkipEnabled = ValueNotifier<bool>(
  Hive.box('settings').get('shakeToSkipEnabled', defaultValue: false),
);

final shakeToSkipSensitivity = ValueNotifier<String>(
  Hive.box('settings').get('shakeToSkipSensitivity', defaultValue: 'medium'),
);

final enableSmartSearch = ValueNotifier<bool>(
  Hive.box('settings').get('enableSmartSearch', defaultValue: true),
);

final useSystemColor = ValueNotifier<bool>(
  Hive.box('settings').get('useSystemColor', defaultValue: true),
);

final usePureBlackColor = ValueNotifier<bool>(
  Hive.box('settings').get('usePureBlackColor', defaultValue: false),
);

final offlineMode = ValueNotifier<bool>(
  Hive.box('settings').get('offlineMode', defaultValue: false),
);

final wrappedEnabled = ValueNotifier<bool>(
  Hive.box('settings').get('wrappedEnabled', defaultValue: true),
);

final predictiveBack = ValueNotifier<bool>(
  Hive.box('settings').get('predictiveBack', defaultValue: true),
);

final sponsorBlockSupport = ValueNotifier<bool>(
  Hive.box('settings').get('sponsorBlockSupport', defaultValue: false),
);

final externalRecommendations = ValueNotifier<bool>(
  Hive.box('settings').get('externalRecommendations', defaultValue: true),
);

final useProxy = ValueNotifier<bool>(
  Hive.box('settings').get('useProxy', defaultValue: false),
);

final audioQualitySetting = ValueNotifier<String>(
  Hive.box('settings').get('audioQuality', defaultValue: 'high'),
);

String _readDownloadNetworkPreference() {
  final raw = Hive.box(
    'settings',
  ).get('downloadNetworkPreference', defaultValue: 'both');
  if (raw == 'wifiOnly' || raw == 'mobileOnly' || raw == 'both') {
    return raw as String;
  }
  return 'both';
}

final downloadNetworkPreference = ValueNotifier<String>(
  _readDownloadNetworkPreference(),
);

final autoDownloadLikedSongs = ValueNotifier<bool>(
  Hive.box('settings').get('autoDownloadLikedSongs', defaultValue: true)
      as bool,
);

List<double> _readEqualizerGains() {
  final raw = Hive.box(
    'settings',
  ).get('equalizerBandGains', defaultValue: const <dynamic>[]);

  if (raw is List) {
    return raw.map((value) => value is num ? value.toDouble() : 0.0).toList();
  }

  return <double>[];
}

final equalizerEnabled = ValueNotifier<bool>(
  Hive.box('settings').get('equalizerEnabled', defaultValue: false),
);

final equalizerBandGains = ValueNotifier<List<double>>(_readEqualizerGains());

double _readClampedDouble(
  String key, {
  required double defaultValue,
  required double min,
  required double max,
}) {
  final raw = Hive.box('settings').get(key, defaultValue: defaultValue);
  if (raw is num) {
    final value = raw.toDouble();
    if (value.isFinite) {
      return value.clamp(min, max);
    }
  }
  return defaultValue;
}

final playbackSpeedNotifier = ValueNotifier<double>(
  _readClampedDouble('playbackSpeed', defaultValue: 1, min: 0.5, max: 2),
);

final playbackPitchNotifier = ValueNotifier<double>(
  _readClampedDouble('playbackPitch', defaultValue: 1, min: 0.5, max: 1.5),
);

Locale languageSetting = getLocaleFromLanguageCode(
  Hive.box('settings').get('languageCode', defaultValue: 'en') as String,
);

final themeModeSetting =
    Hive.box('settings').get('themeIndex', defaultValue: 0) as int;

String playlistSortSetting = Hive.box(
  'settings',
).get('playlistSortType', defaultValue: PlaylistSortType.default_.name);

String offlineSortSetting = Hive.box(
  'settings',
).get('offlineSortType', defaultValue: OfflineSortType.default_.name);

Color primaryColorSetting = Color(
  Hive.box('settings').get('accentColor', defaultValue: 0xFFE11D48),
);

final shuffleNotifier = ValueNotifier<bool>(
  Hive.box('settings').get('shuffleEnabled', defaultValue: false),
);

final repeatNotifier = ValueNotifier<AudioServiceRepeatMode>(
  AudioServiceRepeatMode.values[Hive.box(
    'settings',
  ).get('repeatMode', defaultValue: 0)],
);

// Non-storage notifiers

var sleepTimerNotifier = ValueNotifier<Duration?>(null);

// Server-Notifiers

final announcementURL = ValueNotifier<String?>(null);

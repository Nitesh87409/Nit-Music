import 'dart:async';

import 'package:app_links/app_links.dart';
import 'package:audio_service/audio_service.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:musify/extensions/l10n.dart';
import 'package:musify/localization/app_localizations.dart';
import 'package:musify/services/audio_service.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/services/data_manager.dart';
import 'package:musify/services/io_service.dart';
import 'package:musify/services/listening_stats_service.dart';
import 'package:musify/services/logger_service.dart';
import 'package:musify/services/playlist_sharing.dart';
import 'package:musify/services/playlists_manager.dart';
import 'package:musify/services/proxy_manager.dart';
import 'package:musify/services/router_service.dart';
import 'package:musify/services/settings_manager.dart';
import 'package:musify/services/shake_service.dart';
import 'package:musify/services/update_manager.dart';
import 'package:musify/theme/app_themes.dart';
import 'package:musify/utilities/flutter_toast.dart';
import 'package:musify/utilities/language_utils.dart';
import 'package:musify/utilities/playlist_utils.dart';
import 'package:musify/utilities/sharing_intent.dart';
import 'package:path_provider/path_provider.dart';
import 'package:receive_sharing_intent/receive_sharing_intent.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:musify/firebase_options.dart';
import 'package:musify/services/auth_service.dart';

late MusifyAudioHandler audioHandler;
late StreamSubscription<String?> sharingIntentSubscription;

final logger = Logger();
final appLinks = AppLinks();

bool isFdroidBuild = false;
bool isUpdateChecked = false;

class Musify extends StatefulWidget {
  const Musify({super.key});

  static Future<void> updateAppState(
    BuildContext context, {
    ThemeMode? newThemeMode,
    Locale? newLocale,
    Color? newAccentColor,
    bool? useSystemColor,
  }) async {
    context.findAncestorStateOfType<_MusifyState>()!.changeSettings(
      newThemeMode: newThemeMode,
      newLocale: newLocale,
      newAccentColor: newAccentColor,
      systemColorStatus: useSystemColor,
    );
  }

  @override
  _MusifyState createState() => _MusifyState();
}

class _MusifyState extends State<Musify> with WidgetsBindingObserver {
  static const Duration _resumeRefreshIdleThreshold = Duration(seconds: 30);

  String? _lastHandledShareText;
  DateTime _lastHandledShareAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _backgroundedAt;

  void changeSettings({
    ThemeMode? newThemeMode,
    Locale? newLocale,
    Color? newAccentColor,
    bool? systemColorStatus,
  }) {
    setState(() {
      if (newThemeMode != null) {
        themeMode = newThemeMode;
        brightness = getBrightnessFromThemeMode(newThemeMode);
      }
      if (newLocale != null) {
        languageSetting = newLocale;
      }
      if (newAccentColor != null) {
        if (systemColorStatus != null &&
            useSystemColor.value != systemColorStatus) {
          useSystemColor.value = systemColorStatus;
          addOrUpdateData<bool>(
            'settings',
            'useSystemColor',
            systemColorStatus,
          );
        }
        primaryColorSetting = newAccentColor;
      }
    });
  }

  @override
  void initState() {
    super.initState();

    WidgetsBinding.instance.addObserver(this);

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    final platformDispatcher = PlatformDispatcher.instance;

    // This callback is called every time the brightness changes.
    platformDispatcher.onPlatformBrightnessChanged = () {
      if (themeMode == ThemeMode.system) {
        setState(() {
          brightness = platformDispatcher.platformBrightness;
        });
      }
    };

    offlineMode.addListener(_onOfflineModeChanged);

    sharingIntentSubscription = ReceiveSharingIntent.getTextStream().listen(
      _handleSharedText,
      onError: (err) {
        logger.log('getTextStream error:', error: err);
      },
    );

    try {
      LicenseRegistry.addLicense(() async* {
        final license = await rootBundle.loadString(
          'assets/licenses/paytone.txt',
        );
        yield LicenseEntryWithLineBreaks(['paytoneOne'], license);
      });
    } catch (e, stackTrace) {
      logger.log(
        'License Registration Error',
        error: e,
        stackTrace: stackTrace,
      );
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumeInitialSharedText());
      if (!isFdroidBuild && kReleaseMode && !offlineMode.value) {
        checkAppUpdates();
      }
    });
  }

  Future<void> _consumeInitialSharedText() async {
    try {
      final initialText = await ReceiveSharingIntent.getInitialText();
      if (!mounted || initialText == null || initialText.trim().isEmpty) {
        return;
      }
      ReceiveSharingIntent.reset();
      if (NavigationManager.router.routerDelegate.navigatorKey.currentContext ==
          null) {
        await WidgetsBinding.instance.endOfFrame;
      }
      if (!mounted) return;
      await _handleSharedText(initialText);
    } catch (e, stackTrace) {
      logger.log(
        'getInitialText error:',
        error: e,
        stackTrace: stackTrace,
      );
    }
  }

  Future<void> _handleSharedText(String? value) async {
    final trimmed = value?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      return;
    }

    final now = DateTime.now();
    if (_lastHandledShareText == trimmed &&
        now.difference(_lastHandledShareAt) < const Duration(seconds: 2)) {
      return;
    }
    _lastHandledShareText = trimmed;
    _lastHandledShareAt = now;

    await consumeYoutubeSharedTextIntent(
      trimmed,
      audioHandler: audioHandler,
      contextProvider: () =>
          NavigationManager.router.routerDelegate.navigatorKey.currentContext,
      onError: (error, stackTrace) {
        logger.log(
          'Error while handling shared YouTube link:',
          error: error,
          stackTrace: stackTrace,
        );
      },
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state == AppLifecycleState.resumed) {
      final pausedAt = _backgroundedAt;
      _backgroundedAt = null;
      if (pausedAt != null) {
        final idleDuration = DateTime.now().difference(pausedAt);
        if (idleDuration >= _resumeRefreshIdleThreshold &&
            !audioHandler.audioPlayer.playing) {
          ProxyManager().resetConnectionsOnResume();
          clearVolatileStreamCaches();
          unawaited(audioHandler.handleAppResumed(idleDuration));
        }
      }
      return;
    }

    // Persist listening stats when the app leaves the foreground. This is the
    // reliable moment to snapshot and flush: unlike widget dispose, these
    // callbacks are delivered before the OS suspends or terminates the process.
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      if (state == AppLifecycleState.paused ||
          state == AppLifecycleState.hidden) {
        _backgroundedAt ??= DateTime.now();
      }
      audioHandler.persistPlaybackState();
      listeningStatsService.recordListeningSessionProgress(
        wasPlaying: audioHandler.audioPlayer.playing,
      );
      unawaited(listeningStatsService.flush());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    offlineMode.removeListener(_onOfflineModeChanged);

    Hive.close();
    sharingIntentSubscription.cancel();
    super.dispose();
  }

  void _onOfflineModeChanged() {
    // Force rebuild when offline mode changes
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (lightColorScheme, darkColorScheme) {
        final colorScheme = getAppColorScheme(
          lightColorScheme,
          darkColorScheme,
        );

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarContrastEnforced: true,
            statusBarBrightness: brightness == Brightness.dark
                ? Brightness.light
                : Brightness.dark,
            statusBarIconBrightness: brightness == Brightness.dark
                ? Brightness.light
                : Brightness.dark,
            systemNavigationBarIconBrightness: brightness == Brightness.dark
                ? Brightness.light
                : Brightness.dark,
          ),
          child: MaterialApp.router(
            themeMode: themeMode,
            darkTheme: getAppTheme(colorScheme),
            theme: getAppTheme(colorScheme),
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            supportedLocales: appSupportedLocales,
            locale: languageSetting,
            routerConfig: NavigationManager.router,
            scrollBehavior: const BouncingScrollBehavior(),
          ),
        );
      },
    );
  }
}

/// Enforces BouncingScrollPhysics globally for buttery smooth 120Hz scrolling
class BouncingScrollBehavior extends MaterialScrollBehavior {
  const BouncingScrollBehavior();
  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());
  }
}

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initialisation();
  runApp(const Musify());
}

Future<void> initialisation() async {
  try {
    await Hive.initFlutter();

    // Initialize Firebase
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );

    // Initialize Hive models and open boxes
    await Future.wait([
      Hive.openBox('settings'),
      Hive.openBox('user'),
      Hive.openBox('userNoBackup'),
      Hive.openBox('cache'),
    ]);

    audioHandler = await AudioService.init(
      builder: MusifyAudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'com.musify.app',
        androidNotificationChannelName: 'Nit Music',
        androidNotificationIcon: 'drawable/ic_launcher_foreground',
        androidShowNotificationBadge: true,
        androidStopForegroundOnPause: false,
      ),
    );

    // Initialize Shake Service
    ShakeService().init();

    // Initialize Auth Service
    AuthService.instance.init();

    // Init router
    NavigationManager.instance;

    try {
      // Listen to incoming links while app is running
      appLinks.uriLinkStream.listen(
        handleIncomingLink,
        onError: (err) {
          logger.log('URI link error:', error: err);
        },
      );
    } on PlatformException {
      logger.log('Failed to get initial uri');
    }

  } catch (e, stackTrace) {
    logger.log('Initialization Error', error: e, stackTrace: stackTrace);
  }

  applicationDirPath = (await getApplicationDocumentsDirectory()).path;
  await FilePaths.ensureDirectoriesExist();
}

void handleIncomingLink(Uri? uri) async {
  if (uri != null && uri.scheme == 'Nit Music' && uri.host == 'playlist') {
    try {
      if (uri.pathSegments[0] == 'custom') {
        final encodedPlaylist = uri.pathSegments[1];

        final playlist = await PlaylistSharingService.decodeAndExpandPlaylist(
          encodedPlaylist,
        );

        if (playlist != null) {
          // Ensure the incoming playlist has a unique id so it can be removed later
          if (playlist['ytid'] == null || playlist['ytid'].toString().isEmpty) {
            playlist['ytid'] = PlaylistUtils.generateCustomPlaylistId();
          }
          // Check for duplicate by title and song ytids
          final incomingYtids = (playlist['list'] as List<dynamic>)
              .map((s) => s['ytid'].toString())
              .toList();

          final exists = userCustomPlaylists.value.any((p) {
            if (p['title'] != playlist['title']) return false;
            final existingList = (p['list'] as List<dynamic>?) ?? [];
            final existingYtids = existingList
                .map((s) => s['ytid']?.toString())
                .where((e) => e != null)
                .toList();
            if (existingYtids.length != incomingYtids.length) return false;
            for (var i = 0; i < incomingYtids.length; i++) {
              if (existingYtids[i] != incomingYtids[i]) return false;
            }
            return true;
          });

          if (exists) {
            showToast(
              NavigationManager().context,
              NavigationManager().context.l10n!.playlistAlreadyExists,
            );
          } else {
            userCustomPlaylists.value = [
              ...userCustomPlaylists.value,
              playlist,
            ];
            unawaited(
              addOrUpdateData<List>(
                'user',
                'customPlaylists',
                userCustomPlaylists.value,
              ),
            );
            showToast(
              NavigationManager().context,
              '${NavigationManager().context.l10n!.addedSuccess}!',
            );
          }
        } else {
          showToast(
            NavigationManager().context,
            NavigationManager().context.l10n!.failedToLoadPlaylist,
          );
        }
      }
    } catch (e) {
      showToast(
        NavigationManager().context,
        NavigationManager().context.l10n!.failedToLoadPlaylist,
      );
    }
  }
}

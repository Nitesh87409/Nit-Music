import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/services/settings_manager.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    tempDir = await Directory.systemTemp.createTemp('nit_music_dl_test_');
    Hive.init(tempDir.path);
    await Future.wait([
      Hive.openBox('settings'),
      Hive.openBox('user'),
      Hive.openBox('userNoBackup'),
      Hive.openBox('cache'),
    ]);
  });

  tearDownAll(() async {
    await Hive.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('Default download settings', () {
    test('defaults download network to both and auto-download liked to ON', () {
      expect(downloadNetworkPreference.value, downloadNetworkBoth);
      expect(autoDownloadLikedSongs.value, isTrue);
    });
  });

  group('isConnectivityAllowedForPreference', () {
    test('allows any active connection when preference is both', () {
      expect(
        isConnectivityAllowedForPreference(downloadNetworkBoth, [
          ConnectivityResult.wifi,
        ]),
        isTrue,
      );
      expect(
        isConnectivityAllowedForPreference(downloadNetworkBoth, [
          ConnectivityResult.mobile,
        ]),
        isTrue,
      );
      expect(
        isConnectivityAllowedForPreference(downloadNetworkBoth, [
          ConnectivityResult.none,
        ]),
        isFalse,
      );
    });

    test('enforces wifiOnly preference accurately including VPN', () {
      expect(
        isConnectivityAllowedForPreference(downloadNetworkWifiOnly, [
          ConnectivityResult.wifi,
        ]),
        isTrue,
      );
      expect(
        isConnectivityAllowedForPreference(downloadNetworkWifiOnly, [
          ConnectivityResult.wifi,
          ConnectivityResult.vpn,
        ]),
        isTrue,
      );
      expect(
        isConnectivityAllowedForPreference(downloadNetworkWifiOnly, [
          ConnectivityResult.ethernet,
        ]),
        isTrue,
      );
      expect(
        isConnectivityAllowedForPreference(downloadNetworkWifiOnly, [
          ConnectivityResult.mobile,
        ]),
        isFalse,
      );
      expect(
        isConnectivityAllowedForPreference(downloadNetworkWifiOnly, [
          ConnectivityResult.none,
        ]),
        isFalse,
      );
    });

    test('enforces mobileOnly preference accurately', () {
      expect(
        isConnectivityAllowedForPreference(downloadNetworkMobileOnly, [
          ConnectivityResult.mobile,
        ]),
        isTrue,
      );
      expect(
        isConnectivityAllowedForPreference(downloadNetworkMobileOnly, [
          ConnectivityResult.mobile,
          ConnectivityResult.vpn,
        ]),
        isTrue,
      );
      expect(
        isConnectivityAllowedForPreference(downloadNetworkMobileOnly, [
          ConnectivityResult.wifi,
        ]),
        isFalse,
      );
      expect(
        isConnectivityAllowedForPreference(downloadNetworkMobileOnly, [
          ConnectivityResult.wifi,
          ConnectivityResult.mobile,
        ]),
        isFalse,
      );
    });
  });

  group('isDownloadAllowedOnCurrentNetwork', () {
    test('uses checkConnectivity and preferenceOverride', () async {
      expect(
        await isDownloadAllowedOnCurrentNetwork(
          preferenceOverride: downloadNetworkWifiOnly,
          checkConnectivity: () async => [ConnectivityResult.mobile],
        ),
        isFalse,
      );
      expect(
        await isDownloadAllowedOnCurrentNetwork(
          preferenceOverride: downloadNetworkMobileOnly,
          checkConnectivity: () async => [ConnectivityResult.mobile],
        ),
        isTrue,
      );
      expect(
        downloadNetworkBlockedMessage(downloadNetworkWifiOnly),
        'Downloads are set to Wi-Fi only',
      );
      expect(
        downloadNetworkBlockedMessage(downloadNetworkMobileOnly),
        'Downloads are set to Mobile Data only',
      );
      expect(downloadNetworkBlockedMessage(downloadNetworkBoth), isNull);
    });
  });
}

import 'dart:isolate';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as parser;
import 'package:meta/meta.dart';

import '../../../youtube_explode_dart.dart';
import '../../extensions/helpers_extension.dart';
import 'initial_data.dart';

/// Generic class to handle the various youtube pages.
@internal
abstract class YoutubePage<T extends InitialData> {
  @internal
  final Document? root;

  @internal
  late final T initialData = _defaultInitialData ?? _getInitialData();

  final T? _defaultInitialData;

  @internal
  final T Function(JsonMap)? initialDataBuilder;

  T _getInitialData() {
    final scriptText = root!
        .querySelectorAll('script')
        .map((e) => e.text)
        .toList(growable: false);
    return scriptText.extractGenericData(
      ['var ytInitialData = ', 'window["ytInitialData"] ='],
      initialDataBuilder!,
      () => TransientFailureException(
        'Failed to retrieve initial data from $runtimeType, please report this to the project GitHub page.',
      ),
    );
  }

  YoutubePage(this.root, this.initialDataBuilder) : _defaultInitialData = null;

  YoutubePage.fromInitialData(this._defaultInitialData)
      : initialDataBuilder = null,
        root = null;

  /// Extracts `ytInitialData` JSON map off the main UI isolate for large HTML responses.
  static Future<JsonMap> extractInitialDataAsync(String raw) {
    if (raw.length < 16384) {
      return Future.value(extractInitialDataSync(raw));
    }
    return Isolate.run(() => extractInitialDataSync(raw));
  }

  /// Extracts `ytInitialData` JSON map synchronously, avoiding full DOM parse when `<script>` matches.
  static JsonMap extractInitialDataSync(String raw) {
    const markers = ['var ytInitialData = ', 'window["ytInitialData"] ='];
    for (final marker in markers) {
      var searchFrom = 0;
      while (true) {
        final idx = raw.indexOf(marker, searchFrom);
        if (idx == -1) break;
        final scriptEnd = raw.indexOf('</script>', idx);
        final slice = scriptEnd != -1
            ? raw.substring(idx, scriptEnd)
            : raw.substring(idx);
        final parsed = slice.extractJson(marker);
        if (parsed != null) return parsed;
        searchFrom = idx + marker.length;
      }
    }

    final doc = parser.parse(raw);
    final scriptText = doc
        .querySelectorAll('script')
        .map((e) => e.text)
        .toList(growable: false);
    return scriptText.extractGenericData(
      markers,
      (root) => root,
      () => TransientFailureException(
        'Failed to retrieve initial data from HTML, please report this to the project GitHub page.',
      ),
    );
  }
}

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
 */

import 'dart:math';

import 'package:musify/services/taste_profile_service.dart';

/// Pure, side-effect-free scoring, filtering, and diversity ranker for
/// YouTube Music Radio candidates, WatchPage fallbacks, Up Next, and Home feeds.
class RecommendationEngine {
  static final RegExp _nonMusicTitlePattern = RegExp(
    r'\b(gameplay|walkthrough|podcast|full\s+episode|full\s+movie|'
    r'whatsapp\s+status|status\s+video|jukebox|non[- ]?stop|'
    r'official\s+trailer|official\s+teaser|movie\s+trailer|teaser\s+trailer|'
    r'audiobook|unboxing|reacts|reaction|karaoke|ringtone|shorts)\b|'
    r'#shorts\b|\b\d+\s*(hr|hrs|hour|hours)\b',
    caseSensitive: false,
  );

  static final RegExp _bhojpuriPattern = RegExp(
    r'\b(bhojpuri|bhojpuriya|bhojpuria|magahi|maithili|khortha|arkestra|'
    r'bihari\s+song|khesari|pawan\s+singh|shilpi\s+raj|neelkamal\s+singh|'
    r'neelkamal|nirahua|dinesh\s+lal|amrapali\s+dubey|akansha\s+dubey|'
    r'riteish\s+pandey|ritesh\s+pandey|pramod\s+premi|arvind\s+akela|'
    r'gunjan\s+singh|ankush\s+raja|samar\s+singh|tuntun\s+yadav|'
    r'antara\s+singh|wave\s+music|hamar\s+bhojpuri|saregama\s+hum\s+bhojpuri|'
    r'worldwide\s+records\s+bhojpuri|team\s+films\s+bhojpuri|'
    r'drj\s+records\s+bhojpuri|speed\s+records\s+bhojpuri|'
    r'chhath\s+geet|bol\s+bam)\b|'
    r'(भोजपुरी|खेसारी|पवन\s*सिंह|शिल्पी\s*राज|नीलकमल|निरहुआ|अम्रपाली)',
    caseSensitive: false,
  );

  static final RegExp _explicitForeignOrEnglishPattern = RegExp(
    r'\b(english\s+(?:song|songs|hits|pop|rap|music|playlist|mix|lofi|sad|love)|'
    r'top\s+50\s+global|global\s+top\s+\d+|billboard\s+(?:hot|top)|'
    r'spotify\s+(?:hits|playlist|commute|workday|chill|party|spooning|cardio|pop)|'
    r'morning\s+commute|drive\s+to\s+work|workday\s+lounge|teen\s+beats|'
    r'pop\s+certified|house\s+rap\s+hits|altpop|modern\s+classical|rock\s+adrenaline|'
    r'celtic\s+punk|k-?pop|opm\s+top|pinoy\s+songs|polskie|cancion(?:es)?|'
    r'français|french\s+songs|christmas\s+carols|reggaeton|regional\s+mexicano|'
    r'country\s+songs|canzoni|bbc\s+radio|capital\s+fm|disney\s+hits|'
    r'taylor\s+swift|the\s+weeknd|billie\s+eilish|harry\s+styles|olivia\s+rodrigo|'
    r'olivia\s+dean|avicii|cardi\s+b|eminem|drake|justin\s+bieber|bruno\s+mars|'
    r'lady\s+gaga|ariana\s+grande|ed\s+sheeran|dua\s+lipa|shawn\s+mendes|'
    r'david\s+guetta|the\s+chainsmokers|sabrina\s+carpenter|doja\s+cat|sza|'
    r'kanye\s+west|travis\s+scott|post\s+malone|imagine\s+dragons|coldplay|'
    r'maroon\s+5|linkin\s+park|arctic\s+monkeys|tame\s+impala|michael\s+jackson|'
    r'rihanna|selena\s+gomez|charlie\s+puth|alan\s+walker|marshmello|'
    r'kendrick\s+lamar|snoop\s+dogg|50\s+cent|katy\s+perry|shakira|'
    r'don\s+toliver|lorde|amy\s+winehouse|metallica|guns\s+n\s+roses|'
    r'frank\s+ocean|halsey|luke\s+combs|khalid|vance\s+joy|the\s+neighbourhood)\b',
    caseSensitive: false,
  );

  static final RegExp _southAsianScriptPattern = RegExp(
    r'[\u0900-\u097F\u0A00-\u0A7F]',
  );

  static final RegExp _requestedTastePattern = RegExp(
    r'\b(hindi|bollywood|punjabi|panjabi|haryanvi|hariyanvi|desi|bhangra|'
    r'gurbani|shabad|sufi|qawwali|ghazal|shayari|ragni|indie\s+india|'
    r'desi\s+hip\s+hop|t-?series|zee\s+music|sony\s+music\s+india|tips\s+official|'
    r'yrf|speed\s+records|white\s+hill|apna\s+punjab|geet\s+mp3|jass\s+records|'
    r'desi\s+melodies|nav\s+haryanvi|sonotek|mor\s+music|ndj\s+music|saregama\s+music|'
    r'times\s+music|desi\s+music\s+factory|'
    r'arijit\s+singh|sidhu\s+moose\s*wala|diljit\s+dosanjh|karan\s+aujla|'
    r'ap\s+dhillon|shubh|parmish\s+verma|jubin\s+nautiyal|atif\s+aslam|'
    r'shreya\s+ghoshal|sonu\s+nigam|udit\s+narayan|kumar\s+sanu|alka\s+yagnik|'
    r'mohit\s+chauhan|rahat\s+fateh\s+ali\s+khan|nusrat\s+fateh\s+ali\s+khan|'
    r'pritam|a\.?\s*r\.?\s*rahman|vishal-?shekhar|vishal\s+mishra|b\s+praak|jaani|'
    r'darshan\s+raval|armaan\s+malik|neha\s+kakkar|tony\s+kakkar|badshah|'
    r'yo\s+yo\s+honey\s+singh|honey\s+singh|raftaar|kr\$na|krsna|divine|emiway|'
    r'mc\s+stan|ikka|anuv\s+jain|prateek\s+kuhad|mitraz|talwiinder|talha\s+anjum|'
    r'hasan\s+raheem|shankar\s+mahadevan|sukhwinder\s+singh|kailash\s+kher|'
    r'mika\s+singh|sunidhi\s+chauhan|kishore\s+kumar|lata\s+mangeshkar|'
    r'mohammed\s+rafi|asha\s+bhosle|palak\s+muchhal|stebin\s+ben|sachet|parampara|'
    r'amaal\s+mallik|himesh\s+reshammiya|shaan|kunal\s+ganjawala|jagjit\s+singh|'
    r'papon|amit\s+trivedi|rekha\s+bhardwaj|harshdeep\s+kaur|tulsi\s+kumar|'
    r'dhvani\s+bhanushali|asees\s+kaur|javed\s+ali|sachin-?jigar|tanishk\s+bagchi|'
    r'mithoon|aditya\s+rikhari|faheem\s+abdullah|raghav\s+chaitanya|vilen|'
    r'raju\s+punjabi|masoom\s+sharma|gulzaar\s+chhaniwala|dhanda\s+nyoliwala|'
    r'khasaa\s+aala\s+chahar|amit\s+saini|sumit\s+goswami|renuka\s+panwar|'
    r'sapna\s+choudhary|pranjal\s+dahiya|ajay\s+hooda|bintu\s+pabra|'
    r'mankirt\s+aulakh|guru\s+randhawa|jass\s+manak|harr?dy\s+sandhu|ammy\s+virk|'
    r'gippy\s+grewal|babbu\s+maan|satinder\s+sartaj|gurdas\s+maan|jordan\s+sandhu|'
    r'garry\s+sandhu|jassi\s+gill|jassie\s+gill|sharry\s+mann|nimrat\s+khaira|'
    r'sunanda\s+sharma|billa\s+sonipat\s+ala|ndee\s+kundu|ruchika\s+jangid|'
    r'sandeep\s+maheshwari|khan\s+sir|gaur\s+gopal\s+das|sonu\s+sharma|'
    r'vivek\s+bindra|harshvardhan\s+jain|kk)\b',
    caseSensitive: false,
  );

  static final RegExp _romanizedDesiWordsPattern = RegExp(
    r'\b(dil|pyar|pyaar|ishq|mohabbat|bewafa|zindagi|zindgi|dard|khuda|rabba|'
    'maula|naina|aankhon|ankhon|saanson|saans|dhadkan|dharkan|baarish|barish|'
    'sawan|sajna|mahi|channa|sohneya|sohniye|sohniya|soniya|jatt|jatti|gabru|'
    'yaara|yaari|yaar|kudi|munda|mutiyar|chhori|chhora|tera|teri|tere|mera|'
    'meri|mere|tumhe|tumko|tujhe|tujhko|mujhe|mujhko|humko|humne|humein|aapka|'
    'aapki|hain|nahi|nhi|kya|kyun|kyu|kaise|jaise|waise|aise|sanam|deewana|'
    'deewani|khamoshi|tanha|tanhai|judai|alvida|aashiq|aashiqui|dhokha|dhoka|'
    'sapna|sapne|manzil|safar|musafir|raahi|intezar|intezaar|khwaab|khwahish|'
    'chahat|hasrat|tamanna|wafa|duaa|hausla|hosla|junoon|umeed|jeena|marna|'
    'jeet|lakshya|aarambh|prachand|shoorveer|besabriyaan|aashayein|ziddi|'
    'fauji|bhole|mahadev|shiva|shankar|hanuman|bhajan|bhakti|deshbhakti|'
    'badmash|badmashi|pendu|pind|gaddi|theka|sharab|sharaab|botal|patola|'
    'khabbi|mitran|sardari|sardar|bapu|bebe|dost|dosti|rishta|gham|khushi|'
    'aansu|ansu|zakhm|marham|kahani|suno|lamha|lamhe|waqt|subah|shaam|raat|'
    'chaand|chand|taare|zameen|aasman|fitoor|kasoor|sukoon|rooh|jism|humdard|'
    r'humsafar|awara|kabhi|phir|lagda|lagta|gaj|daman|chanel|lofi\s+hindi)\b',
    caseSensitive: false,
  );

  static final RegExp _coreVibeBoostPattern = RegExp(
    r'\b(hindi|bollywood|punjabi|panjabi|haryanvi|hariyanvi|desi|sad|dard|'
    'bewafa|tanhai|judai|heartbreak|emotional|motivat(?:ion|ional)|'
    r'inspirational|slowed|reverb|lofi|lo-fi)\b',
    caseSensitive: false,
  );

  static String _searchableItemText(Map item) {
    return [
      item['title'],
      item['rawTitle'],
      item['artist'],
      item['author'],
      item['videoAuthor'],
      item['subtitle'],
    ].where((v) => v != null).map((v) => v.toString().trim()).where((s) => s.isNotEmpty).join(' ');
  }

  /// True when the item matches Bhojpuri/Bihar regional markers, artists, or labels.
  static bool isBhojpuriContent(Map item) {
    final text = _searchableItemText(item);
    if (text.isEmpty) return false;
    return _bhojpuriPattern.hasMatch(text);
  }

  /// True when the item explicitly references Western/English/foreign pop catalogs.
  static bool isExplicitEnglishOrForeignContent(Map item) {
    final text = _searchableItemText(item);
    if (text.isEmpty) return false;
    return _explicitForeignOrEnglishPattern.hasMatch(text);
  }

  /// True when the item shows clear Hindi, Punjabi, Haryanvi, or requested vibe signals.
  static bool hasRequestedTasteSignal(Map item) {
    final text = _searchableItemText(item);
    if (text.isEmpty) return false;
    return _southAsianScriptPattern.hasMatch(text) ||
        _requestedTastePattern.hasMatch(text) ||
        _romanizedDesiWordsPattern.hasMatch(text);
  }

  /// Personal taste filter: always blocks Bhojpuri and Western/English catalogs;
  /// when [strict] is true, requires Hindi/Punjabi/Haryanvi/requested Indian signals.
  static bool isPreferredPersonalTaste(Map item, {bool strict = true}) {
    if (isBhojpuriContent(item)) return false;
    if (isExplicitEnglishOrForeignContent(item)) return false;
    return !strict || hasRequestedTasteSignal(item);
  }

  /// Bonus score for tracks/playlists matching Hindi, Punjabi, Haryanvi, Sad, Motivational, or Reverb vibes.
  static double requestedTasteBoost(Map item) {
    final text = _searchableItemText(item);
    if (text.isEmpty) return 0;
    return _coreVibeBoostPattern.hasMatch(text) ? 1.5 : 0.0;
  }

  static const int minTrackDurationSeconds = 45;
  static const int maxTrackDurationSeconds = 720; // 12 minutes
  static const int maxLongTrackDurationSeconds = 1200; // 20 minutes

  /// Parses `song['duration']` which may be int seconds, Duration, num, or mm:ss.
  static int? parseDurationSeconds(dynamic raw) {
    if (raw == null) return null;
    if (raw is Duration) return raw.inSeconds;
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();

    final text = raw.toString().trim();
    if (text.isEmpty) return null;
    final numeric = int.tryParse(text);
    if (numeric != null) return numeric;

    final parts = text.split(':').map(int.tryParse).toList();
    if (parts.any((p) => p == null)) return null;
    if (parts.length == 2) {
      return parts[0]! * 60 + parts[1]!;
    }
    if (parts.length == 3) {
      return parts[0]! * 3600 + parts[1]! * 60 + parts[2]!;
    }
    return null;
  }

  /// Normalizes a title so duplicate Official Video / Audio uploads collapse.
  static String normalizeTitleKey(String raw) {
    var cleaned = raw.trim().toLowerCase();
    if (cleaned.isEmpty) return '';
    cleaned = cleaned.replaceAll(
      RegExp(
        r'\s*[\(\[]\s*(?:official\s*(?:music\s*)?(?:video|audio|lyric(?:al)?)|'
        r'lyric(?:al)?\s*(?:video)?|audio|hd|4k|full\s*video|from\s+"[^"]*")'
        r'\s*[\)\]]',
        caseSensitive: false,
      ),
      '',
    );
    cleaned = cleaned.replaceAll(RegExp(r'[^\w\s]+'), ' ');
    cleaned = cleaned.replaceAll(RegExp(r'\s+'), ' ').trim();
    return cleaned;
  }

  /// Filters out non-music clips, live radio streams, and extreme durations.
  static bool isCleanMusicCandidate(Map song, {bool allowLong = false}) {
    final ytid = song['ytid']?.toString().trim() ?? '';
    final title = song['title']?.toString().trim() ?? '';
    if (ytid.isEmpty || title.isEmpty) return false;
    if (song['isLive'] == true) return false;

    final durationSec = parseDurationSeconds(song['duration']);
    if (durationSec != null && durationSec > 0) {
      final maxAllowed = allowLong
          ? maxLongTrackDurationSeconds
          : maxTrackDurationSeconds;
      if (durationSec < minTrackDurationSeconds || durationSec > maxAllowed) {
        return false;
      }
    }

    if (_nonMusicTitlePattern.hasMatch(title)) {
      return false;
    }
    return true;
  }

  /// Ranks, deduplicates, cooldown-penalizes, and diversifies candidates.
  static List<Map<String, dynamic>> rankCandidates({
    required List<Map> candidates,
    required TasteProfileService taste,
    Set<String> excludeYtIds = const {},
    Set<String> likedYtIds = const {},
    Set<String> likedArtistKeys = const {},
    Set<String> preferredKeywords = const {},
    String? seedYtid,
    bool fromRadio = true,
    int limit = 25,
    int maxPerArtist = 2,
    bool avoidBackToBackArtist = true,
    bool allowLong = false,
    bool blockBhojpuri = true,
    bool enforcePersonalTaste = true,
  }) {
    if (candidates.isEmpty || limit <= 0) return const [];

    final normalizedSeed = seedYtid?.trim() ?? '';
    final seenIds = <String>{};
    final seenTitleArtists = <String>{};
    final scored = <_ScoredCandidate>[];

    for (var i = 0; i < candidates.length; i++) {
      final raw = candidates[i];
      final ytid = raw['ytid']?.toString().trim() ?? '';
      if (ytid.isEmpty ||
          ytid == normalizedSeed ||
          excludeYtIds.contains(ytid) ||
          !seenIds.add(ytid)) {
        continue;
      }

      if (!isCleanMusicCandidate(raw, allowLong: allowLong)) {
        continue;
      }

      if (blockBhojpuri && isBhojpuriContent(raw)) {
        continue;
      }
      if (enforcePersonalTaste && !isPreferredPersonalTaste(raw)) {
        continue;
      }

      if (taste.isRecentlySkipped(ytid) || taste.trackAffinity(ytid) <= -3.0) {
        continue;
      }

      final primaryArtistName = TasteProfileService.extractPrimaryArtistName(
        raw,
      );
      final primaryArtistKey = TasteProfileService.normalizeArtistKey(
        primaryArtistName,
      );
      final titleKey = normalizeTitleKey(raw['title']?.toString() ?? '');
      if (titleKey.isNotEmpty) {
        final dedupKey = '$titleKey::$primaryArtistKey';
        if (!seenTitleArtists.add(dedupKey)) {
          continue;
        }
      }

      final baseOrderWeight = fromRadio ? 20.0 : 10.0;
      final radioOrderScore = baseOrderWeight * (1.0 - min(i, 30) / 35.0);

      final trackScore = taste.trackAffinity(ytid).clamp(-10.0, 10.0);
      final artistScore = taste.artistAffinity(raw).clamp(-6.0, 12.0);

      final songArtistKeys = TasteProfileService.extractArtistKeys(raw);
      final hasLikedArtist = songArtistKeys.any(likedArtistKeys.contains);
      final likedArtistBoost = hasLikedArtist ? 3.5 : 0.0;
      final likedTrackBoost = likedYtIds.contains(ytid) ? 2.0 : 0.0;

      final cooldownPenalty = taste.isRecentlyPlayed(ytid) ? -14.0 : 0.0;

      var keywordBoost = 0.0;
      if (preferredKeywords.isNotEmpty) {
        final searchable =
            '${raw['title'] ?? ''} $primaryArtistName'.toLowerCase();
        var hits = 0;
        for (final kw in preferredKeywords) {
          if (kw.length >= 3 && searchable.contains(kw)) {
            hits++;
          }
        }
        keywordBoost = min(hits * 2.0, 4);
      }

      final sourceBonus =
          (raw['_recoSourceWeight'] as num?)?.toDouble() ?? 0;

      final totalScore = radioOrderScore +
          trackScore +
          artistScore +
          likedArtistBoost +
          likedTrackBoost +
          cooldownPenalty +
          keywordBoost +
          sourceBonus +
          requestedTasteBoost(raw);

      final cleaned = Map<String, dynamic>.from(raw)..remove('_recoSourceWeight');
      scored.add(
        _ScoredCandidate(
          song: cleaned,
          artistKey: primaryArtistKey,
          score: totalScore,
          originalIndex: i,
        ),
      );
    }

    scored.sort((a, b) {
      final cmp = b.score.compareTo(a.score);
      if (cmp != 0) return cmp;
      return a.originalIndex.compareTo(b.originalIndex);
    });

    final selected = <Map<String, dynamic>>[];
    final remaining = List<_ScoredCandidate>.from(scored);
    final artistCounts = <String, int>{};
    var lastArtist = '';
    final minDesiredFloor = min(limit, 5);

    while (selected.length < limit && remaining.isNotEmpty) {
      // 1. Prefer highest-scoring candidate not repeating the previous artist
      //    and within the per-artist cap.
      var pickIdx = remaining.indexWhere((item) {
        final artist = item.artistKey;
        final count = artist.isEmpty ? 0 : (artistCounts[artist] ?? 0);
        final isBackToBack =
            avoidBackToBackArtist && artist.isNotEmpty && artist == lastArtist;
        return !isBackToBack && (artist.isEmpty || count < maxPerArtist);
      });

      // 2. Allow consecutive same artist only if still within per-artist cap.
      if (pickIdx == -1) {
        pickIdx = remaining.indexWhere((item) {
          final artist = item.artistKey;
          final count = artist.isEmpty ? 0 : (artistCounts[artist] ?? 0);
          return artist.isEmpty || count < maxPerArtist;
        });
      }

      // 3. Only relax maxPerArtist when pool is too small to reach minDesiredFloor.
      if (pickIdx == -1) {
        if (selected.length < minDesiredFloor) {
          pickIdx = 0;
        } else {
          break;
        }
      }

      final chosen = remaining.removeAt(pickIdx);
      selected.add(chosen.song);
      if (chosen.artistKey.isNotEmpty) {
        artistCounts[chosen.artistKey] =
            (artistCounts[chosen.artistKey] ?? 0) + 1;
        lastArtist = chosen.artistKey;
      }
    }

    return selected;
  }

  /// Picks strong, non-skipped seed songs with artist diversity.
  static List<Map<String, dynamic>> selectSeeds({
    required List<Map> recentlyPlayed,
    required List<Map> likedSongs,
    required TasteProfileService taste,
    int count = 3,
    Set<String> preferYtIds = const {},
    Set<String> excludeYtIds = const {},
    bool enforcePersonalTaste = true,
  }) {
    if (count <= 0) return const [];

    final candidatePool = <Map<String, dynamic>>[];
    final seenIds = <String>{};

    void addCandidate(Map song, double baseWeight) {
      final ytid = song['ytid']?.toString().trim() ?? '';
      if (ytid.isEmpty ||
          excludeYtIds.contains(ytid) ||
          !seenIds.add(ytid)) {
        return;
      }
      if (!isCleanMusicCandidate(song, allowLong: true)) return;
      if (isBhojpuriContent(song)) return;
      if (enforcePersonalTaste && !isPreferredPersonalTaste(song)) {
        return;
      }
      if (taste.isRecentlySkipped(ytid) || taste.trackAffinity(ytid) < -1.0) {
        return;
      }

      final trackScore = taste.trackAffinity(ytid);
      final artistScore = taste.artistAffinity(song);
      final preferBonus = preferYtIds.contains(ytid) ? 4.0 : 0.0;
      final listenCount =
          ((song['listeningCount'] as num?)?.toInt() ?? 0).clamp(0, 10);

      candidatePool.add(
        Map<String, dynamic>.from(song)
          ..['_seedScore'] =
              baseWeight + trackScore + artistScore * 0.6 + preferBonus + listenCount * 0.4,
      );
    }

    for (var i = 0; i < recentlyPlayed.length && i < 30; i++) {
      final recencyBonus = (15 - min(i, 15)) * 0.35;
      addCandidate(recentlyPlayed[i], 3 + recencyBonus);
    }

    for (var i = 0; i < likedSongs.length && i < 20; i++) {
      addCandidate(likedSongs[i], 4);
    }

    candidatePool.sort((a, b) {
      final scoreA = (a['_seedScore'] as num?)?.toDouble() ?? 0;
      final scoreB = (b['_seedScore'] as num?)?.toDouble() ?? 0;
      return scoreB.compareTo(scoreA);
    });

    final chosen = <Map<String, dynamic>>[];
    final chosenArtists = <String>{};

    for (final song in candidatePool) {
      if (chosen.length >= count) break;
      final artistKey = TasteProfileService.normalizeArtistKey(
        TasteProfileService.extractPrimaryArtistName(song),
      );
      if (artistKey.isNotEmpty && !chosenArtists.add(artistKey)) {
        continue;
      }
      chosen.add(Map<String, dynamic>.from(song)..remove('_seedScore'));
    }

    if (chosen.length < count) {
      for (final song in candidatePool) {
        if (chosen.length >= count) break;
        final ytid = song['ytid']?.toString() ?? '';
        if (chosen.any((c) => c['ytid']?.toString() == ytid)) continue;
        chosen.add(Map<String, dynamic>.from(song)..remove('_seedScore'));
      }
    }

    return chosen;
  }

  /// Collects normalized artist keys from liked songs.
  static Set<String> extractLikedArtistKeys(Iterable songs) {
    final keys = <String>{};
    for (final item in songs) {
      if (item is! Map) continue;
      keys.addAll(TasteProfileService.extractArtistKeys(item));
    }
    return keys;
  }
}

class _ScoredCandidate {
  _ScoredCandidate({
    required this.song,
    required this.artistKey,
    required this.score,
    required this.originalIndex,
  });

  final Map<String, dynamic> song;
  final String artistKey;
  final double score;
  final int originalIndex;
}

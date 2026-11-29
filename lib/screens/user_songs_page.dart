import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:musify/constants/app_constants.dart';
import 'package:musify/extensions/l10n.dart';
import 'package:musify/main.dart' show logger, audioHandler;
import 'package:musify/services/common_services.dart';
import 'package:musify/services/data_manager.dart';
import 'package:musify/services/settings_manager.dart';
import 'package:musify/utilities/app_utils.dart';
import 'package:musify/utilities/flutter_toast.dart';
import 'package:musify/utilities/playlist_utils.dart';
import 'package:musify/widgets/confirmation_dialog.dart';
import 'package:musify/widgets/mini_player_bottom_space.dart';
import 'package:musify/widgets/playlist_page/empty_playlist_state.dart';
import 'package:musify/widgets/song_bar.dart';
import 'package:musify/widgets/sort_chips.dart';

enum OfflineSortType { default_, title, artist, dateAdded }

/// Parses [raw] (`DateTime`, epoch milliseconds, or ISO-8601 string) for history grouping.
DateTime? parseHistoryTimestamp(dynamic raw) {
  if (raw is DateTime) return raw;
  if (raw is int) return DateTime.fromMillisecondsSinceEpoch(raw);
  if (raw is String) return DateTime.tryParse(raw);
  return null;
}

/// Maps a song's [playedAt] timestamp to `Today`, `Yesterday`, `Last week`,
/// `<Month YYYY>`, or `Earlier` when missing.
String formatHistoryBucketLabel(DateTime? playedAt, DateTime now) {
  if (playedAt == null) return 'Earlier';
  final today = DateTime(now.year, now.month, now.day);
  final playedDay = DateTime(playedAt.year, playedAt.month, playedAt.day);
  final dayDiff = today.difference(playedDay).inDays;

  if (dayDiff <= 0) return 'Today';
  if (dayDiff == 1) return 'Yesterday';
  if (dayDiff <= 7) return 'Last week';
  return DateFormat('MMMM yyyy').format(playedDay);
}

/// Groups history entries into ordered chronological date buckets without
/// altering play order inside each bucket.
List<({String label, List<Map> songs})> groupHistorySongsByDate(
  List songs, {
  DateTime? now,
}) {
  final referenceNow = now ?? DateTime.now();
  final buckets = <String, ({int rank, int monthOrder, List<Map> songs})>{};

  for (final item in songs) {
    if (item is! Map) continue;
    final playedAt = parseHistoryTimestamp(item['lastPlayed']);
    final label = formatHistoryBucketLabel(playedAt, referenceNow);

    final (rank, monthOrder) = switch (label) {
      'Today' => (0, 0),
      'Yesterday' => (1, 0),
      'Last week' => (2, 0),
      'Earlier' => (4, 0),
      _ => (3, -(playedAt!.year * 12 + playedAt.month)),
    };

    buckets
        .putIfAbsent(
          label,
          () => (rank: rank, monthOrder: monthOrder, songs: <Map>[]),
        )
        .songs
        .add(item);
  }

  final entries = buckets.entries.toList()
    ..sort((a, b) {
      final rankCmp = a.value.rank.compareTo(b.value.rank);
      if (rankCmp != 0) return rankCmp;
      return a.value.monthOrder.compareTo(b.value.monthOrder);
    });

  return [
    for (final entry in entries) (label: entry.key, songs: entry.value.songs),
  ];
}

class UserSongsPage extends StatefulWidget {
  const UserSongsPage({super.key, required this.page});

  final String page;

  @override
  State<UserSongsPage> createState() => _UserSongsPageState();
}

class _UserSongsPageState extends State<UserSongsPage> {
  List _getDisplayList(List songsList) {
    if (widget.page == 'offline') {
      return _sortOfflineSongsLocal(songsList, _getCurrentOfflineSortType());
    }
    return songsList;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.page == 'recents') {
      return _buildHistoryPage(context);
    }

    final title = getTitle(widget.page, context);
    final isOfflineSongs = title == context.l10n!.offlineSongs;

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Padding(
        padding: commonSingleChildScrollViewPadding,
        child: ValueListenableBuilder(
          valueListenable: widget.page == 'liked'
              ? userLikedSongsList
              : userOfflineSongs,
          builder: (_, songsList, __) => _buildCustomScrollView(
            title,
            songsList.length,
            isOfflineSongs,
          ),
        ),
      ),
    );
  }

  Widget _buildHistoryPage(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final recentsTitle = context.l10n!.recentlyPlayed;

    return ValueListenableBuilder(
      valueListenable: userRecentlyPlayed,
      builder: (context, songsList, _) {
        final groups = groupHistorySongsByDate(songsList);
        final playlist = {
          'ytid': '',
          'title': recentsTitle,
          'source': 'user-created',
          'list': songsList,
        };
        var flatIndex = 0;

        final slivers = <Widget>[];
        if (groups.isEmpty) {
          slivers.add(
            EmptyPlaylistState(
              icon: FluentIcons.history_24_regular,
              message: context.l10n!.playlistEmpty,
            ),
          );
        } else {
          for (final group in groups) {
            final sectionStartIndex = flatIndex;
            flatIndex += group.songs.length;
            slivers.add(
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 20, 12, 8),
                  child: Text(
                    group.label,
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ),
            );
            slivers.add(
              SliverList(
                delegate: SliverChildBuilderDelegate((context, idx) {
                  final song = group.songs[idx];
                  final itemIndex = sectionStartIndex + idx;
                  return RepaintBoundary(
                    key: listItemKey('user_song_recents', itemIndex, song),
                    child: _buildSongBar(
                      song,
                      itemIndex,
                      BorderRadius.zero,
                      playlist,
                      isRecentSong: true,
                      showMusicDuration: true,
                    ),
                  );
                }, childCount: group.songs.length),
              ),
            );
          }
        }
        slivers.add(const SliverMiniPlayerBottomSpace());

        return Scaffold(
          appBar: AppBar(
            title: const Text('History'),
            actions: [
              if (songsList.isNotEmpty)
                IconButton(
                  icon: const Icon(FluentIcons.delete_24_regular),
                  tooltip: context.l10n!.clearRecentlyPlayed,
                  onPressed: () => _showClearRecentsDialog(context),
                ),
            ],
          ),
          body: Padding(
            padding: commonSingleChildScrollViewPadding,
            child: CustomScrollView(slivers: slivers),
          ),
        );
      },
    );
  }

  OfflineSortType _getCurrentOfflineSortType() {
    return OfflineSortType.values.firstWhere(
      (e) => e.name == offlineSortSetting,
      orElse: () => OfflineSortType.default_,
    );
  }

  Widget _buildCustomScrollView(
    String title,
    int songsLength,
    bool isOfflineSongs,
  ) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: _buildHeaderSection(title, songsLength, isOfflineSongs),
        ),
        buildSongList(title),
        const SliverMiniPlayerBottomSpace(),
      ],
    );
  }

  String getTitle(String page, BuildContext context) {
    return switch (page) {
      'liked' => context.l10n!.likedSongs,
      'offline' => context.l10n!.offlineSongs,
      'recents' => context.l10n!.recentlyPlayed,
      _ => context.l10n!.playlist,
    };
  }

  Widget _buildHeaderSection(
    String title,
    int songsLength,
    bool isOfflineSongs,
  ) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        if (songsLength > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 12),
            child: Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    icon: const Icon(FluentIcons.play_24_filled),
                    label: Text(context.l10n!.play),
                    onPressed: () {
                      final songsList = widget.page == 'liked'
                          ? userLikedSongsList.value
                          : userOfflineSongs.value;
                      final sortedList = _getDisplayList(songsList);
                      final playlist = {
                        'ytid': '',
                        'title': title,
                        'source': 'user-created',
                        'list': sortedList,
                      };
                      audioHandler.playPlaylistSong(
                        playlist: playlist,
                        songIndex: 0,
                      );
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: colorScheme.secondaryContainer,
                      foregroundColor: colorScheme.onSecondaryContainer,
                    ),
                    icon: const Icon(FluentIcons.arrow_shuffle_24_filled),
                    label: Text(context.l10n!.shuffle),
                    onPressed: () async {
                      final songs = widget.page == 'liked'
                          ? userLikedSongsList.value
                          : userOfflineSongs.value;
                      if (songs.isEmpty) return;
                      final shuffled = List<Map>.from(songs.whereType<Map>())
                        ..shuffle();
                      await audioHandler.addPlaylistToQueue(
                        shuffled,
                        replace: true,
                        startIndex: 0,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        if (isOfflineSongs && songsLength > 1) ...[
          SortChips<OfflineSortType>(
            currentSortType: _getCurrentOfflineSortType(),
            sortTypes: OfflineSortType.values,
            sortTypeToString: _getSortTypeDisplayText,
            onSelected: (type) {
              setState(() {
                addOrUpdateData<String>(
                  'settings',
                  'offlineSortType',
                  type.name,
                );
                offlineSortSetting = type.name;
              });
            },
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }

  void _showClearRecentsDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (BuildContext dialogContext) {
        return ConfirmationDialog(
          confirmationMessage: context.l10n!.clearRecentlyPlayedQuestion,
          submitMessage: context.l10n!.clear,
          isDangerous: true,
          onCancel: () => Navigator.pop(dialogContext),
          onSubmit: () {
            Navigator.pop(dialogContext);
            userRecentlyPlayed.value = [];
            addOrUpdateData<List>('user', 'recentlyPlayedSongs', []);
            showToast(context, context.l10n!.recentlyPlayedMsg);
          },
        );
      },
    );
  }

  Widget buildSongList(String title) {
    final isLikedSongs = title == context.l10n!.likedSongs;
    final isOfflineSongs = title == context.l10n!.offlineSongs;

    final songsList = widget.page == 'liked'
        ? userLikedSongsList.value
        : userOfflineSongs.value;
    final listKeyScope = 'user_song_${widget.page}';
    final displayList = _getDisplayList(songsList);
    final playlist = {
      'ytid': '',
      'title': title,
      'source': 'user-created',
      'list': displayList,
    };

    if (displayList.isEmpty) {
      final emptyIcon = isLikedSongs
          ? FluentIcons.heart_24_regular
          : FluentIcons.cloud_off_24_regular;
      return EmptyPlaylistState(
        icon: emptyIcon,
        message: context.l10n!.playlistEmpty,
      );
    }

    return SliverList(
      key: isOfflineSongs ? ValueKey(_getCurrentOfflineSortType()) : null,
      delegate: SliverChildBuilderDelegate((context, index) {
        final song = displayList[index];
        final borderRadius = getItemBorderRadius(index, displayList.length);
        return RepaintBoundary(
          key: listItemKey(listKeyScope, index, song),
          child: _buildSongBar(song, index, borderRadius, playlist),
        );
      }, childCount: displayList.length),
    );
  }

  Widget _buildSongBar(
    Map song,
    int index,
    BorderRadius borderRadius,
    Map playlist, {
    bool isRecentSong = false,
    bool showMusicDuration = false,
  }) {
    final isLikedSongs = playlist['title'] == context.l10n!.likedSongs;

    return SongBar(
      key: listItemKey('user_song', index, song),
      song,
      true,
      showMusicDuration: showMusicDuration,
      onPlay: () {
        final fullIndex = PlaylistUtils.findSongIndexByYtid(
          playlist,
          song['ytid'],
        );
        if (fullIndex == -1) {
          logger.log(
            'Warning: Song ${song['ytid']} not found in full song list',
          );
        }
        audioHandler.playPlaylistSong(
          playlist: playlist,
          songIndex: fullIndex != -1 ? fullIndex : index,
        );
      },
      borderRadius: borderRadius,
      isRecentSong: isRecentSong,
      isFromLikedSongs: isLikedSongs,
    );
  }

  String _getSortTypeDisplayText(OfflineSortType type) {
    return switch (type) {
      OfflineSortType.default_ => context.l10n!.default_,
      OfflineSortType.title => context.l10n!.name,
      OfflineSortType.artist => context.l10n!.artist,
      OfflineSortType.dateAdded => context.l10n!.dateAdded,
    };
  }

  List _sortOfflineSongsLocal(List list, OfflineSortType type) {
    final sortedList = List<dynamic>.from(list);
    switch (type) {
      case OfflineSortType.default_:
        return sortedList;
      case OfflineSortType.title:
        sortedList.sort((a, b) {
          final titleA = (a['title'] ?? '').toString().toLowerCase();
          final titleB = (b['title'] ?? '').toString().toLowerCase();
          return titleA.compareTo(titleB);
        });
        break;
      case OfflineSortType.artist:
        sortedList.sort((a, b) {
          final artistA = (a['artist'] ?? '').toString().toLowerCase();
          final artistB = (b['artist'] ?? '').toString().toLowerCase();
          return artistA.compareTo(artistB);
        });
        break;
      case OfflineSortType.dateAdded:
        sortedList.sort((a, b) {
          final dateA = a['dateAdded'] as int? ?? 0;
          final dateB = b['dateAdded'] as int? ?? 0;
          return dateB.compareTo(dateA);
        });
        break;
    }
    return sortedList;
  }
}

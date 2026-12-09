import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:fluentui_system_icons/fluentui_system_icons.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:musify/main.dart';
import 'package:musify/services/common_services.dart';
import 'package:musify/widgets/spinner.dart';

class RadioPage extends StatefulWidget {
  const RadioPage({super.key});

  @override
  State<RadioPage> createState() => _RadioPageState();
}

class _RadioPageState extends State<RadioPage> {
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _loadingMoreNotifier = ValueNotifier(false);
  final Set<String> _loadedStationIds = {};
  List<dynamic> _stations = [];
  bool _isLoading = true;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _loadStations();
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _loadingMoreNotifier.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 350) {
      _loadMoreStations();
    }
  }

  Future<void> _loadStations({bool forceRefresh = false}) async {
    try {
      final results = await getPopularRadioStations(forceRefresh: forceRefresh);
      if (!mounted) return;
      setState(() {
        _stations = List<dynamic>.from(results);
        _loadedStationIds
          ..clear()
          ..addAll(
            _stations
                .whereType<Map>()
                .map((s) => s['ytid']?.toString().trim() ?? '')
                .where((id) => id.isNotEmpty),
          );
        _isLoading = false;
        _hasMore = true;
      });
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        if (_scrollController.position.maxScrollExtent <= 0 &&
            _stations.isNotEmpty &&
            _hasMore) {
          _loadMoreStations();
        }
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _loadMoreStations() async {
    if (_loadingMoreNotifier.value || !_hasMore || _isLoading) return;
    _loadingMoreNotifier.value = true;
    try {
      final result = await getMorePopularRadioStations(
        excludeYtIds: _loadedStationIds,
      );
      if (!mounted) return;

      final rawNext = result['stations'] as List<dynamic>? ?? const [];
      final newStations = <dynamic>[];
      for (final item in rawNext) {
        final id = item is Map ? (item['ytid']?.toString().trim() ?? '') : '';
        if (id.isNotEmpty && _loadedStationIds.add(id)) {
          newStations.add(item);
        }
      }

      setState(() {
        if (newStations.isNotEmpty) {
          _stations.addAll(newStations);
        }
        _hasMore = (result['hasMore'] as bool?) ?? false;
      });
    } finally {
      if (mounted) {
        _loadingMoreNotifier.value = false;
      }
    }
  }

  Future<void> _refresh() => _loadStations(forceRefresh: true);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Radio',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        actions: [
          IconButton(
            icon: const Icon(FluentIcons.arrow_clockwise_24_regular),
            onPressed: _refresh,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: _isLoading
            ? const Spinner()
            : _stations.isEmpty
            ? Center(
                child: Text(
                  'No radio stations available',
                  style: TextStyle(color: colorScheme.onSurfaceVariant),
                ),
              )
            : CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                    sliver: SliverGrid.builder(
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 2,
                            crossAxisSpacing: 14,
                            mainAxisSpacing: 18,
                            childAspectRatio: 1.12,
                          ),
                      itemCount: _stations.length,
                      itemBuilder: (context, index) {
                        final item = _stations[index];
                        final title = item['title']?.toString() ?? '';
                        final subtitle =
                            item['subtitle']?.toString() ?? 'Radio Station';
                        final imageUrl = item['image']?.toString() ?? '';

                        return GestureDetector(
                          onTap: () async {
                            final ytid = item['ytid']?.toString() ?? '';
                            if (ytid.isNotEmpty) {
                              if (ytid.startsWith('PL') ||
                                  ytid.startsWith('RD') ||
                                  ytid.length > 15) {
                                unawaited(context.push('/home/playlist/$ytid'));
                              } else {
                                await audioHandler.playPlaylistSong(
                                  playlist: {'title': title, 'list': _stations},
                                  songIndex: index,
                                );
                              }
                            }
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              AspectRatio(
                                aspectRatio: 16 / 9,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(14),
                                      child: ColoredBox(
                                        color:
                                            colorScheme.surfaceContainerHighest,
                                        child: imageUrl.isNotEmpty
                                            ? CachedNetworkImage(
                                                imageUrl: imageUrl,
                                                fit: BoxFit.cover,
                                                memCacheWidth: 480,
                                                errorWidget: (_, __, ___) =>
                                                    Center(
                                                      child: Icon(
                                                        Icons.radio_rounded,
                                                        size: 40,
                                                        color: colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                    ),
                                              )
                                            : Center(
                                                child: Icon(
                                                  Icons.radio_rounded,
                                                  size: 40,
                                                  color: colorScheme
                                                      .onSurfaceVariant,
                                                ),
                                              ),
                                      ),
                                    ),
                                    Positioned(
                                      right: 8,
                                      bottom: 8,
                                      child: Container(
                                        width: 34,
                                        height: 34,
                                        decoration: BoxDecoration(
                                          color: Colors.black.withValues(
                                            alpha: 0.75,
                                          ),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          FluentIcons.play_16_filled,
                                          color: Colors.white,
                                          size: 16,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  SliverToBoxAdapter(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _loadingMoreNotifier,
                      builder: (_, isLoadingMore, __) {
                        if (!isLoadingMore) return const SizedBox.shrink();
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 16),
                          child: Center(
                            child: SizedBox(
                              height: 30,
                              width: 30,
                              child: CircularProgressIndicator(
                                strokeWidth: 2.5,
                                color: colorScheme.primary,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SliverToBoxAdapter(child: SizedBox(height: 84)),
                ],
              ),
      ),
    );
  }
}

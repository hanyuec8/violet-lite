// This source code is a part of Project Violet.
// Copyright (C) 2020-2024. violet-team. Licensed under the Apache-2.0 License.

// ignore_for_file: use_build_context_synchronously

import 'dart:async';
import 'dart:math';

import 'package:auto_animated/auto_animated.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:modal_bottom_sheet/modal_bottom_sheet.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:violet/component/hentai.dart';
import 'package:violet/component/hitomi/hybrid_loader.dart';
import 'package:violet/component/hitomi/message_corpus_manager.dart';
import 'package:violet/component/hitomi/population.dart';
import 'package:violet/context/modal_bottom_sheet_context.dart';
import 'package:violet/database/query.dart';
import 'package:violet/database/user/search.dart';
import 'package:violet/locale/locale.dart' as trans;
import 'package:violet/log/log.dart';
import 'package:violet/model/article_list_item.dart';
import 'package:violet/pages/search/message_search_view.dart';
import 'package:violet/pages/search/search_bar_page.dart';
import 'package:violet/pages/search/search_page_controller.dart';
import 'package:violet/pages/search/search_page_modify.dart';
import 'package:violet/component/hitomi/hitomi_nozomi.dart';
import 'package:violet/pages/segment/double_tap_to_top.dart';
import 'package:violet/pages/segment/platform_navigator.dart';
import 'package:violet/settings/settings.dart';
import 'package:violet/style/palette.dart';
import 'package:violet/widgets/article_item/article_list_item_widget.dart';
import 'package:violet/widgets/debounce_widget.dart';
import 'package:violet/widgets/search_bar.dart';
import 'package:violet/widgets/theme_switchable_state.dart';

bool blurred = false;

class SearchPage extends StatefulWidget {
  final String? searchKeyWord;
  final FocusNode? focusNode;
  final bool skipInitialSearch;

  const SearchPage({
    super.key,
    this.searchKeyWord,
    this.focusNode,
    this.skipInitialSearch = false,
  });

  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends ThemeSwitchableState<SearchPage>
    with AutomaticKeepAliveClientMixin<SearchPage>, DoubleTapToTopMixin {
  @override
  bool get wantKeepAlive => widget.searchKeyWord == null;

  @override
  VoidCallback? get shouldReloadCallback =>
      () => _shouldReload = true;

  late final String getxId;
  late final SearchPageController c;
  int _searchGeneration = 0;

  @override
  void initState() {
    super.initState();

    getxId = const Uuid().v4();
    c = Get.put(
      SearchPageController(
        reloadForce: reloadForce,
        isMainSearch: widget.searchKeyWord == null,
      ),
      tag: getxId,
    );

    c.init(context);

    if (!widget.skipInitialSearch) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        doInitialSearch();
      });
    }
  }

  doInitialSearch() async {
    final generation = _searchGeneration;

    try {
      final query = widget.searchKeyWord ?? '';
      c.latestQuery = (null, query);
      c.mainHybridPage = 1;
      c.resetLocalDbCursor();
      final composedQuery = Settings.composeQueryWithDefaultTags(
        query,
        applyDefaultTags: widget.searchKeyWord == null,
      );
      final effectiveSort = HybridLoader.resolveEffectiveSortMode(
        composedQuery,
        c.searchSortMode.value,
      );
      final hybridList = await HybridLoader.fetchMainHybridArticles(
        query: query,
        page: 1,
        pageSize: SearchPageController.defaultPageSize,
        sortMode: c.searchSortMode.value,
        applyDefaultTags: widget.searchKeyWord == null,
      );

      if (generation != _searchGeneration) {
        return;
      }

      c.mainHybridPage = 2;
      c.baseCount = 0;
      c.searchPageNum.value = 0;
      for (final item in hybridList) {
        item.result['_hybridPage'] = 1;
      }
      c.updateLocalDbCursor(hybridList, effectiveSort);
      c.queryResult = hybridList;
      unawaited(c.autoQueueArticlesForDownload(hybridList));
      if (c.filterController.isPopulationSort) {
        await Population.ensureLoaded();
        Population.sortByPopulation(c.queryResult);
      }
      c.searchTotalResultCount.value = hybridList.length;
      if (c.scrollController?.hasClients ?? false) {
        c.scrollController?.jumpTo(0.0);
      }
      reloadForce();
    } catch (e, st) {
      Logger.error(
        '[Initial-Search] E: $e\n'
        '$st',
      );
      c.showErrorToast('Failed to search all: $e');
    }
  }

  Future<void> searchFromDeeplink(String query) async {
    if (widget.searchKeyWord != null || query.trim().isEmpty) return;

    _searchGeneration++;

    try {
      final db = await SearchLogDatabase.getInstance();
      await db.insertSearchLog(query);
    } catch (e, st) {
      await Logger.error(
        '[searchFromDeeplink-log] E: ${e.toString()}\n${st.toString()}',
      );
    }

    c.latestQuery = (null, query);
    c.doSearch();
    if (c.scrollController?.hasClients ?? false) {
      c.scrollController?.jumpTo(0);
    }
    reloadForce();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    c.initScroll(context);
    doubleTapToTopScrollController = c.scrollController;
  }

  bool _shouldReload = false;
  ResultPanelWidget? _cachedPannel;
  ObjectKey sliverKey = ObjectKey(const Uuid().v4());
  Timer? _holdTimer;

  void reloadForce({bool isAppend = false}) {
    if (!mounted) return;
    setState(() {
      _cachedPannel = null;
      if (!isAppend) {
        _shouldReload = true;
        sliverKey = ObjectKey(const Uuid().v4());
      }
    });
  }

  // https://stackoverflow.com/questions/60643355/is-it-possible-to-have-both-expand-and-contract-effects-with-the-slivers-in
  @override
  Widget build(BuildContext context) {
    super.build(context);

    print('build!');

    if (_cachedPannel == null || _shouldReload) {
      if (_shouldReload) {
        c.itemKeys.clear();
        _shouldReload = false;
      }

      print('searchResultType: ${Settings.searchResultType.value}');

      final panel = ResultPanelWidget(
        searchResultType: Settings.searchResultType.value,
        resultList: c.getSearchList(),
        itemKeys: c.itemKeys,
        sliverKey: sliverKey,
        keyPrefix: 'search',
      );

      _cachedPannel = panel;
    }

    final slivers = [
      if (widget.searchKeyWord == null)
        SliverPersistentHeader(
          floating: true,
          delegate: AnimatedOpacitySliver(
            searchBar: Stack(
              children: <Widget>[searchBar(), hitomiFilter(), popularSort()],
            ),
          ),
        )
      else
        SliverToBoxAdapter(child: Container(height: 16)),
      _cachedPannel!,
    ];

    late Widget scrollView;

    if (widget.searchKeyWord == null) {
      scrollView = CustomScrollView(
        controller: c.scrollController,
        physics: const BouncingScrollPhysics(),
        slivers: slivers,
      );
    } else {
      scrollView = CupertinoPageScaffold(
        navigationBar: CupertinoNavigationBar(
          border: const Border(bottom: BorderSide(color: Colors.transparent)),
          leading: CupertinoButton(
            padding: const EdgeInsets.all(10),
            onPressed: _showSortModeDialog,
            child: Obx(() {
              final mode = c.searchSortMode.value;
              final isCustom = mode != SearchSortMode.latest;
              final icon = mode == SearchSortMode.oldest
                  ? Icons.history
                  : isCustom
                      ? MdiIcons.fire
                      : MdiIcons.sortClockAscendingOutline;
              return Icon(
                icon,
                size: 21.0,
                color: isCustom ? Settings.majorColor.value : Colors.grey,
              );
            }),
          ),
          middle: Text(widget.searchKeyWord!),
          trailing: CupertinoButton(
            padding: const EdgeInsets.all(10),
            onPressed: alignLongPress,
            child: const Icon(MdiIcons.filter, size: 21.0, color: Colors.grey),
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: NestedScrollView(
            controller: c.scrollController,
            physics: const ScrollPhysics(parent: PageScrollPhysics()),
            headerSliverBuilder:
                (BuildContext context, bool innerBoxIsScrolled) {
                  return [];
                },
            body: CustomScrollView(
              controller: ModalScrollController.of(context),
              physics: const BouncingScrollPhysics(),
              slivers: slivers,
            ),
          ),
        ),
      );
    }

    final pageKeyListener = KeyboardListener(
      focusNode: widget.focusNode ?? FocusNode(),
      autofocus: true,
      onKeyEvent: (KeyEvent event) {
        if (event is KeyDownEvent) {
          _holdTimer ??= Timer.periodic(const Duration(milliseconds: 100), (_) {
            switch (event.logicalKey) {
              case LogicalKeyboardKey.keyW:
                c.scrollController!.animateTo(
                  c.scrollController!.offset - 300,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                );
                break;
              case LogicalKeyboardKey.keyS:
                c.scrollController!.animateTo(
                  c.scrollController!.offset + 300,
                  duration: const Duration(milliseconds: 250),
                  curve: Curves.easeInOut,
                );
                break;
            }
          });
        } else if (event is KeyUpEvent) {
          _holdTimer?.cancel();
          _holdTimer = null;
        }
      },
      child: scrollView,
    );

    return Scaffold(
      body: SafeArea(bottom: false, child: pageKeyListener),
      floatingActionButton: _floatingActionButton(),
    );
  }

  Widget _floatingActionButton() {
    return FloatingActionButton.extended(
      backgroundColor: Settings.majorColor.value,
      label: Obx(
        () => AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          switchInCurve: Curves.easeIn,
          switchOutCurve: Curves.easeOut,
          transitionBuilder: (Widget child, Animation<double> animation) =>
              FadeTransition(
                opacity: animation,
                child: SizeTransition(
                  sizeFactor: animation,
                  axis: Axis.horizontal,
                  child: child,
                ),
              ),
          child: !c.isExtended.value
              ? const Icon(MdiIcons.bookOpenPageVariantOutline)
              : Row(
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(right: 4.0),
                      child: Icon(MdiIcons.bookOpenPageVariantOutline),
                    ),
                    Obx(
                      () => Text(
                        '${c.searchPageNum.value + c.baseCount}/${c.getSearchList().length}/${c.searchTotalResultCount}',
                      ),
                    ),
                  ],
                ),
        ),
      ),
      onPressed: () async {
        var rr = await showDialog(
          context: context,
          builder: (BuildContext context) => SearchPageModifyPage(
            curPage: c.searchPageNum.value + c.baseCount,
            maxPage: c.searchTotalResultCount.value,
          ),
        );
        if (rr == null) return;

        if (rr[0] == 1) {
          final setPage = rr[1] as int;

          c.latestQuery = (
            SearchResult(results: [], offset: setPage),
            c.latestQuery!.$2,
          );

          c.doSearch(setPage);
        } else if (rr[0] == 2) {
          await c.jumpToLastArticle(context);
        } else if (rr[0] == 3) {
          c.pinCurrentPosition();
        }
      },
    );
  }

  Widget _searchBarActionButton({
    required String tooltip,
    required IconData icon,
    required Color color,
    required double size,
    required VoidCallback onTap,
  }) {
    return SizedBox(
      width: 32,
      height: 56,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Tooltip(
            message: tooltip,
            child: Icon(icon, color: color, size: size),
          ),
        ),
      ),
    );
  }

  Widget searchBar() {
    final hasQuery =
        c.latestQuery != null && c.latestQuery!.$2.trim().isNotEmpty;
    final activeDefaultTags = widget.searchKeyWord == null
        ? Settings.normalizedDefaultTags
        : '';
    final hasDefaultTags = activeDefaultTags.isNotEmpty;
    final searchHintText = hasQuery
        ? c.latestQuery!.$2
        : hasDefaultTags
            ? '기본 태그: $activeDefaultTags'
            : widget.searchKeyWord ??
                trans.Translations.instance?.trans('search') ??
                'Search';

    return ListenableBuilder(
      listenable: MessageCorpusManager.instance,
      builder: (context, _) {
        final canDialogue = MessageCorpusManager.instance.isReady;

        return Container(
          padding: const EdgeInsets.fromLTRB(8, 8, 72 * 2, 0),
          child: SizedBox(
            height: 64,
            child: Card(
              shape: const RoundedRectangleBorder(
                borderRadius: BorderRadius.all(Radius.circular(4.0)),
              ),
              elevation: !Settings.themeFlat.value ? 100 : 0,
              clipBehavior: Clip.antiAliasWithSaveLayer,
              child: Material(
                color: Settings.themeWhat.value
                    ? (Settings.themeBlack.value
                        ? Palette.blackThemeBackground
                        : Colors.grey.shade900.withValues(alpha: 0.4))
                    : Colors.grey.shade200.withValues(alpha: 0.4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: InkWell(
                        onTap: showSearchBar,
                        onDoubleTap: () async {
                          if (widget.searchKeyWord != null) return;
                          c.latestQuery = (
                            null,
                            'random:${Random().nextDouble() + 1}',
                          );
                          c.doSearch();
                        },
                        child: SizedBox(
                          height: 64,
                          child: Row(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(
                                  left: 12,
                                  right: 10,
                                ),
                                child: Icon(
                                  Icons.search,
                                  size: 22,
                                  color: Settings.majorColor.value,
                                ),
                              ),
                              Expanded(
                                child: Text(
                                  searchHintText,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    color: hasQuery
                                        ? Theme.of(
                                            context,
                                          ).textTheme.bodyLarge?.color
                                        : Theme.of(context).hintColor,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (hasQuery)
                      _searchBarActionButton(
                        tooltip: '태그 취소',
                        icon: Icons.close,
                        color: Colors.grey,
                        size: 19,
                        onTap: () {
                          c.latestQuery = (null, '');
                          reloadForce(isAppend: false);
                          c.doSearch();
                        },
                      ),
                    if (canDialogue)
                      _searchBarActionButton(
                        tooltip: '한국어 대사 검색',
                        icon: MdiIcons.commentSearchOutline,
                        color: Settings.majorColor.value,
                        size: 21,
                        onTap: () {
                          PlatformNavigator.navigateSlide(
                            context,
                            const MessageSearchView(),
                          );
                        },
                      ),
                    _searchBarActionButton(
                      tooltip: '태그 즐겨찾기',
                      icon: MdiIcons.starOutline,
                      color: Settings.majorColor.value,
                      size: 22,
                      onTap: _showFavoriteTagsSheet,
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  void _showFavoriteTagsSheet() {
    showDialog(
      context: context,
      barrierColor: Colors.black54,
      barrierDismissible: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final favs = Settings.favoriteTags.value.where((e) => e.trim().isNotEmpty).toList();
            return Dialog(
              alignment: Alignment.topCenter,
              insetPadding: const EdgeInsets.fromLTRB(16, 76, 16, 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              elevation: 16,
              backgroundColor: Settings.themeWhat.value
                  ? (Settings.themeBlack.value
                      ? Palette.blackThemeBackground
                      : Colors.grey.shade900)
                  : Colors.white,
              child: Container(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.star, color: Settings.majorColor.value, size: 22),
                        const SizedBox(width: 8),
                        const Text(
                          '태그 즐겨찾기',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        const Spacer(),
                        IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(context),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (favs.isEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 24),
                        alignment: Alignment.center,
                        child: Column(
                          children: [
                            Icon(Icons.star_outline, size: 40, color: Colors.grey.shade400),
                            const SizedBox(height: 8),
                            Text(
                              '등록된 즐겨찾기 태그가 없습니다.\n검색창에서 태그를 길게 누르면 즐겨찾기에 등록됩니다.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey.shade500, fontSize: 13),
                            ),
                          ],
                        ),
                      )
                    else ...[
                      Text(
                        '태그를 터치하면 즉시 검색되고 맨 위로 이동합니다.',
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade600),
                      ),
                      const SizedBox(height: 12),
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: MediaQuery.of(context).size.height * 0.5,
                        ),
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            children: favs.map((tag) {
                              return InputChip(
                                avatar: Icon(Icons.star, size: 16, color: Settings.majorColor.value),
                                label: Text(tag),
                                deleteIcon: const Icon(Icons.close, size: 16),
                                onDeleted: () async {
                                  await Settings.removeFavoriteTag(tag);
                                  setModalState(() {});
                                  setState(() {});
                                },
                                onPressed: () {
                                  Navigator.pop(context);
                                  c.latestQuery = (null, tag);
                                  c.doSearch();
                                },
                              );
                            }).toList(),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  showSearchBar() async {
    if (widget.searchKeyWord != null) return;

    await Future.delayed(const Duration(milliseconds: 200));

    c.heroFlareControls.play('search2close');

    if (!mounted) return;
    final query = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (context) {
          return SearchBarPage(
            assetProvider: c.asset,
            initText: c.latestQuery != null ? c.latestQuery!.$2 : '',
            heroController: c.heroFlareControls,
          );
        },
        fullscreenDialog: true,
      ),
    );

    try {
      final db = await SearchLogDatabase.getInstance();
      await db.insertSearchLog(query);
      setState(() {
        c.heroFlareControls.play('close2search');
      });
      if (query == null) return;

      c.latestQuery = (null, query);
      c.doSearch();
      reloadForce();
    } catch (e, st) {
      await Logger.error(
        '[showSearchBar] E: ${e.toString()}\n${st.toString()}',
      );
    }
  }

  hitomiFilter() {
    final width = MediaQuery.of(context).size.width;

    final filterOverlay = InkWell(
      onTap: () async {
        await c.toggleHitomiOnlyFilter(context);
      },
      child: SizedBox(
        height: 64,
        width: 64,
        child: Stack(
          alignment: Alignment.center,
          children: <Widget>[
            Obx(() {
              if (c.isHitomiFilterLoading.value) {
                return SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.5,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      Settings.majorColor.value,
                    ),
                  ),
                );
              }
              if (c.isHitomiFilterUsed.value) {
                return Icon(
                  MdiIcons.eyeCheckOutline,
                  color: Settings.majorColor.value,
                );
              }
              return const Icon(
                MdiIcons.eyeOutline,
                color: Colors.grey,
              );
            }),
          ],
        ),
      ),
    );

    final filterBody = Card(
      color: Palette.themeColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(4.0)),
      ),
      elevation: !Settings.themeFlat.value ? 100 : 0,
      clipBehavior: Clip.antiAliasWithSaveLayer,
      child: filterOverlay,
    );

    return Container(
      padding: EdgeInsets.fromLTRB(width - 8 - 64 - 8 - 64, 8, 8, 0),
      child: SizedBox(
        height: 64,
        child: Hero(
          tag: 'hitomifilter${ModalBottomSheetContext.getCount()}',
          child: Tooltip(
            message: 'Hitomi 전용 필터 (로컬 DB 미포함 최신작)',
            child: filterBody,
          ),
        ),
      ),
    );
  }

  popularSort() {
    final width = MediaQuery.of(context).size.width;

    final sortOverlay = InkWell(
      onTap: _showSortModeDialog,
      onLongPress: alignLongPress,
      child: SizedBox(
        height: 64,
        width: 64,
        child: Center(
          child: Obx(() {
            final mode = c.searchSortMode.value;
            final isCustom = mode != SearchSortMode.latest;
            final icon = mode == SearchSortMode.oldest
                ? Icons.history
                : isCustom
                    ? MdiIcons.fire
                    : MdiIcons.sortClockAscendingOutline;
            return Icon(
              icon,
              color: isCustom ? Settings.majorColor.value : Colors.grey,
              size: 26,
            );
          }),
        ),
      ),
    );

    final sortBody = Card(
      color: Palette.themeColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(4.0)),
      ),
      elevation: !Settings.themeFlat.value ? 100 : 0,
      clipBehavior: Clip.antiAliasWithSaveLayer,
      child: sortOverlay,
    );

    return Container(
      padding: EdgeInsets.fromLTRB(width - 8 - 64, 8, 8, 0),
      child: SizedBox(
        height: 64,
        child: Tooltip(
          message: '정렬 방식 (길게 눌러 보기 모드 변경)',
          child: sortBody,
        ),
      ),
    );
  }

  void _showSortModeDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Row(
            children: [
              Icon(MdiIcons.sortVariant, color: Settings.majorColor.value),
              const SizedBox(width: 8),
              const Text('정렬 방식'),
            ],
          ),
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          content: Obx(() {
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _buildSortRadioItem(
                  SearchSortMode.latest,
                  MdiIcons.clockOutline,
                ),
                _buildSortRadioItem(
                  SearchSortMode.oldest,
                  Icons.history,
                ),
                _buildSortRadioItem(
                  SearchSortMode.popularWeek,
                  MdiIcons.fire,
                ),
                _buildSortRadioItem(
                  SearchSortMode.popularMonth,
                  MdiIcons.calendarMonthOutline,
                ),
                _buildSortRadioItem(
                  SearchSortMode.popularYear,
                  MdiIcons.calendarStar,
                ),
                _buildSortRadioItem(
                  SearchSortMode.popularAll,
                  MdiIcons.starCircleOutline,
                ),
              ],
            );
          }),
        );
      },
    );
  }

  Widget _buildSortRadioItem(SearchSortMode mode, IconData icon) {
    final isSelected = c.searchSortMode.value == mode;
    return ListTile(
      leading: Icon(
        icon,
        color: isSelected ? Settings.majorColor.value : Colors.grey,
      ),
      title: Text(
        mode.label,
        style: TextStyle(
          fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
          color: isSelected ? Settings.majorColor.value : null,
        ),
      ),
      subtitle: Text(
        mode.description,
        style: const TextStyle(fontSize: 12),
      ),
      trailing: isSelected
          ? Icon(Icons.check, color: Settings.majorColor.value)
          : null,
      onTap: () async {
        Navigator.pop(context);
        if (c.searchSortMode.value == mode) return;

        _searchGeneration++;
        c.searchSortMode.value = mode;
        await Settings.searchSortMode.setValue(mode);
        c.latestQuery ??= (null, widget.searchKeyWord ?? '');
        reloadForce(isAppend: false);
        c.doSearch();
      },
    );
  }

  alignLongPress() async {
    final currentType = Settings.searchResultType.value;
    final sheetBg = Settings.themeWhat.value
        ? const Color(0xFF222225)
        : Colors.white;
    final selected = await showModalBottomSheet<SearchResultType>(
      context: context,
      backgroundColor: sheetBg,
      barrierColor: Colors.black54,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (sheetContext) {
        Widget buildOption({
          required SearchResultType type,
          required IconData icon,
          required String title,
          required String subtitle,
        }) {
          final isSelected = currentType == type;
          return ListTile(
            leading: Icon(
              icon,
              color: isSelected ? Settings.majorColor.value : Colors.grey,
            ),
            title: Text(
              title,
              style: TextStyle(
                fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                color: isSelected ? Settings.majorColor.value : null,
              ),
            ),
            subtitle: Text(subtitle, style: const TextStyle(fontSize: 12)),
            trailing: isSelected
                ? Icon(Icons.check, color: Settings.majorColor.value)
                : null,
            onTap: () => Navigator.pop(sheetContext, type),
          );
        }

        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Icon(Icons.view_quilt, color: Settings.majorColor.value),
                    const SizedBox(width: 8),
                    const Text(
                      '보기 모드 선택',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              buildOption(
                type: SearchResultType.threeGrid,
                icon: Icons.grid_view,
                title: '그리드뷰 (3열)',
                subtitle: '작품을 3열 그리드로 표시',
              ),
              buildOption(
                type: SearchResultType.ultra,
                icon: Icons.view_agenda_outlined,
                title: '디테일뷰 (태그 포함)',
                subtitle: '썸네일, 상세 정보 및 태그 목록을 표시',
              ),
              buildOption(
                type: SearchResultType.detailMinimal,
                icon: Icons.view_headline,
                title: '디테일(미니멀뷰)',
                subtitle: '제목, 작가, 종류, 언어, 날짜, 품번만 간략히 표시',
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );

    if (selected == null || selected == currentType) return;
    await Settings.searchResultType.setValue(selected);
    if (mounted) {
      setState(() {
        _shouldReload = true;
      });
    }
  }
}

class ResultPanelWidget extends StatelessWidget {
  final SearchResultType searchResultType;
  final List<QueryResult> resultList;
  final ObjectKey sliverKey;
  final Map<String, GlobalKey> itemKeys;
  final bool bookmarkMode;
  final String keyPrefix;
  final BookmarkCallback? bookmarkCallback;
  final BookmarkCheckCallback? bookmarkCheckCallback;
  final bool isCheckMode;
  final List<int>? checkedArticle;

  const ResultPanelWidget({
    super.key,
    required this.searchResultType,
    required this.resultList,
    required this.sliverKey,
    required this.itemKeys,
    required this.keyPrefix,
    this.bookmarkMode = false,
    this.bookmarkCallback,
    this.bookmarkCheckCallback,
    this.isCheckMode = false,
    this.checkedArticle,
  });

  @override
  Widget build(BuildContext context) {
    final windowWidth = MediaQuery.of(context).size.width;
    final padding = bookmarkMode
        ? const EdgeInsets.fromLTRB(12, 0, 12, 16)
        : const EdgeInsets.fromLTRB(8, 0, 8, 16);

    switch (searchResultType) {
      case SearchResultType.threeGrid:
      case SearchResultType.twoGrid:
        final columnCount = searchResultType == SearchResultType.threeGrid
            ? 3
            : 2;
        final simpleModeColumnCount = Settings.useTabletMode.value
            ? columnCount * 2
            : columnCount;
        return SliverPadding(
          padding: padding,
          sliver: SliverGrid(
            key: sliverKey,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: simpleModeColumnCount,
              crossAxisSpacing: 8,
              mainAxisSpacing: 8,
              childAspectRatio: 3 / 4,
            ),
            delegate: SliverChildBuilderDelegate((
              BuildContext context,
              int index,
            ) {
              return articleItem(
                index,
                windowWidth,
                (windowWidth - 4.0) / simpleModeColumnCount,
                alignment: Alignment.bottomCenter,
                debouncing: bookmarkMode,
              );
            }, childCount: resultList.length),
          ),
        );

      case SearchResultType.bigLine:
      case SearchResultType.detail:
      case SearchResultType.ultra:
      case SearchResultType.detailMinimal:
        if (Settings.useTabletMode.value ||
            MediaQuery.of(context).orientation == Orientation.landscape) {
          const kDetailModeColumnCount = 2;
          final aspectRatioHeight =
              Settings.useTabletMode.value && searchResultType.isUltra
              ? 220
              : 130;

          return SliverPadding(
            padding: padding,
            sliver: LiveSliverGrid(
              key: sliverKey,
              controller: ScrollController(),
              showItemInterval: const Duration(milliseconds: 50),
              showItemDuration: const Duration(milliseconds: 150),
              visibleFraction: 0.001,
              itemCount: resultList.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: kDetailModeColumnCount,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio:
                    (windowWidth / kDetailModeColumnCount) / aspectRatioHeight,
              ),
              itemBuilder: (context, index, animation) {
                return articleItem(
                  index,
                  windowWidth,
                  (windowWidth - 4.0) / kDetailModeColumnCount,
                  showDetail: searchResultType.isDetailLike,
                  showUltra: searchResultType.isUltra,
                  addBottomPadding: true,
                );
              },
            ),
          );
        } else {
          return SliverList(
            key: key,
            delegate: SliverChildBuilderDelegate((
              BuildContext context,
              int index,
            ) {
              return articleItem(
                index,
                windowWidth,
                windowWidth - 4.0,
                showDetail: searchResultType.isDetailLike,
                showUltra: searchResultType.isUltra,
                addBottomPadding: true,
              );
            }, childCount: resultList.length),
          );
        }
    }
  }

  articleItem(
    int index,
    double windowWidth,
    double width, {
    bool showDetail = false,
    bool showUltra = false,
    bool addBottomPadding = false,
    Alignment alignment = Alignment.center,
    bool debouncing = false,
  }) {
    final keyStr = '$keyPrefix/${resultList[index].id()}/$index';

    GlobalKey? itemGlobalKey;
    if (itemKeys.length < 10) {
      itemGlobalKey = itemKeys.putIfAbsent(keyStr, () => GlobalKey());
    } else if (itemKeys.containsKey(keyStr)) {
      itemGlobalKey = itemKeys[keyStr];
    }

    final article = Provider<ArticleListItem>.value(
      value: ArticleListItem.fromArticleListItem(
        queryResult: resultList[index],
        showDetail: showDetail,
        showUltra: showUltra,
        addBottomPadding: addBottomPadding,
        width: width,
        thumbnailTag: '${keyPrefix}_${resultList[index].id()}_$index',
        bookmarkMode: bookmarkMode,
        bookmarkCallback: bookmarkCallback,
        bookmarkCheckCallback: bookmarkCheckCallback,
        usableTabList: resultList,
      ),
      child: !isCheckMode
          ? const ArticleListItemWidget()
          : ArticleListItemWidget(
              isCheckMode: true,
              isChecked: checkedArticle!.contains(resultList[index].id()),
            ),
    );

    final aligned = Padding(
      key: itemGlobalKey ?? ValueKey(keyStr),
      padding: EdgeInsets.zero,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(child: article),
      ),
    );

    if (debouncing) {
      return DebounceWidget(child: aligned);
    } else {
      return aligned;
    }
  }
}

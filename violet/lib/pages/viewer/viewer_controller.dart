// This source code is a part of Project Violet.
// Copyright (C) 2020-2024. violet-team. Licensed under the Apache-2.0 License.

import 'dart:async';
import 'dart:io';

import 'package:extended_image/extended_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_typeahead/flutter_typeahead.dart';
import 'package:get/get.dart';
import 'package:violet/component/app_cache_manager.dart';
import 'package:violet/component/manga_translation_prefetcher.dart';
import 'package:violet/component/manga_translation_profile.dart';
import 'package:violet/component/translation/translation_telemetry.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';
import 'package:violet/component/hitomi/message_corpus_manager.dart';
import 'package:violet/component/hitomi/message_search.dart';
import 'package:violet/log/log.dart';
import 'package:violet/pages/settings/translation_model_manager_sheet.dart';
import 'package:violet/pages/viewer/others/preload_page_view.dart';
import 'package:violet/pages/viewer/others/scrollable_positioned_list/scrollable_positioned_list.dart';
import 'package:violet/pages/viewer/viewer_page_provider.dart';
import 'package:violet/script/script_manager.dart';
import 'package:violet/server/violet.dart';
import 'package:violet/settings/settings.dart';
import 'package:violet/widgets/article_item/image_provider_manager.dart';

enum ViewType { vertical, horizontal }

class ViewerController extends GetxController {
  /// viewer target options
  final ViewerPageProvider provider;
  late final int articleId;
  late final int maxPage;
  var onTwoPage = false.obs;
  var secondPageToSecondPage = Settings.secondPageToSecondPage.value.obs;

  /// this variable used in [_appBarTwoPage] and [_HorizontalViewerPageState]
  /// if true, then lock the [_onPageChanged] method on [_HorizontalViewerPageState]
  var onTwoPageJump = false;

  /// viewer callbacks
  late AsyncCallback close;
  late Function replace;
  late Function stopTimer;
  late Function startTimer;

  /// common viewer options
  var page = 0.obs;
  var viewType = Settings.isHorizontal.value
      ? ViewType.horizontal.obs
      : ViewType.vertical.obs;
  var animation = Settings.animation.value.obs;
  var rightToLeft = Settings.rightToLeft.value.obs;
  var imgQuality = Settings.imageQuality.value.obs;
  var fullscreen = (!Settings.disableFullScreen.value).obs;

  /// horizontal viewer option
  var viewScrollType = Settings.scrollVertical.value
      ? ViewType.vertical.obs
      : ViewType.horizontal.obs;

  /// vertical viewer options
  var padding = Settings.padding.value.obs;

  /// overlay options
  var leftRightButton = (!Settings.disableOverlayButton.value).obs;
  var appBarToBottom = Settings.moveToAppBarToBottom.value.obs;
  var showSlider = Settings.showSlider.value.obs;
  var indicator = Settings.showPageNumberIndicator.value.obs;
  late RxBool thumb;
  var thumbSize = Settings.thumbSize.value.obs;
  var search = false.obs;
  var bookmark = false.obs;

  double get thumbSizeValue =>
      [180.0, 140.0, 120.0, 96.0][thumbSize.value] *
      ((Platform.isWindows || Platform.isLinux || Platform.isMacOS)
          ? 3.0
          : 1.0);

  /// timer options
  var timer = false.obs;
  var timerTick = Settings.timerTick.value.obs;

  /// Phase 4/5 + Production On-Device Translation & Telemetry
  late final String? articleTranslationLang;
  late final bool bubbleOnlyTranslation =
      resolveTranslationDetectionMode(provider.articleClass) ==
      TranslationDetectionMode.bubbleOnly;
  late final RxBool onDeviceTranslation;
  var showOriginalText = false.obs;
  final RxMap<int, LabPageReport> pageTranslations = <int, LabPageReport>{}.obs;
  final Set<int> _translatingPages = <int>{};
  final Set<int> _prefetchingPages = <int>{};
  final Map<int, ({String? filePath, String? imageUrl})> _pageImageSources = {};
  final Map<int, Future<void>> _loadInFlight = {};
  Worker? _pageTranslationWorker;
  bool _isDisposed = false;

  bool isTranslatingOrPrefetching(int pageIndex) =>
      _translatingPages.contains(pageIndex) ||
      _prefetchingPages.contains(pageIndex);

  late final MangaTranslationPrefetcher translationPrefetcher =
      MangaTranslationPrefetcher(
    profile: DeviceTranslationProfile.fromName(
      Settings.translationDeviceProfile.value,
      useNpu: Settings.translationUseNpu.value,
    ),
  );

  String get _effectiveTranslationLang => articleTranslationLang ?? 'ja';

  void prefetchTranslationIfEnabled(
    int currentPage,
    Future<Uint8List?> Function(int pageIndex) imageLoader,
  ) {
    if (!onDeviceTranslation.value) return;
    translationPrefetcher.prefetchNext(
      currentPage: currentPage,
      maxPage: maxPage,
      imageLoader: imageLoader,
    );
  }

  Future<Uint8List?> _readPageBytes(
    int pageIndex, {
    String? filePath,
    String? imageUrl,
  }) async {
    final path = filePath ??
        (provider.useFileSystem && pageIndex < provider.uris.length
            ? provider.uris[pageIndex]
            : null);
    if (path != null && path.isNotEmpty) {
      final f = File(path);
      if (await f.exists()) {
        return f.readAsBytes();
      }
    }
    if (provider.useProvider) {
      if ((imageUrl == null || imageUrl.isEmpty) &&
          (pageIndex >= urlCache.length ||
              urlCache[pageIndex] == null ||
              headerCache[pageIndex] == null)) {
        await load(pageIndex);
      }
      final url = imageUrl ??
          (pageIndex < urlCache.length ? urlCache[pageIndex]?.value : null);
      final headers =
          pageIndex < headerCache.length ? headerCache[pageIndex] : null;
      if (url != null && url.isNotEmpty) {
        final cached = await getCachedImageFile(url);
        if (cached != null && await cached.exists()) {
          final bytes = await cached.readAsBytes();
          if (bytes.isNotEmpty) return bytes;
        }
        try {
          final data = await ExtendedNetworkImageProvider(
            url,
            headers: headers,
            cache: true,
            cacheMaxAge: AppCacheManager.viewerCacheMaxAge,
            retries: 6,
            timeRetry: const Duration(milliseconds: 300),
          ).getNetworkImageData();
          if (data != null && data.isNotEmpty) {
            return data;
          }
        } catch (_) {}
      }
    }
    return null;
  }

  Future<void> translatePageIfEnabled(
    int pageIndex, {
    String? filePath,
    String? imageUrl,
    bool forceForeground = false,
  }) async {
    _pageImageSources[pageIndex] = (filePath: filePath, imageUrl: imageUrl);
    if (_isDisposed || !onDeviceTranslation.value) return;
    final visibleRadius = onTwoPage.value ? 1 : 0;
    final isCurrentOrVisible =
        forceForeground || (pageIndex - page.value).abs() <= visibleRadius;
    final lang = _effectiveTranslationLang;
    final cacheKey = 'violet_${articleId}_p$pageIndex';

    if (pageTranslations.containsKey(pageIndex)) {
      // 이미 프리패치로 번역된 페이지에 진입한 경우에도 텔레메트리 적재 및 다음 페이지 프리패치 연쇄 실행
      if (isCurrentOrVisible) {
        final existing = pageTranslations[pageIndex];
        if (existing != null) {
          PipelineService.instance.recordTelemetryIfNeeded(lang, existing);
        }
        unawaited(_prefetchUpcomingPages(pageIndex, lang));
      }
      return;
    }

    final memCached = PipelineService.instance.getCached(
      lang,
      cacheKey,
      bubbleOnly: bubbleOnlyTranslation,
    );
    if (memCached != null) {
      pageTranslations[pageIndex] = memCached;
      if (isCurrentOrVisible) {
        PipelineService.instance.recordTelemetryIfNeeded(lang, memCached);
        unawaited(_prefetchUpcomingPages(pageIndex, lang));
      }
      return;
    }

    if (_translatingPages.contains(pageIndex)) {
      return;
    }

    // 현재 보고 있는 페이지(또는 양면 보기의 인접 페이지)만 포그라운드로 즉시 번역.
    // 단, 바로 다음 페이지 이미지가 뒤늦게 로드됐고 현재 페이지가 이미 번역 완료 상태라면 즉시 프리패치 시작.
    if (!isCurrentOrVisible) {
      if (pageIndex == page.value + 1 && pageTranslations.containsKey(page.value)) {
        unawaited(_prefetchUpcomingPages(page.value, lang));
      }
      return;
    }

    final modelsReady = await PipelineService.instance.hasRequiredModelsFor(lang);
    if (!modelsReady || _isDisposed || !onDeviceTranslation.value) return;
    if (pageTranslations.containsKey(pageIndex) || _translatingPages.contains(pageIndex)) {
      return;
    }

    _translatingPages.add(pageIndex);
    try {
      final bytes = await _readPageBytes(
        pageIndex,
        filePath: filePath,
        imageUrl: imageUrl,
      );
      if (bytes == null || bytes.isEmpty || _isDisposed || !onDeviceTranslation.value) {
        return;
      }

      final report = await PipelineService.instance.processBytes(
        imageBytes: bytes,
        language: lang,
        cacheKey: cacheKey,
        bubbleOnly: bubbleOnlyTranslation,
        onProgress: (partial) {
          if (_isDisposed || !onDeviceTranslation.value) return;
          pageTranslations[pageIndex] = partial;
        },
      );
      if (_isDisposed || !onDeviceTranslation.value) return;
      pageTranslations[pageIndex] = report;
      unawaited(_prefetchUpcomingPages(pageIndex, lang));
    } catch (e) {
      Logger.warning('[viewer-translation] page=$pageIndex error: $e');
    } finally {
      _translatingPages.remove(pageIndex);
    }
  }

  Future<void> _prefetchUpcomingPages(int currentPage, String lang) async {
    if (_isDisposed || !onDeviceTranslation.value) return;
    if (!await PipelineService.instance.hasRequiredModelsFor(lang)) return;
    final offsets = onTwoPage.value ? const [1, 2, 3] : const [1, 2];

    for (final offset in offsets) {
      if (_isDisposed || !onDeviceTranslation.value) return;
      final nextPage = currentPage + offset;
      if (nextPage < 0 || nextPage >= maxPage) continue;

      final cacheKey = 'violet_${articleId}_p$nextPage';
      final alreadyCached = PipelineService.instance.getCached(
        lang,
        cacheKey,
        bubbleOnly: bubbleOnlyTranslation,
      );
      if (alreadyCached != null) {
        if (!pageTranslations.containsKey(nextPage)) {
          pageTranslations[nextPage] = alreadyCached;
        }
        continue;
      }
      if (pageTranslations.containsKey(nextPage) ||
          _translatingPages.contains(nextPage) ||
          _prefetchingPages.contains(nextPage)) {
        continue;
      }

      _prefetchingPages.add(nextPage);
      try {
        final src = _pageImageSources[nextPage];
        final bytes = await _readPageBytes(
          nextPage,
          filePath: src?.filePath,
          imageUrl: src?.imageUrl,
        );
        if (bytes == null || bytes.isEmpty || _isDisposed || !onDeviceTranslation.value) {
          continue;
        }
        await PipelineService.instance.prefetchBytes(
          imageBytes: bytes,
          language: lang,
          cacheKey: cacheKey,
          bubbleOnly: bubbleOnlyTranslation,
        );
        if (_isDisposed || !onDeviceTranslation.value) return;
        final cached = PipelineService.instance.getCached(
          lang,
          cacheKey,
          bubbleOnly: bubbleOnlyTranslation,
        );
        if (cached != null && !pageTranslations.containsKey(nextPage)) {
          pageTranslations[nextPage] = cached;
        }
      } catch (_) {
      } finally {
        _prefetchingPages.remove(nextPage);
      }
    }
  }

  Future<void> toggleOnDeviceTranslation(BuildContext context) async {
    if (onDeviceTranslation.value) {
      onDeviceTranslation.value = false;
      return;
    }
    final lang = _effectiveTranslationLang;
    final modelsReady = await PipelineService.instance.hasRequiredModelsFor(lang);
    if (!modelsReady) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('온디바이스 번역 모델이 설치되지 않았습니다.'),
          action: SnackBarAction(
            label: '모델 관리',
            onPressed: () async {
              await showTranslationModelManagerSheet(context: context);
              if (_isDisposed) return;
              final nowReady = await PipelineService.instance.hasRequiredModelsFor(lang);
              if (nowReady && !onDeviceTranslation.value) {
                onDeviceTranslation.value = true;
                final cur = page.value;
                final src = _pageImageSources[cur];
                unawaited(
                  translatePageIfEnabled(
                    cur,
                    filePath: src?.filePath,
                    imageUrl: src?.imageUrl,
                    forceForeground: true,
                  ),
                );
              }
            },
          ),
        ),
      );
      return;
    }
    onDeviceTranslation.value = true;
    final cur = page.value;
    final src = _pageImageSources[cur];
    unawaited(
      translatePageIfEnabled(
        cur,
        filePath: src?.filePath,
        imageUrl: src?.imageUrl,
        forceForeground: true,
      ),
    );
  }

  @override
  void onInit() {
    super.onInit();
    _pageTranslationWorker = ever<int>(page, (currentPage) {
      if (_isDisposed || !onDeviceTranslation.value) return;
      final src = _pageImageSources[currentPage];
      unawaited(
        translatePageIfEnabled(
          currentPage,
          filePath: src?.filePath,
          imageUrl: src?.imageUrl,
          forceForeground: true,
        ),
      );
      if (onTwoPage.value && currentPage + 1 < maxPage) {
        final nextSrc = _pageImageSources[currentPage + 1];
        unawaited(
          translatePageIfEnabled(
            currentPage + 1,
            filePath: nextSrc?.filePath,
            imageUrl: nextSrc?.imageUrl,
            forceForeground: true,
          ),
        );
      }
    });
  }

  @override
  void onClose() {
    _isDisposed = true;
    _pageTranslationWorker?.dispose();
    _pageTranslationWorker = null;
    translationPrefetcher.clear();
    pageTranslations.clear();
    _translatingPages.clear();
    _prefetchingPages.clear();
    _pageImageSources.clear();
    _loadInFlight.clear();
    if (TranslationTelemetryService.instance.enabled) {
      unawaited(TranslationTelemetryService.instance.flushNow());
    }
    unawaited(PipelineService.instance.releaseRuntimeMemory());
    super.onClose();
  }

  /// internal options
  var onSession = true.obs;
  var isStaring = true;
  var sliderOnChange = false;

  /// these are used on overlay
  var overlay = false.obs;
  var overlayButton = (!Settings.disableOverlayButton.value).obs;
  var opacity = 0.0.obs;

  /// scroll controllers
  /// instances declared with var can be replaced by the
  /// corresponding library implementation restrictions.
  final verticalItemScrollController = ItemScrollController();
  late PreloadPageController horizontalPageController;
  var thumbController = ScrollController();
  final searchText = TextEditingController(text: '');
  SuggestionsController<(String, String, int)>? suggestionsController;

  /// Is enabled search?
  var messages = <MessageSearchResult>[];
  String latestSearch = '';
  var messageIndex = 0.obs;

  /// image infos
  late RxList<bool> isImageLoaded;
  late List<RxString?> urlCache;
  late List<Map<String, String>?> headerCache;
  late List<double> imgHeight;
  late List<double> estimatedImgHeight;
  late List<double> realImgHeight;
  late List<double> realImgWidth;
  late RxList<Key> imgKeys;
  late List<bool> loadingEstimaed;

  /// this variable used in [vertical_viewer_page]
  /// this will be consumed on [_itemPositionsListener]
  bool onJump = false;

  ViewerController(
    BuildContext context,
    this.provider, {
    required this.close,
    required this.replace,
    required this.stopTimer,
    required this.startTimer,
    int? initialPage,
  }) {
    articleId = provider.id;
    maxPage = provider.uris.length;
    articleTranslationLang = resolveArticleTranslationLanguage(provider.language);
    onDeviceTranslation =
        (Settings.autoTranslate.value && articleTranslationLang != null).obs;
    thumb = provider.useFileSystem.obs;
    isImageLoaded = List.filled(
      provider.uris.length,
      provider.useFileSystem,
    ).obs;

    onTwoPage =
        (!Settings.disableTwoPageView.value &&
                MediaQuery.of(context).orientation == Orientation.landscape)
            .obs;

    if (initialPage != null &&
        initialPage >= 0 &&
        (initialPage < maxPage ||
            (secondPageToSecondPage.value && initialPage < maxPage + 1))) {
      page.value = initialPage;
    }
    horizontalPageController = PreloadPageController(
      initialPage: onTwoPage.value ? page.value ~/ 2 : page.value,
    );

    headerCache = List<Map<String, String>?>.filled(maxPage, null);
    urlCache = List<RxString?>.filled(maxPage, null);
    imgHeight = List<double>.filled(maxPage, 0);
    estimatedImgHeight = List<double>.filled(maxPage, 0);
    realImgHeight = List<double>.filled(maxPage, 0);
    realImgWidth = List<double>.filled(maxPage, 0);
    imgKeys = List<Key>.generate(
      provider.uris.length,
      (index) => ValueKey('img_$index'),
    ).obs;
    loadingEstimaed = List<bool>.filled(maxPage, false);
  }

  jump(int page) {
    if (page < 0) return;
    if (page >= maxPage &&
        (!secondPageToSecondPage.value || page >= maxPage + 1)) {
      return;
    }

    this.page.value = page;

    if (viewType.value == ViewType.vertical) {
      verticalItemScrollController.scrollTo(
        index: page,
        duration: const Duration(microseconds: 1),
        alignment: 0.12,
      );
    } else {
      horizontalPageController.jumpToPage(onTwoPage.value ? page ~/ 2 : page);
    }
  }

  move(int page) {
    if (page < 0) return;
    if (page >= maxPage &&
        (!secondPageToSecondPage.value || page >= maxPage + 1)) {
      return;
    }

    if (!animation.value) {
      jump(page);
      return;
    }

    this.page.value = page;

    if (viewType.value == ViewType.vertical) {
      sliderOnChange = true;
      verticalItemScrollController
          .scrollTo(
            index: page,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeInOut,
            alignment: 0.12,
          )
          .then(
            (value) =>
                Future.delayed(const Duration(milliseconds: 300)).then((value) {
                  sliderOnChange = false;
                }),
          );
    } else {
      horizontalPageController.animateToPage(
        onTwoPage.value ? page ~/ 2 : page,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeInOut,
      );
    }
  }

  prev() => move(page.value - (onTwoPage.value ? 2 : 1));
  next() => move(page.value + (onTwoPage.value ? 2 : 1));

  Future<void> load(int index) {
    if (!provider.useProvider || index < 0 || index >= maxPage) {
      return Future.value();
    }
    if (headerCache[index] != null && urlCache[index] != null) {
      return Future.value();
    }
    final existing = _loadInFlight[index];
    if (existing != null) return existing;

    final future = () async {
      if (headerCache[index] == null) {
        var header = await provider.provider!.getHeader(index);
        headerCache[index] = header;
      }

      if (urlCache[index] == null) {
        var url = await provider.provider!.getImageUrl(index);
        urlCache[index] = RxString(url);
      }
    }().whenComplete(() {
      _loadInFlight.remove(index);
    });
    _loadInFlight[index] = future;
    return future;
  }

  precache(BuildContext context, int index) async {
    if (index < 0 || maxPage <= index) return;

    await load(index);

    if (!context.mounted) return;
    final ImageProvider baseProvider = ExtendedNetworkImageProvider(
      urlCache[index]!.value,
      headers: headerCache[index],
      cache: true,
      cacheMaxAge: AppCacheManager.viewerCacheMaxAge,
    );
    final ImageProvider targetProvider = Settings.useLowPerf.value
        ? ExtendedResizeImage.resizeIfNeeded(
            provider: baseProvider,
            cacheHeight: (MediaQuery.of(context).size.width * 2.0).toInt(),
          )
        : baseProvider;
    await precacheImage(
      targetProvider,
      context,
      onError: (error, stackTrace) {
        Logger.error('[precache-error] E: $error\n$stackTrace');
      },
    );
    AppCacheManager.scheduleEnforceBudget();
  }

  middleButton() {
    if (!overlay.value) {
      overlay.value = !overlay.value;
      opacity.value = 1.0;
      if (!Settings.disableFullScreen.value) {
        SystemChrome.setEnabledSystemUIMode(
          SystemUiMode.manual,
          overlays: [SystemUiOverlay.top, SystemUiOverlay.bottom],
        );
      }
    } else {
      if (!Settings.disableFullScreen.value) {
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: []);
      }
      opacity.value = 0.0;
      Future.delayed(
        const Duration(milliseconds: 300),
      ).then((value) => overlay.value = !overlay.value);
    }
  }

  leftButton() {
    if (rightToLeft.value) {
      prev();
    } else {
      next();
    }
  }

  rightButton() {
    if (rightToLeft.value) {
      next();
    } else {
      prev();
    }
  }

  gotoSearchIndex() {
    final index = messages[messageIndex.value - 1].page;

    jump(index);
  }

  onModifiedText() async {
    suggestionsController?.close();
    final query = searchText.text.trim();
    if (query.isEmpty || latestSearch == query) return;
    latestSearch = query;

    if (MessageCorpusManager.instance.isReady) {
      final hits =
          await MessageCorpusManager.instance.searchInArticle(articleId, query);
      messages = hits
          .where((h) => h.matchScore >= 75.0)
          .map(
            (h) => MessageSearchResult(
              matchScore: h.matchScore,
              id: h.articleId,
              page: h.page,
              correctness: h.correctness,
              rect: h.rect.toList(),
              rawText: h.rawText,
            ),
          )
          .toList();
    } else {
      final remote = await VioletServer.searchMessageWord(articleId, query);
      messages = (remote ?? <MessageSearchResult>[])
          .where((e) => e.matchScore >= 80.0)
          .toList();
    }

    messages.sort((a, b) => a.page.compareTo(b.page));
    if (messages.isEmpty) {
      messageIndex.value = 0;
      return;
    }
    messageIndex.value = 1;
    gotoSearchIndex();
  }

  refreshImgUrlWhenRequired() async {
    if (ProviderManager.dirty(articleId)) {
      await ProviderManager.refresh(
        articleId,
        isImageLoaded.map((element) => !element).toList(),
      );
      for (var i = 0; i < isImageLoaded.length; i++) {
        if (!isImageLoaded[i]) {
          if (urlCache[i] == null) {
            urlCache[i] = RxString(await provider.provider!.getImageUrl(i));
          } else {
            urlCache[i]!.value = await provider.provider!.getImageUrl(i);
          }
        }
      }
    }
  }

  Future<void> refreshPageImage(int index) async {
    if (index < 0 || index >= maxPage) return;
    final oldUrl = urlCache[index]?.value;
    if (oldUrl != null && oldUrl.isNotEmpty) {
      clearMemoryImageCache(oldUrl);
      try {
        await clearDiskCachedImage(oldUrl);
      } catch (_) {}
    }
    try {
      await ScriptManager.refresh();
    } catch (_) {}
    try {
      if (provider.useProvider && provider.provider != null) {
        if (ProviderManager.isExists(articleId)) {
          await ProviderManager.refresh(
            articleId,
            List<bool>.generate(maxPage, (i) => !isImageLoaded[i]),
          );
        } else if (provider.provider!.isRefreshable()) {
          await provider.provider!.refresh();
        }
        final newUrl = await provider.provider!.getImageUrl(index);
        final newHeader = await provider.provider!.getHeader(index);
        headerCache[index] = newHeader;
        if (urlCache[index] == null) {
          urlCache[index] = RxString(newUrl);
        } else {
          urlCache[index]!.value = newUrl;
        }
      }
    } catch (e, st) {
      Logger.error('[viewer-refreshPageImage] E: $e\n$st');
    }
    imgKeys[index] = ValueKey(
      'img_${index}_${DateTime.now().millisecondsSinceEpoch}',
    );
  }
}

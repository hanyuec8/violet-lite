// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:violet/component/hitomi/hybrid_loader.dart';
import 'package:violet/component/query_translate.dart';
import 'package:violet/database/query.dart';
import 'package:violet/database/user/bookmark.dart';
import 'package:violet/database/user/download.dart';
import 'package:violet/log/log.dart';
import 'package:violet/other/dialogs.dart';
import 'package:violet/pages/artist_info/artist_info_page.dart';
import 'package:violet/pages/common/toast.dart';
import 'package:violet/pages/download/download_page.dart';
import 'package:violet/settings/settings.dart';

/// 작가/그룹 상세 페이지 언어 코드에 대응하는 한국어 표시명을 반환합니다.
String artistLanguageLabel(String lang) {
  switch (lang) {
    case 'all':
      return '전체';
    case 'korean':
      return '한국어';
    case 'japanese':
      return '일본어';
    case 'english':
      return '영어';
    case 'chinese':
      return '중국어';
    default:
      return lang;
  }
}

/// 선택된 언어와 제외 태그 조건을 통과하고 id 중복이 제거된 작품 목록을 반환합니다.
List<QueryResult> filterArticlesForBatchDownload(
  List<QueryResult> source,
  String language, {
  bool Function(QueryResult)? isExcluded,
}) {
  final langFiltered = language == 'all'
      ? List<QueryResult>.from(source)
      : ArtistInfoPage.filterByLanguage(source, language);
  final excludeFn = isExcluded ?? Settings.isExcluded;
  final seen = <int>{};
  final result = <QueryResult>[];
  for (final qr in langFiltered) {
    if (excludeFn(qr)) continue;
    if (!seen.add(qr.id())) continue;
    result.add(qr);
  }
  result.sort((a, b) => b.id().compareTo(a.id()));
  return result;
}

/// 기존 다운로드 목록(existingIds) 기준으로 신규 작품과 중복 작품을 분리합니다.
({List<QueryResult> fresh, List<QueryResult> duplicates}) splitExistingDownloads(
  List<QueryResult> articles,
  Set<String> existingIds,
) {
  final fresh = <QueryResult>[];
  final duplicates = <QueryResult>[];
  for (final qr in articles) {
    if (existingIds.contains(qr.id().toString())) {
      duplicates.add(qr);
    } else {
      fresh.add(qr);
    }
  }
  return (fresh: fresh, duplicates: duplicates);
}

/// 작가/그룹의 선택된 언어 전체 작품을 페이지 단위로 수집합니다.
Future<List<QueryResult>> collectAllArtistArticlesForLanguage({
  required String name,
  required ArtistType type,
  required String language,
  required bool isWebMode,
  required List<QueryResult> initialArticles,
  int startPage = 2,
  int pageSize = 60,
  int maxPages = 50,
  bool fetchRemainingPages = true,
  Future<List<QueryResult>> Function(int page)? fetchPageOverride,
  bool Function(QueryResult)? isExcluded,
  bool Function()? isCancelled,
  void Function(int page, int collectedCount)? onProgress,
}) async {
  final excludeFn = isExcluded ?? Settings.isExcluded;
  final merged = <int, QueryResult>{};

  void mergeFiltered(List<QueryResult> items) {
    final filtered = filterArticlesForBatchDownload(
      items,
      language,
      isExcluded: excludeFn,
    );
    for (final qr in filtered) {
      merged.putIfAbsent(qr.id(), () => qr);
    }
  }

  mergeFiltered(initialArticles);

  if (!fetchRemainingPages) {
    final out = merged.values.toList()..sort((a, b) => b.id().compareTo(a.id()));
    return out;
  }

  Future<List<QueryResult>> fetchPage(int page) async {
    if (fetchPageOverride != null) {
      return await fetchPageOverride(page);
    }
    if (isWebMode) {
      return await HybridLoader.fetchArtistArticlesHybrid(
        name: name,
        type: type.name,
        page: page,
        pageSize: pageSize,
        language: language,
      );
    }
    final token = '${type.name}:${name.replaceAll(' ', '_')}';
    final langToken = language != 'all' ? 'language:$language' : '';
    final sql = translate2query(
      '$token $langToken ${Settings.includeTags.value} ${Settings.serializedExcludeTags}'
          .trim(),
    );
    final offset = (page - 1) * pageSize;
    final qm = await QueryManager.query(
      '$sql ORDER BY Id DESC LIMIT $pageSize OFFSET $offset',
    );
    return qm.results ?? const [];
  }

  var page = initialArticles.isEmpty ? 1 : startPage;
  for (var fetchedPages = 0; fetchedPages < maxPages; fetchedPages++) {
    if (isCancelled?.call() == true) {
      break;
    }
    onProgress?.call(page, merged.length);
    final fetched = await fetchPage(page);
    if (isCancelled?.call() == true) {
      break;
    }
    if (fetched.isEmpty) {
      break;
    }
    final beforeCount = merged.length;
    mergeFiltered(fetched);
    if (merged.length == beforeCount) {
      break;
    }
    page++;
  }

  final out = merged.values.toList()..sort((a, b) => b.id().compareTo(a.id()));
  return out;
}

/// 작가/그룹의 선택된 언어 작품 전체를 확인 후 다운로드 큐에 추가합니다.
Future<void> promptAndQueueArtistBatchDownload({
  required BuildContext context,
  required String name,
  required ArtistType type,
  required String language,
  required bool isWebMode,
  required List<QueryResult> initialArticles,
  bool fetchRemainingPages = true,
  int startPage = 2,
  int pageSize = 60,
}) async {
  if (Platform.isAndroid &&
      !Settings.useInnerStorage.value &&
      !await Permission.manageExternalStorage.isGranted) {
    if (await Permission.manageExternalStorage.request() ==
        PermissionStatus.denied) {
      if (!context.mounted) return;
      await showOkDialog(
        context,
        '파일 권한을 허용하지 않으면 다운로드할 수 없습니다.',
      );
      return;
    }
  }

  final langLabel = artistLanguageLabel(language);
  var articles = filterArticlesForBatchDownload(initialArticles, language);

  if (fetchRemainingPages) {
    if (!context.mounted) return;
    var cancelled = false;
    final statusNotifier = ValueNotifier<String>(
      '$name ($langLabel) 작품 목록 확인 중... (${articles.length}건)',
    );
    var dialogOpen = true;
    final navigator = Navigator.of(context, rootNavigator: true);

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('작품 목록 수집 중'),
        content: Row(
          children: [
            const SizedBox(
              width: 22,
              height: 22,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: ValueListenableBuilder<String>(
                valueListenable: statusNotifier,
                builder: (_, text, _) => Text(text),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              cancelled = true;
              if (dialogOpen && Navigator.of(ctx).canPop()) {
                dialogOpen = false;
                Navigator.of(ctx).pop();
              }
            },
            child: const Text('취소'),
          ),
        ],
      ),
    ).whenComplete(() {
      dialogOpen = false;
      statusNotifier.dispose();
    });

    try {
      articles = await collectAllArtistArticlesForLanguage(
        name: name,
        type: type,
        language: language,
        isWebMode: isWebMode,
        initialArticles: initialArticles,
        startPage: startPage,
        pageSize: pageSize,
        isCancelled: () => cancelled,
        onProgress: (page, count) {
          if (dialogOpen) {
            statusNotifier.value =
                '$name ($langLabel) $page페이지 확인 중... ($count건)';
          }
        },
      );
    } catch (e, st) {
      Logger.error('[ArtistBatchDownload-Collect] E: $e\n$st');
      showToast(
        level: ToastLevel.error,
        message: '작품 목록을 불러오는 중 오류가 발생했습니다.',
      );
      return;
    } finally {
      if (dialogOpen && navigator.canPop()) {
        dialogOpen = false;
        navigator.pop();
      }
    }

    if (cancelled) return;
  }

  if (articles.isEmpty) {
    showToast(
      level: ToastLevel.warning,
      message: '다운로드할 $langLabel 작품이 없습니다.',
    );
    return;
  }

  try {
    final downloadDb = await Download.getInstance();
    final existingItems = await downloadDb.getDownloadItems();
    final existingIds = existingItems.map((e) => e.url().trim()).toSet();
    final split = splitExistingDownloads(articles, existingIds);

    if (!context.mounted) return;
    List<QueryResult> finalResults;

    if (split.duplicates.isEmpty) {
      final proceed = await showYesNoDialog(
        context,
        '$name의 $langLabel 작품 ${articles.length}개를 다운로드 큐에 추가할까요?',
        '일괄 다운로드',
      );
      if (proceed != true) return;
      finalResults = articles;
    } else if (split.fresh.isEmpty) {
      final proceed = await showYesNoDialog(
        context,
        '$name의 $langLabel 작품 ${articles.length}개가 모두 이미 다운로드 목록에 있습니다.\n그래도 다시 추가할까요?',
        '중복 작품 확인',
      );
      if (proceed != true) return;
      finalResults = articles;
    } else {
      final choice = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('중복 작품 확인'),
          content: Text(
            '$name의 $langLabel 작품 ${articles.length}개 중 ${split.duplicates.length}개는 이미 다운로드 목록에 있습니다.\n신규 ${split.fresh.length}개만 다운로드 큐에 추가할까요?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('취소'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, 'all'),
              child: Text('모두 추가 (${articles.length})'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Settings.majorColor.value,
              ),
              onPressed: () => Navigator.pop(ctx, 'new_only'),
              child: Text('신규만 추가 (${split.fresh.length})'),
            ),
          ],
        ),
      );
      if (choice == null) return;
      finalResults = choice == 'new_only' ? split.fresh : articles;
    }

    await DownloadPageManager.appendTasksFromQueryResults(finalResults);
    showToast(
      icon: Icons.download,
      level: ToastLevel.check,
      message: '$name의 $langLabel 작품 ${finalResults.length}개를 다운로드 큐에 추가했습니다.',
    );
  } catch (e, st) {
    Logger.error('[ArtistBatchDownload-Queue] E: $e\n$st');
    showToast(
      level: ToastLevel.error,
      message: '다운로드 큐 추가 중 오류가 발생했습니다.',
    );
  }
}

// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'package:flutter_test/flutter_test.dart';
import 'package:violet/database/query.dart';
import 'package:violet/database/user/bookmark.dart';
import 'package:violet/pages/artist_info/artist_download_helper.dart';

QueryResult _qr(int id, String title, String language, {String tags = ''}) {
  return QueryResult(
    result: {
      'Id': id,
      'Title': title,
      'Language': language,
      'Tags': tags,
    },
  );
}

void main() {
  group('artistLanguageLabel', () {
    test('maps supported language codes to Korean labels', () {
      expect(artistLanguageLabel('all'), '전체');
      expect(artistLanguageLabel('korean'), '한국어');
      expect(artistLanguageLabel('japanese'), '일본어');
      expect(artistLanguageLabel('english'), '영어');
      expect(artistLanguageLabel('chinese'), '중국어');
      expect(artistLanguageLabel('french'), 'french');
    });
  });

  group('filterArticlesForBatchDownload', () {
    final articles = [
      _qr(100, 'KR work 1', 'korean'),
      _qr(105, 'JP work', 'japanese'),
      _qr(102, 'EN work', 'english'),
      _qr(103, 'KR work 2', 'korean'),
      _qr(100, 'KR work 1 dup', 'korean'),
      _qr(104, 'KR excluded', 'korean', tags: '|bad|'),
    ];

    test('filters only selected language, removes excluded and duplicate IDs', () {
      final result = filterArticlesForBatchDownload(
        articles,
        'korean',
        isExcluded: (qr) => qr.id() == 104,
      );

      expect(result.map((e) => e.id()).toList(), [103, 100]);
    });

    test('keeps all languages when language is all', () {
      final result = filterArticlesForBatchDownload(
        articles,
        'all',
        isExcluded: (_) => false,
      );

      expect(result.map((e) => e.id()).toList(), [105, 104, 103, 102, 100]);
    });
  });

  group('splitExistingDownloads', () {
    test('separates new and already-queued articles by string ID', () {
      final articles = [
        _qr(201, 'A', 'korean'),
        _qr(202, 'B', 'korean'),
        _qr(203, 'C', 'korean'),
      ];
      final split = splitExistingDownloads(articles, {'202'});

      expect(split.fresh.map((e) => e.id()).toList(), [201, 203]);
      expect(split.duplicates.map((e) => e.id()).toList(), [202]);
    });
  });

  group('collectAllArtistArticlesForLanguage', () {
    test('collects subsequent pages, filters selected language, stops on empty/no-new', () async {
      final calledPages = <int>[];
      final pageData = <int, List<QueryResult>>{
        2: [
          _qr(90, 'KR p2', 'korean'),
          _qr(89, 'JP p2', 'japanese'),
        ],
        3: [
          _qr(80, 'KR p3', 'korean'),
          _qr(100, 'KR dup', 'korean'),
        ],
        4: [
          _qr(80, 'KR already seen', 'korean'),
        ],
      };

      final collected = await collectAllArtistArticlesForLanguage(
        name: 'sample',
        type: ArtistType.artist,
        language: 'korean',
        isWebMode: true,
        initialArticles: [
          _qr(100, 'KR p1', 'korean'),
          _qr(99, 'EN p1', 'english'),
        ],
        isExcluded: (_) => false,
        fetchPageOverride: (page) async {
          calledPages.add(page);
          return pageData[page] ?? const [];
        },
      );

      expect(calledPages, [2, 3, 4]);
      expect(collected.map((e) => e.id()).toList(), [100, 90, 80]);
    });

    test('stops immediately when cancelled', () async {
      var cancelled = false;
      final calledPages = <int>[];

      final collected = await collectAllArtistArticlesForLanguage(
        name: 'sample_group',
        type: ArtistType.group,
        language: 'japanese',
        isWebMode: true,
        initialArticles: [_qr(10, 'JP p1', 'japanese')],
        isExcluded: (_) => false,
        isCancelled: () => cancelled,
        fetchPageOverride: (page) async {
          calledPages.add(page);
          cancelled = true;
          return [_qr(9, 'JP p2', 'japanese')];
        },
      );

      expect(calledPages, [2]);
      expect(collected.map((e) => e.id()).toList(), [10]);
    });

    test('does not fetch remaining pages when fetchRemainingPages is false', () async {
      var fetched = false;
      final collected = await collectAllArtistArticlesForLanguage(
        name: 'sample',
        type: ArtistType.artist,
        language: 'english',
        isWebMode: false,
        fetchRemainingPages: false,
        initialArticles: [
          _qr(1, 'EN', 'english'),
          _qr(2, 'KR', 'korean'),
        ],
        isExcluded: (_) => false,
        fetchPageOverride: (_) async {
          fetched = true;
          return const [];
        },
      );

      expect(fetched, isFalse);
      expect(collected.map((e) => e.id()).toList(), [1]);
    });
  });
}

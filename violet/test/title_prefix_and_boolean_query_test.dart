import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:violet/component/hitomi/hitomi_nozomi.dart';
import 'package:violet/component/hitomi/hybrid_loader.dart';
import 'package:violet/component/query_boolean_parser.dart';
import 'package:violet/database/query.dart';
import 'package:violet/settings/settings.dart';

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    Settings.prefs = await SharedPreferences.getInstance();
  });

  tearDown(() {
    HitomiNozomi.testFetchAllOverride = null;
    HitomiNozomi.testTitleWordOverride = null;
    HitomiNozomi.clearCaches();
  });

  group('Item 9: title: prefix & nested OR boolean query matching', () {
    final workTagUncensoredAndTagA = QueryResult(result: {
      'Id': 101,
      'Title': 'Normal Title',
      'Tags': '|uncensored|female:태그A|',
      'Language': 'korean',
    });

    final workTitleDecensoredAndTagB = QueryResult(result: {
      'Id': 102,
      'Title': 'My Decensored Doujin',
      'Tags': '|female:취향태그B|',
      'Language': 'korean',
    });

    final workTitleUncensoredAndTagA = QueryResult(result: {
      'Id': 103,
      'Title': 'Special Uncensored Edition',
      'Tags': '|male:태그A|',
      'Language': 'korean',
    });

    final workTagDecensoredOnly = QueryResult(result: {
      'Id': 104,
      'Title': 'Plain Work',
      'Tags': '|female:decensored|female:태그A|',
      'Language': 'korean',
    });

    final workMissingSecondGroup = QueryResult(result: {
      'Id': 105,
      'Title': 'Uncensored Work',
      'Tags': '|female:uncensored|female:other_tag|',
      'Language': 'korean',
    });

    test('matches (tag:uncensored or decensored or uncensored) (태그A or 취향태그B)', () {
      final ast = QueryBooleanParser.parse(
        '(tag:uncensored or decensored or uncensored) (태그A or 취향태그B)',
      );
      expect(ast, isNotNull);

      expect(
        QueryBooleanParser.matchesQueryNode(workTagUncensoredAndTagA, ast!),
        isTrue,
      );
      expect(
        QueryBooleanParser.matchesQueryNode(workTitleDecensoredAndTagB, ast),
        isTrue,
      );
      expect(
        QueryBooleanParser.matchesQueryNode(workTitleUncensoredAndTagA, ast),
        isTrue,
      );
      // Bare word `decensored` also matches tag `female:decensored`
      expect(
        QueryBooleanParser.matchesQueryNode(workTagDecensoredOnly, ast),
        isTrue,
      );
      expect(
        QueryBooleanParser.matchesQueryNode(workMissingSecondGroup, ast),
        isFalse,
      );
    });

    test('matches (tag:uncensored or title:decensored or title:uncensored) (태그A or 취향태그B)', () {
      final ast = QueryBooleanParser.parse(
        '(tag:uncensored or title:decensored or title:uncensored) (태그A or 취향태그B)',
      );
      expect(ast, isNotNull);

      expect(
        QueryBooleanParser.matchesQueryNode(workTagUncensoredAndTagA, ast!),
        isTrue,
      );
      expect(
        QueryBooleanParser.matchesQueryNode(workTitleDecensoredAndTagB, ast),
        isTrue,
      );
      expect(
        QueryBooleanParser.matchesQueryNode(workTitleUncensoredAndTagA, ast),
        isTrue,
      );
      // `title:decensored` must ONLY match title, NOT tag `female:decensored`
      expect(
        QueryBooleanParser.matchesQueryNode(workTagDecensoredOnly, ast),
        isFalse,
      );
      expect(
        QueryBooleanParser.matchesQueryNode(workMissingSecondGroup, ast),
        isFalse,
      );
    });

    test('formatEHentaiQuery strips title: and tag: prefixes cleanly', () {
      expect(
        HybridLoader.formatEHentaiQuery('title:decensored', 'korean'),
        equals('language:korean decensored'),
      );
      expect(
        HybridLoader.formatEHentaiQuery(
          '(tag:uncensored or title:decensored)',
          'all',
        ),
        equals('uncensored or decensored'),
      );
    });

    test('fetchGalleryIdsForQuery evaluates nested OR with title: and bare words', () async {
      HitomiNozomi.testFetchAllOverride = (url) async {
        if (url.contains('uncensored-korean.nozomi') &&
            !url.contains('female:') &&
            !url.contains('male:')) {
          return [300, 200, 100];
        }
        if (url.contains('female:태그A-korean.nozomi')) {
          return [400, 300, 250, 100];
        }
        if (url.contains('female:취향태그B-korean.nozomi')) {
          return [500, 250, 150];
        }
        if (url.contains('index-korean.nozomi')) {
          return [500, 400, 300, 250, 200, 150, 100];
        }
        return [];
      };
      HitomiNozomi.testTitleWordOverride = (term) async {
        if (term == 'decensored') return [500, 250];
        if (term == 'uncensored') return [400];
        return [];
      };

      final idsWithTitlePrefix = await HybridLoader.fetchGalleryIdsForQuery(
        query:
            '(tag:uncensored or title:decensored or title:uncensored) (태그A or 취향태그B)',
        page: 1,
        pageSize: 25,
        targetLang: 'korean',
      );
      // Union of left: {500, 400, 300, 250, 200, 100}
      // Union of right: {500, 400, 300, 250, 150, 100}
      // Intersection: [500, 400, 300, 250, 100]
      expect(idsWithTitlePrefix, equals([500, 400, 300, 250, 100]));

      final idsWithBareWords = await HybridLoader.fetchGalleryIdsForQuery(
        query: '(tag:uncensored or decensored or uncensored) (태그A or 취향태그B)',
        page: 1,
        pageSize: 25,
        targetLang: 'korean',
      );
      expect(idsWithBareWords, equals([500, 400, 300, 250, 100]));
    });
  });

  group('Item 10: SearchSortMode.oldest reverse-order Nozomi fetching', () {
    test('SearchSortMode.oldest has label 업로드 역순', () {
      expect(SearchSortMode.oldest.label, equals('업로드 역순'));
    });

    test('fetchGalleryIds(reverse: true) returns oldest IDs in ascending order', () async {
      HitomiNozomi.testFetchAllOverride = (url) async {
        // Descending order as stored in .nozomi files
        return [500, 400, 300, 200, 100];
      };

      final page1 = await HitomiNozomi.fetchGalleryIds(
        HitomiNozomi.getLanguageIndexUrl('korean'),
        1,
        pageSize: 2,
        reverse: true,
      );
      expect(page1, equals([100, 200]));

      final page2 = await HitomiNozomi.fetchGalleryIds(
        HitomiNozomi.getLanguageIndexUrl('korean'),
        2,
        pageSize: 2,
        reverse: true,
      );
      expect(page2, equals([300, 400]));

      final page3 = await HitomiNozomi.fetchGalleryIds(
        HitomiNozomi.getLanguageIndexUrl('korean'),
        3,
        pageSize: 2,
        reverse: true,
      );
      expect(page3, equals([500]));
    });

    test('fetchGalleryIdsForQuery(reverse: true) returns ascending IDs for boolean query', () async {
      HitomiNozomi.testFetchAllOverride = (url) async {
        if (url.contains('female:sole%20female-korean.nozomi')) {
          return [500, 300, 100];
        }
        if (url.contains('female:big%20breasts-korean.nozomi')) {
          return [500, 400, 300, 200, 100];
        }
        return [];
      };

      final ids = await HybridLoader.fetchGalleryIdsForQuery(
        query: 'female:sole_female female:big_breasts',
        page: 1,
        pageSize: 25,
        targetLang: 'korean',
        reverse: true,
      );
      expect(ids, equals([100, 300, 500]));
    });
  });
}

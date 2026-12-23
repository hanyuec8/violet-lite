import 'package:flutter_test/flutter_test.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';
import 'package:violet/database/query.dart';

void main() {
  test('resolveTranslationDetectionMode restricts manga/doujinshi/unknown to bubbleOnly', () {
    expect(
      resolveTranslationDetectionMode('doujinshi'),
      TranslationDetectionMode.bubbleOnly,
    );
    expect(
      resolveTranslationDetectionMode('manga'),
      TranslationDetectionMode.bubbleOnly,
    );
    expect(
      resolveTranslationDetectionMode('Manga'),
      TranslationDetectionMode.bubbleOnly,
    );
    expect(
      resolveTranslationDetectionMode(null),
      TranslationDetectionMode.bubbleOnly,
    );
    expect(
      resolveTranslationDetectionMode(''),
      TranslationDetectionMode.bubbleOnly,
    );
    expect(
      resolveTranslationDetectionMode('anime'),
      TranslationDetectionMode.bubbleOnly,
    );
  });

  test('resolveTranslationDetectionMode enables text_free for CG classes', () {
    expect(
      resolveTranslationDetectionMode('artistcg'),
      TranslationDetectionMode.includeTextFree,
    );
    expect(
      resolveTranslationDetectionMode('artist_cg'),
      TranslationDetectionMode.includeTextFree,
    );
    expect(
      resolveTranslationDetectionMode('Artist CG'),
      TranslationDetectionMode.includeTextFree,
    );
    expect(
      resolveTranslationDetectionMode('gamecg'),
      TranslationDetectionMode.includeTextFree,
    );
    expect(
      resolveTranslationDetectionMode('game_cg'),
      TranslationDetectionMode.includeTextFree,
    );
    expect(
      resolveTranslationDetectionMode('imageset'),
      TranslationDetectionMode.includeTextFree,
    );
    expect(
      resolveTranslationDetectionMode('Image Set'),
      TranslationDetectionMode.includeTextFree,
    );
  });

  test('QueryResult.articleClass falls back to Type when Class is absent', () {
    final onlineHitomi = QueryResult(result: {'Id': 1, 'Type': 'Artist CG'});
    expect(onlineHitomi.articleClass(), 'Artist CG');
    expect(
      resolveTranslationDetectionMode(onlineHitomi.articleClass()),
      TranslationDetectionMode.includeTextFree,
    );

    final withNaClass = QueryResult(
      result: {'Id': 2, 'Class': 'N/A', 'Type': 'Doujinshi'},
    );
    expect(withNaClass.articleClass(), 'Doujinshi');
    expect(
      resolveTranslationDetectionMode(withNaClass.articleClass()),
      TranslationDetectionMode.bubbleOnly,
    );
  });

  test('buildTranslationPipelineCacheKey separates bubbleOnly and all-text scopes', () {
    final bubbleKey = buildTranslationPipelineCacheKey(
      'ja',
      'violet_1_p0',
      bubbleOnly: true,
    );
    final allKey = buildTranslationPipelineCacheKey(
      'ja',
      'violet_1_p0',
      bubbleOnly: false,
    );
    expect(bubbleKey, isNot(equals(allKey)));
  });
}

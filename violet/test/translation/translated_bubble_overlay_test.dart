import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';
import 'package:violet/pages/viewer/overlay/korean_bubble_line_breaker.dart';
import 'package:violet/pages/viewer/overlay/translated_bubble_overlay.dart';

void main() {
  final sampleReport = LabPageReport(
    bubbles: const [
      LabBubbleResult(
        normalizedRect: Rect.fromLTWH(0.1, 0.1, 0.4, 0.2),
        originalText: 'おはようございます',
        translatedText: '좋은 아침이에요',
        ocrEngine: 'Manga-OCR NAR',
        translatorEngine: 'HY-MT1.5 1.6B (HTP)',
      ),
    ],
    detectedRawBoxes: 1,
    imageWidth: 800,
    imageHeight: 1200,
    timing: const StageTiming(
      preprocessMs: 10,
      detectMs: 20,
      ocrMs: 30,
      translateMs: 40,
    ),
  );

  testWidgets('TranslatedBubbleOverlay renders translated text, toggles original, and ignores pointer events',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 600,
            child: TranslatedBubbleOverlay(
              report: sampleReport,
              showOriginal: false,
            ),
          ),
        ),
      ),
    );

    expect(find.text('좋은 아침이에요'), findsOneWidget);
    expect(find.text('おはようございます'), findsNothing);
    final ignore = tester.widget<IgnorePointer>(
      find.descendant(
        of: find.byType(TranslatedBubbleOverlay),
        matching: find.byType(IgnorePointer),
      ).first,
    );
    expect(ignore.ignoring, isTrue);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 600,
            child: TranslatedBubbleOverlay(
              report: sampleReport,
              showOriginal: true,
            ),
          ),
        ),
      ),
    );

    expect(find.text('おはようございます'), findsOneWidget);
    expect(find.text('좋은 아침이에요'), findsNothing);
  });

  test('KoreanBubbleLineBreaker preserves eojeol, prefers punctuation breaks, and avoids orphans', () {
    double fakeMeasure(String s) => s.length * 10.0;

    final wrapped = KoreanBubbleLineBreaker.breakLines(
      '오늘도 미나를 찾아주셔서 감사합니다! 원하는 만큼 잔뜩 즐겨주세요.',
      maxWidth: 160,
      measureWidth: fakeMeasure,
    );
    final lines = wrapped.split('\n');
    expect(lines.length, greaterThanOrEqualTo(2));
    // 어절이 중간에서 쪼개지지 않았는지 확인
    expect(wrapped.replaceAll('\n', ' '), '오늘도 미나를 찾아주셔서 감사합니다! 원하는 만큼 잔뜩 즐겨주세요.');
    // 문장부호(!) 뒤에서 자연스럽게 끊기는지 확인
    expect(lines.any((l) => l.endsWith('!')), isTrue);

    // 의존명사('수')가 뒷줄로 혼자 떨어지지 않고 결합되는지 확인
    final depWrapped = KoreanBubbleLineBreaker.breakLines(
      '지금 당장 나갈 수 있어',
      maxWidth: 100,
      measureWidth: fakeMeasure,
    );
    for (final line in depWrapped.split('\n')) {
      expect(line.trim(), isNot('수'));
    }
  });

  test('computeExpandedBubbleRect anchors left/right artistcg floatingCg onto original text', () {
    final cgRightRect = computeExpandedBubbleRect(
      normalizedRect: const Rect.fromLTWH(0.86, 0.15, 0.08, 0.35),
      text: '이봐 미나쨩 제대로 접객해줘야지',
      isFloatingCg: true,
      renderW: 400,
      renderH: 600,
      offsetX: 0,
      offsetY: 0,
    );
    // 오른쪽 가장자리 원문 끝점(376px)을 덮으면서 왼쪽으로 확장
    expect(cgRightRect.width, greaterThanOrEqualTo(140));
    expect(cgRightRect.right, greaterThanOrEqualTo(374));
    expect(cgRightRect.right, lessThanOrEqualTo(400));

    final cgLeftRect = computeExpandedBubbleRect(
      normalizedRect: const Rect.fromLTWH(0.03, 0.15, 0.08, 0.35),
      text: '오늘도 찾아주셔서 감사합니다',
      isFloatingCg: true,
      renderW: 400,
      renderH: 600,
      offsetX: 0,
      offsetY: 0,
    );
    // 왼쪽 가장자리 원문 시작점(12px)에 왼쪽 앵커 고정
    expect(cgLeftRect.left, lessThanOrEqualTo(12));
    expect(cgLeftRect.width, greaterThanOrEqualTo(140));

    final bubbleRect = computeExpandedBubbleRect(
      normalizedRect: const Rect.fromLTWH(0.2, 0.2, 0.15, 0.25),
      text: '잠깐 기다려봐요',
      isFloatingCg: false,
      renderW: 400,
      renderH: 600,
      offsetX: 0,
      offsetY: 0,
    );
    // 일반 말풍선은 과도하게 돌출되지 않고 소폭만 확장됨
    expect(bubbleRect.width, greaterThan(60));
    expect(bubbleRect.width, lessThanOrEqualTo(76));
  });

  testWidgets('TranslatedBubbleOverlay renders expanded floatingCg vertical text cleanly',
      (tester) async {
    const cgReport = LabPageReport(
      bubbles: [
        LabBubbleResult(
          normalizedRect: Rect.fromLTWH(0.86, 0.15, 0.08, 0.38),
          originalText: 'ほらミナちゃ〜ん ちゃんと接客してくれないと',
          translatedText: '이봐 미나쨩 제대로 접객해줘야지',
          ocrEngine: 'Manga-OCR NAR',
          translatorEngine: 'Qwen3 0.47B',
          visualStyle: BubbleVisualStyle.floatingCg,
        ),
      ],
      detectedRawBoxes: 1,
      imageWidth: 800,
      imageHeight: 1200,
      timing: StageTiming(
        preprocessMs: 1,
        detectMs: 1,
        ocrMs: 1,
        translateMs: 1,
      ),
    );

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 600,
            child: TranslatedBubbleOverlay(
              report: cgReport,
              showOriginal: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(Text), findsOneWidget);
    final textWidget = tester.widget<Text>(find.byType(Text));
    expect(textWidget.data!.replaceAll('\n', ' '), '이봐 미나쨩 제대로 접객해줘야지');
    expect(textWidget.textAlign, TextAlign.right);
    // 텍스트 크기가 원문 대비 과도하게 커지지 않는지 확인
    expect(textWidget.style!.fontSize, lessThanOrEqualTo(14.5));
  });

  test('KoreanBubbleLineBreaker & computeExpandedBubbleRect preserve narrow bubble single eojeol without splitting', () {
    double fakeMeasure(String s) => s.runes.length * 9.0;

    final narrowBroken = KoreanBubbleLineBreaker.breakLines(
      '어이! 거기까지는…',
      maxWidth: 50,
      measureWidth: fakeMeasure,
    );
    expect(narrowBroken, '어이!\n거기까지는…');

    final expandedRect = computeExpandedBubbleRect(
      normalizedRect: const Rect.fromLTWH(0.05, 0.30, 0.07, 0.25), // 28px wide at 400px
      text: '어이! 거기까지는…',
      isFloatingCg: false,
      renderW: 400,
      renderH: 600,
      offsetX: 0,
      offsetY: 0,
    );
    expect(expandedRect.width, greaterThan(28.0 + 14.0));
  });
}

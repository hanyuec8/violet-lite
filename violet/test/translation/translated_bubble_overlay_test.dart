import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';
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
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/pages/settings/translation_model_manager_sheet.dart';

void main() {
  testWidgets('TranslationModelManagerSheetBody renders diagnostics, LLM/OCR cards, and backend chips',
      (tester) async {
    final cap = DeviceCapabilityDetector.evaluate(
      const LlamaDeviceProbeInfo(
        socModel: 'SM8750',
        totalRamMb: 11264,
        supportsHtp: true,
        supportsVulkan: true,
        recommendedTier: 'tier1',
        availableBackends: ['htp', 'vulkan', 'cpu'],
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialCapabilityForTest: cap,
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('온디바이스 번역 모델 관리'), findsOneWidget);
    expect(find.textContaining('SM8750'), findsOneWidget);
    expect(find.text('HY-MT1.5 1.6B (통합 번역)'), findsOneWidget);
    expect(find.text('Qwen3 0.47B (일본어 고속 경량)'), findsOneWidget);
    expect(find.text('YOLO 말풍선 검출기 (필수)'), findsOneWidget);
    expect(find.text('자동 (권장)'), findsOneWidget);
    expect(find.text('NPU (HTP)'), findsOneWidget);
  });
}

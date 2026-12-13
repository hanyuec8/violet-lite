import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/translation_bundle_installer.dart';
import 'package:violet/pages/settings/groups/translation_group.dart';
import 'package:violet/pages/settings/translation_model_manager_sheet.dart';

DeviceCapabilityReport _flagshipCap() => DeviceCapabilityDetector.evaluate(
      const LlamaDeviceProbeInfo(
        socModel: 'SM8750',
        totalRamMb: 11264,
        supportsHtp: true,
        supportsVulkan: true,
        recommendedTier: 'tier1',
        availableBackends: ['htp', 'vulkan', 'cpu'],
      ),
    );

DeviceCapabilityReport _lowRamCap() => DeviceCapabilityDetector.evaluate(
      const LlamaDeviceProbeInfo(
        socModel: 'Exynos',
        totalRamMb: 5120,
        supportsHtp: false,
        supportsVulkan: true,
        recommendedTier: 'tier2',
        availableBackends: ['vulkan', 'cpu'],
      ),
    );

void main() {
  testWidgets(
      'First-entry onboarding renders device recommendation, speed/quality delta, and HY-MT1.5 EN/ZH notice',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialCapabilityForTest: _flagshipCap(),
            initialInstalledStateForTest: const TranslationInstalledSnapshot(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('온디바이스 번역 모델 관리'), findsOneWidget);
    expect(find.text('내 기기 맞춤 추천'), findsOneWidget);
    expect(find.text('SM8750'), findsOneWidget);
    expect(find.textContaining('추천 구성으로 바로 시작하기'), findsOneWidget);
    expect(find.textContaining('출력 토큰 차이'), findsOneWidget);
    expect(find.textContaining('번역 성능 차이'), findsOneWidget);
    expect(find.textContaining('chrF++ 36.45'), findsOneWidget);

    // Scroll down to verify additional OCR banner and cards
    await tester.scrollUntilVisible(
      find.textContaining('영어·중국어 번역은 HY-MT1.5 1.6B 모델에서만 지원됩니다'),
      250,
    );
    expect(
      find.textContaining('영어·중국어 번역은 HY-MT1.5 1.6B 모델에서만 지원됩니다'),
      findsOneWidget,
    );
    expect(find.text('HY-MT1.5 필요'), findsNWidgets(2));
  });

  testWidgets('Low-RAM device recommends Qwen3 0.47B and shows disk warning when space is low',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialCapabilityForTest: _lowRamCap(),
            initialInstalledStateForTest: const TranslationInstalledSnapshot(),
            initialDiskSpaceForTest: const DiskSpaceStatus(
              requiredBytes: 1900000000,
              availableBytes: 500000000,
              hasEnoughSpace: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Qwen3 0.47B (일본어 고속 경량) 추천'), findsOneWidget);
    expect(find.textContaining('여유 저장 공간 부족'), findsOneWidget);
  });

  testWidgets('Tapping EN OCR install without HY-MT1.5 opens dependency guardrail dialog',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialCapabilityForTest: _flagshipCap(),
            initialInstalledStateForTest: const TranslationInstalledSnapshot(
              det: true,
              jaOcr: true,
              tier2: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final enOcrCard = find.ancestor(
      of: find.text('영어 OCR (PP-OCRv5 EN)'),
      matching: find.byType(Card),
    );
    await tester.scrollUntilVisible(enOcrCard, 250);
    await tester.tap(
      find.descendant(of: enOcrCard, matching: find.text('설치')),
    );
    await tester.pumpAndSettle();

    expect(find.text('영어 번역은 HY-MT1.5 필요'), findsOneWidget);
    expect(find.text('HY-MT1.5 + 영어 OCR 함께 설치'), findsOneWidget);
    expect(find.text('OCR만 설치'), findsOneWidget);
  });

  testWidgets('Deleting HY-MT1.5 while EN OCR is installed shows warning dialog',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialCapabilityForTest: _flagshipCap(),
            initialInstalledStateForTest: const TranslationInstalledSnapshot(
              det: true,
              jaOcr: true,
              enOcr: true,
              tier1: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final tier1Card = find.ancestor(
      of: find.text('HY-MT1.5 1.6B (통합 고품질)'),
      matching: find.byType(Card),
    );
    final deleteBtn = find.descendant(of: tier1Card, matching: find.text('삭제'));
    await tester.scrollUntilVisible(deleteBtn, 250);
    await tester.ensureVisible(deleteBtn);
    await tester.pumpAndSettle();
    await tester.tap(deleteBtn);
    await tester.pumpAndSettle();

    expect(find.text('HY-MT1.5 1.6B 삭제 확인'), findsOneWidget);
    expect(find.textContaining('영어·중국어 번역이 중단됩니다'), findsOneWidget);
  });

  testWidgets('Completing first-time bundle install shows telemetry opt-in step with reversibility notice',
      (tester) async {
    bool? telemetrySelection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialCapabilityForTest: _flagshipCap(),
            initialInstalledStateForTest: const TranslationInstalledSnapshot(),
            initialTelemetryEnabledForTest: false,
            onTelemetryToggleForTest: (enabled) async {
              telemetrySelection = enabled;
            },
            bundleStepsBuilderForTest: (
              tier, {
              bool includeEnOcr = false,
              bool includeZhOcr = false,
            }) =>
                [
              BundleStep(
                id: BundleComponentId.yoloDetector,
                label: 'YOLO 말풍선 검출기',
                estimatedBytes: 100,
                isInstalled: () async => false,
                download: (r) async => r(1.0, '완료'),
              ),
              BundleStep(
                id: BundleComponentId.jaOcr,
                label: '일본어 OCR',
                estimatedBytes: 100,
                isInstalled: () async => false,
                download: (r) async => r(1.0, '완료'),
              ),
              BundleStep(
                id: BundleComponentId.llamaTier1,
                label: 'HY-MT1.5 1.6B 번역 모델',
                estimatedBytes: 100,
                isInstalled: () async => false,
                download: (r) async => r(1.0, '완료'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('추천 구성으로 바로 시작하기'));
    await tester.pumpAndSettle();

    expect(
      find.text('설치 완료! 번역 품질 개선에 함께해 주시겠어요?'),
      findsOneWidget,
    );
    expect(
      find.textContaining('언제든지 참여하거나 해제할 수 있습니다'),
      findsOneWidget,
    );

    await tester.tap(find.text('참여하기'));
    await tester.pumpAndSettle();

    expect(telemetrySelection, isTrue);
    expect(find.text('품질 개선 참여 중'), findsOneWidget);
  });

  testWidgets('Installed dashboard shows live benchmark action and collapsible advanced backend chips',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialCapabilityForTest: _flagshipCap(),
            initialInstalledStateForTest: const TranslationInstalledSnapshot(
              det: true,
              jaOcr: true,
              tier1: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('내 기기 속도 측정'), findsOneWidget);
    expect(find.text('일본어 ✓'), findsOneWidget);

    final advancedHeader = find.text('고급 설정 (추론 가속기 · 개별 파일 관리)');
    await tester.scrollUntilVisible(advancedHeader, 250);
    await tester.tap(advancedHeader);
    await tester.pumpAndSettle();

    expect(find.text('자동 (권장)'), findsOneWidget);
    expect(find.text('NPU (HTP)'), findsOneWidget);
  });

  test('buildTranslationModelSummaryLabel reflects installed models and HY-MT1.5 dependency', () {
    expect(
      buildTranslationModelSummaryLabel(
        tier1: false,
        tier2: false,
        det: false,
        jaOcr: false,
        enOcr: false,
        zhOcr: false,
      ),
      '미설치 · 탭하여 내 기기 맞춤 모델 추천 받기',
    );
    expect(
      buildTranslationModelSummaryLabel(
        tier1: true,
        tier2: false,
        det: true,
        jaOcr: true,
        enOcr: true,
        zhOcr: false,
      ),
      'HY-MT1.5 1.6B · 일본어 · 영어 번역 준비됨',
    );
    expect(
      buildTranslationModelSummaryLabel(
        tier1: false,
        tier2: true,
        det: true,
        jaOcr: true,
        enOcr: false,
        zhOcr: false,
      ),
      'Qwen3 0.47B · 일본어 고속 번역 준비됨',
    );
    expect(
      buildTranslationModelSummaryLabel(
        tier1: false,
        tier2: true,
        det: true,
        jaOcr: true,
        enOcr: true,
        zhOcr: false,
      ),
      'Qwen3 0.47B · 일본어 준비됨 (영/중 번역은 HY-MT1.5 필요)',
    );
  });
}

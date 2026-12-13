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
      'First-entry onboarding shows concise recommendation, token speed/quality delta, and HY-MT EN/ZH notice',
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
    expect(find.textContaining('고품질 번역 (HY-MT)을 추천해요'), findsOneWidget);
    expect(find.textContaining('추천 모델로 바로 시작하기'), findsOneWidget);
    expect(find.textContaining('번역 품질 약 +10%'), findsOneWidget);
    expect(find.textContaining('토큰/초 (약 2.0배 빠름)'), findsOneWidget);
    expect(
      find.text('설치 시 말풍선 인식과 일본어 읽기가 자동으로 함께 설치돼요.'),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      find.text('영어·중국어 번역은 고품질 번역 (HY-MT)에서만 지원돼요.'),
      200,
    );
    expect(
      find.text('영어·중국어 번역은 고품질 번역 (HY-MT)에서만 지원돼요.'),
      findsOneWidget,
    );
    expect(find.text('HY-MT 필요'), findsNWidgets(2));
  });

  testWidgets('Low-RAM device recommends Qwen3 and displays concise disk warning when low',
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

    expect(find.textContaining('빠른 번역 (Qwen3)을 추천해요'), findsOneWidget);
    expect(find.textContaining('저장 공간이 부족해요'), findsOneWidget);
  });

  testWidgets('Tapping EN OCR install without HY-MT opens dependency guardrail dialog',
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

    final enRow = find.ancestor(
      of: find.text('영어 OCR (7.5 MB)'),
      matching: find.byType(Row),
    );
    final installBtn = find.descendant(of: enRow, matching: find.text('설치')).first;
    await tester.scrollUntilVisible(installBtn, 200);
    await tester.ensureVisible(installBtn);
    await tester.pumpAndSettle();
    await tester.tap(installBtn);
    await tester.pumpAndSettle();

    expect(find.text('영어 번역은 HY-MT가 필요해요'), findsOneWidget);
    expect(find.text('HY-MT + 영어 함께 설치'), findsOneWidget);
    expect(find.text('OCR만 설치'), findsOneWidget);
  });

  testWidgets('Deleting HY-MT while EN OCR is installed shows warning dialog',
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
      of: find.text('고품질 번역 (HY-MT)'),
      matching: find.byType(Card),
    );
    final deleteBtn = find.descendant(of: tier1Card, matching: find.text('삭제'));
    await tester.scrollUntilVisible(deleteBtn, 200);
    await tester.ensureVisible(deleteBtn);
    await tester.pumpAndSettle();
    await tester.tap(deleteBtn);
    await tester.pumpAndSettle();

    expect(find.text('고품질 번역 (HY-MT) 삭제'), findsOneWidget);
    expect(find.textContaining('영어·중국어 번역이 중단됩니다'), findsOneWidget);
  });

  testWidgets(
      'Completing first-time bundle install shows telemetry opt-in step with reversibility notice',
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
                label: '말풍선 인식',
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
                label: '고품질 번역 (HY-MT)',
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

    await tester.tap(find.textContaining('추천 모델로 바로 시작하기'));
    await tester.pumpAndSettle();

    expect(
      find.text('설치 완료! 번역 품질 개선에 함께해 주시겠어요?'),
      findsOneWidget,
    );
    expect(
      find.textContaining('언제든지 참여하거나 해제할 수 있어요'),
      findsOneWidget,
    );

    await tester.tap(find.text('참여하기'));
    await tester.pumpAndSettle();

    expect(telemetrySelection, isTrue);
  });

  testWidgets('Collapsible advanced settings reveals detailed comparison and backend chips',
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

    expect(find.text('사용 중: 고품질 번역 (HY-MT)'), findsOneWidget);
    expect(find.text('일본어 번역 가능'), findsOneWidget);

    final advancedHeader = find.text('고급 설정 및 상세 비교');
    await tester.scrollUntilVisible(advancedHeader, 200);
    await tester.tap(advancedHeader);
    await tester.pumpAndSettle();

    expect(find.text('모델 속도 · 번역 품질 비교'), findsOneWidget);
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
  });
}

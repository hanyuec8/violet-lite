import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/translation_bundle_installer.dart';
import 'package:violet/pages/settings/groups/translation_group.dart';
import 'package:violet/pages/settings/translation_model_manager_sheet.dart';

void main() {
  testWidgets(
      'First-entry onboarding shows single Qwen3 model card and one-tap install CTA',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialInstalledStateForTest: TranslationInstalledSnapshot(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('온디바이스 번역 모델 관리'), findsOneWidget);
    expect(find.text('일본어 만화 오프라인 번역'), findsOneWidget);
    expect(find.textContaining('플래그십 NPU 기준 페이지당 약 1.2초'), findsOneWidget);
    expect(find.textContaining('번역 모델 설치하고 시작하기'), findsOneWidget);
    expect(find.text('Qwen3 0.47B (32K · v3-dpo Q4_0)'), findsOneWidget);
    expect(find.text('추가 언어 읽기 (선택)'), findsNothing);
    expect(find.text('고급 설정 및 상세 비교'), findsNothing);
  });

  testWidgets('Auto-translate notice dialog shows performance and caution bullets',
      (tester) async {
    bool? confirmed;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  confirmed = await showAutoTranslateNoticeDialog(ctx);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('온디바이스 자동번역 안내'), findsOneWidget);
    expect(find.textContaining('플래그십 NPU 기준 페이지당 약 1.2초'), findsOneWidget);
    expect(find.text('확인 후 모델 설치'), findsOneWidget);

    await tester.tap(find.text('확인 후 모델 설치'));
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);
  });

  testWidgets('Displays concise disk warning when free space is low',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialInstalledStateForTest: TranslationInstalledSnapshot(),
            initialDiskSpaceForTest: DiskSpaceStatus(
              requiredBytes: 650000000,
              availableBytes: 200000000,
              hasEnoughSpace: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('저장 공간이 부족해요'), findsOneWidget);
  });

  testWidgets('Installed state shows ready status and delete action without advanced panel',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialInstalledStateForTest: TranslationInstalledSnapshot(
              det: true,
              jaOcr: true,
              tier2: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('일본어 번역 준비 완료'), findsOneWidget);
    expect(find.text('설치됨'), findsOneWidget);
    expect(find.text('삭제'), findsOneWidget);
    expect(find.text('고급 설정 및 상세 비교'), findsNothing);
  });

  testWidgets(
      'Completing first-time bundle install shows telemetry opt-in step with reversibility notice',
      (tester) async {
    bool? telemetrySelection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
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
                id: BundleComponentId.llamaTier2,
                label: 'Qwen3 0.47B',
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

    await tester.tap(find.textContaining('번역 모델 설치하고 시작하기'));
    await tester.pumpAndSettle();

    expect(find.text('번역 품질 개선 참여 (익명)'), findsOneWidget);
    expect(find.text('전송되는 정보'), findsOneWidget);
    expect(find.text('수집하지 않는 정보'), findsOneWidget);
    expect(find.text('언제든 변경 가능'), findsOneWidget);
    expect(find.text('건너뛰기'), findsOneWidget);

    await tester.tap(find.text('참여하기'));
    await tester.pumpAndSettle();

    expect(telemetrySelection, isTrue);
    expect(find.text('번역 품질 개선 참여 (익명)'), findsNothing);
  });

  test('buildTranslationModelSummaryLabel reflects Qwen3 single-model state', () {
    expect(
      buildTranslationModelSummaryLabel(
        tier2: false,
        det: false,
        jaOcr: false,
      ),
      '미설치 · 탭하여 일본어 번역 모델 설치',
    );
    expect(
      buildTranslationModelSummaryLabel(
        tier2: true,
        det: true,
        jaOcr: true,
      ),
      'Qwen3 0.47B · 일본어 고속 번역 준비됨',
    );
  });

  test('shouldShowTranslationModelManager hides entry for first-time off state', () {
    expect(
      shouldShowTranslationModelManager(
        autoTranslateEnabled: false,
        hasInstalledModels: false,
      ),
      isFalse,
    );
    expect(
      shouldShowTranslationModelManager(
        autoTranslateEnabled: true,
        hasInstalledModels: false,
      ),
      isTrue,
    );
    expect(
      shouldShowTranslationModelManager(
        autoTranslateEnabled: false,
        hasInstalledModels: true,
      ),
      isTrue,
    );
  });

  testWidgets('autoStartInstall starts bundle install immediately on sheet open',
      (tester) async {
    bool? telemetrySelection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            autoStartInstall: true,
            initialInstalledStateForTest: const TranslationInstalledSnapshot(),
            initialTelemetryEnabledForTest: false,
            onTelemetryToggleForTest: (enabled) async {
              telemetrySelection = enabled;
            },
            bundleStepsBuilderForTest: (_, {bool includeEnOcr = false, bool includeZhOcr = false}) => [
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
                id: BundleComponentId.llamaTier2,
                label: 'Qwen3 0.47B',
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

    expect(find.text('번역 품질 개선 참여 (익명)'), findsOneWidget);
    await tester.tap(find.text('참여하기'));
    await tester.pumpAndSettle();
    expect(telemetrySelection, isTrue);
  });
}

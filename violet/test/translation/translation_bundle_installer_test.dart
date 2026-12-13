import 'package:flutter_test/flutter_test.dart';
import 'package:violet/component/translation/translation_bundle_installer.dart';

void main() {
  test('installSteps runs YOLO -> JA OCR -> LLM in order and skips already-installed steps', () async {
    final executed = <BundleComponentId>[];
    final progressEvents = <BundleInstallProgress>[];
    const installer = TranslationBundleInstaller();

    await installer.installSteps(
      steps: [
        BundleStep(
          id: BundleComponentId.yoloDetector,
          label: '말풍선 검출기',
          estimatedBytes: 11639194,
          isInstalled: () async => true,
          download: (_) async => executed.add(BundleComponentId.yoloDetector),
        ),
        BundleStep(
          id: BundleComponentId.jaOcr,
          label: '일본어 OCR',
          estimatedBytes: 31457280,
          isInstalled: () async => false,
          download: (r) async {
            r(0.5, '다운로드 중');
            r(1.0, '완료');
            executed.add(BundleComponentId.jaOcr);
          },
        ),
        BundleStep(
          id: BundleComponentId.llamaTier1,
          label: 'HY-MT1.5 1.6B',
          estimatedBytes: 953261792,
          isInstalled: () async => false,
          download: (r) async {
            r(1.0, '완료');
            executed.add(BundleComponentId.llamaTier1);
          },
        ),
      ],
      onProgress: progressEvents.add,
    );

    expect(executed, [BundleComponentId.jaOcr, BundleComponentId.llamaTier1]);
    expect(progressEvents.last.overallProgress, closeTo(1.0, 0.001));
    expect(progressEvents.last.totalSteps, 2);
  });

  test('installSteps preserves completed components when a later step fails', () async {
    const installer = TranslationBundleInstaller();
    await expectLater(
      () => installer.installSteps(
        steps: [
          BundleStep(
            id: BundleComponentId.yoloDetector,
            label: '말풍선 검출기',
            estimatedBytes: 100,
            isInstalled: () async => false,
            download: (r) async => r(1.0, '완료'),
          ),
          BundleStep(
            id: BundleComponentId.llamaTier1,
            label: 'HY-MT1.5 1.6B',
            estimatedBytes: 900,
            isInstalled: () async => false,
            download: (_) async => throw Exception('network timeout'),
          ),
        ],
        onProgress: (_) {},
      ),
      throwsA(
        isA<BundleInstallException>()
            .having((e) => e.failedComponent, 'failedComponent', BundleComponentId.llamaTier1)
            .having((e) => e.completedComponents, 'completedComponents', [BundleComponentId.yoloDetector]),
      ),
    );
  });
}

// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'package:violet/component/translation/comic_detector_engine.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/manga_ocr_nar_engine.dart';
import 'package:violet/component/translation/ppocr_v5_engine.dart';
import 'package:violet/component/translation/translation_model_catalog.dart';

enum BundleComponentId {
  yoloDetector,
  jaOcr,
  enOcr,
  zhOcr,
  llamaTier1,
  llamaTier2,
}

typedef BundleStepProgressCallback = void Function(double progress, String message);

class BundleStep {
  final BundleComponentId id;
  final String label;
  final int estimatedBytes;
  final Future<bool> Function() isInstalled;
  final Future<void> Function(BundleStepProgressCallback report) download;

  const BundleStep({
    required this.id,
    required this.label,
    required this.estimatedBytes,
    required this.isInstalled,
    required this.download,
  });
}

class BundleInstallProgress {
  final double overallProgress;
  final int currentStepIndex;
  final int totalSteps;
  final BundleComponentId currentComponent;
  final String stepLabel;
  final String detailMessage;
  final List<BundleComponentId> completedComponents;

  const BundleInstallProgress({
    required this.overallProgress,
    required this.currentStepIndex,
    required this.totalSteps,
    required this.currentComponent,
    required this.stepLabel,
    required this.detailMessage,
    required this.completedComponents,
  });
}

class BundleInstallException implements Exception {
  final BundleComponentId failedComponent;
  final String failedLabel;
  final List<BundleComponentId> completedComponents;
  final Object cause;

  const BundleInstallException({
    required this.failedComponent,
    required this.failedLabel,
    required this.completedComponents,
    required this.cause,
  });

  @override
  String toString() => '$failedLabel 설치 실패: $cause';
}

class TranslationBundleInstaller {
  const TranslationBundleInstaller();

  Future<void> installSteps({
    required List<BundleStep> steps,
    required void Function(BundleInstallProgress progress) onProgress,
  }) async {
    final pending = <BundleStep>[];
    for (final step in steps) {
      if (!await step.isInstalled()) {
        pending.add(step);
      }
    }

    if (pending.isEmpty) {
      if (steps.isNotEmpty) {
        onProgress(
          BundleInstallProgress(
            overallProgress: 1.0,
            currentStepIndex: 1,
            totalSteps: 1,
            currentComponent: steps.last.id,
            stepLabel: steps.last.label,
            detailMessage: '이미 모든 구성 요소가 설치되어 있습니다',
            completedComponents: const [],
          ),
        );
      }
      return;
    }

    final totalBytes = pending.fold<int>(
      0,
      (acc, s) => acc + (s.estimatedBytes > 0 ? s.estimatedBytes : 1),
    );
    var completedBytes = 0;
    final completedIds = <BundleComponentId>[];
    final stopwatch = Stopwatch()..start();

    String formatOverall(int receivedBytes) {
      final elapsedSec = stopwatch.elapsedMilliseconds / 1000.0;
      final bytesPerSec = elapsedSec > 0.05 ? receivedBytes / elapsedSec : 0.0;
      return TranslationModelCatalog.formatDownloadProgress(
        receivedBytes: receivedBytes,
        totalBytes: totalBytes,
        bytesPerSec: bytesPerSec,
      );
    }

    for (var i = 0; i < pending.length; i++) {
      final step = pending[i];
      final stepWeight = step.estimatedBytes > 0 ? step.estimatedBytes : 1;

      onProgress(
        BundleInstallProgress(
          overallProgress: (completedBytes / totalBytes).clamp(0.0, 1.0),
          currentStepIndex: i + 1,
          totalSteps: pending.length,
          currentComponent: step.id,
          stepLabel: step.label,
          detailMessage: formatOverall(completedBytes),
          completedComponents: List<BundleComponentId>.unmodifiable(completedIds),
        ),
      );

      try {
        await step.download((p, msg) {
          final clamped = p.clamp(0.0, 1.0);
          final currentBytes =
              (completedBytes + (stepWeight * clamped).round()).clamp(0, totalBytes);
          final overall = (currentBytes / totalBytes).clamp(0.0, 1.0);
          final detail = (clamped >= 1.0 && msg.contains('마무리'))
              ? msg
              : formatOverall(currentBytes);
          onProgress(
            BundleInstallProgress(
              overallProgress: overall,
              currentStepIndex: i + 1,
              totalSteps: pending.length,
              currentComponent: step.id,
              stepLabel: step.label,
              detailMessage: detail,
              completedComponents:
                  List<BundleComponentId>.unmodifiable(completedIds),
            ),
          );
        });
      } catch (e) {
        throw BundleInstallException(
          failedComponent: step.id,
          failedLabel: step.label,
          completedComponents: List<BundleComponentId>.unmodifiable(completedIds),
          cause: e,
        );
      }

      completedBytes += stepWeight;
      completedIds.add(step.id);
      onProgress(
        BundleInstallProgress(
          overallProgress: (completedBytes / totalBytes).clamp(0.0, 1.0),
          currentStepIndex: i + 1,
          totalSteps: pending.length,
          currentComponent: step.id,
          stepLabel: step.label,
          detailMessage: i == pending.length - 1
              ? '설치 완료'
              : formatOverall(completedBytes),
          completedComponents: List<BundleComponentId>.unmodifiable(completedIds),
        ),
      );
    }
  }

  static List<BundleStep> buildDefaultBundleSteps(
    LlamaTier tier, {
    bool includeEnOcr = false,
    bool includeZhOcr = false,
  }) {
    final llmSpec = LlamaCatalogSpec.forTier(tier);
    final llmId = tier == LlamaTier.tier1
        ? BundleComponentId.llamaTier1
        : BundleComponentId.llamaTier2;
    final llmLabel =
        tier == LlamaTier.tier1 ? 'HY-MT1.5 1.6B 번역 모델' : 'Qwen3 0.47B 번역 모델';

    return [
      BundleStep(
        id: BundleComponentId.yoloDetector,
        label: 'YOLO 말풍선 검출기',
        estimatedBytes: TranslationModelCatalog.detectorSizeBytes,
        isInstalled: () => ComicDetectorEngine.instance.isInstalled(),
        download: (report) => ComicDetectorEngine.instance.downloadModel(
          onProgress: (p) => report(p / 100.0, '다운로드 중 $p%'),
        ),
      ),
      BundleStep(
        id: BundleComponentId.jaOcr,
        label: '일본어 OCR',
        estimatedBytes: TranslationModelCatalog.jaOcrSizeBytes,
        isInstalled: () => MangaOcrNarEngine.instance.isInstalled(),
        download: (report) => MangaOcrNarEngine.instance.downloadModel(
          onProgress: (p, msg) => report(p / 100.0, '$msg ($p%)'),
        ),
      ),
      if (includeEnOcr)
        BundleStep(
          id: BundleComponentId.enOcr,
          label: '영어 OCR',
          estimatedBytes: TranslationModelCatalog.enOcrSizeBytes,
          isInstalled: () => PpOcrV5Engine.instance.isInstalled(PpOcrSpec.en),
          download: (report) => PpOcrV5Engine.instance.downloadModel(
            PpOcrSpec.en,
            onProgress: (p) => report(p / 100.0, '다운로드 중 $p%'),
          ),
        ),
      if (includeZhOcr)
        BundleStep(
          id: BundleComponentId.zhOcr,
          label: '중국어 OCR',
          estimatedBytes: TranslationModelCatalog.zhOcrSizeBytes,
          isInstalled: () => PpOcrV5Engine.instance.isInstalled(PpOcrSpec.zh),
          download: (report) => PpOcrV5Engine.instance.downloadModel(
            PpOcrSpec.zh,
            onProgress: (p) => report(p / 100.0, '다운로드 중 $p%'),
          ),
        ),
      BundleStep(
        id: llmId,
        label: llmLabel,
        estimatedBytes: llmSpec.estimatedSizeBytes,
        isInstalled: () => LlamaJaKoEngine.instance.isTierInstalled(tier),
        download: (report) => LlamaJaKoEngine.instance.downloadFromManifestUrl(
          manifestUrl: llmSpec.defaultManifestUrl!,
          fallbackManifestUrl: llmSpec.fallbackManifestUrl,
          onProgress: (p) => report(p.percent / 100.0, p.message),
        ),
      ),
    ];
  }
}

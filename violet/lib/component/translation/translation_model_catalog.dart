// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'package:violet/component/translation/llama_jako_engine.dart';

class ModelBenchmarkProfile {
  final LlamaTier tier;
  final String displayName;
  final String shortTag;
  final int sizeBytes;
  final List<String> supportedLanguages;
  final double chrfPp;
  final Map<DeviceTierClass, double> avgOutputTokPerSecByClass;
  final Map<DeviceTierClass, double> avgPageSecByClass;
  final String qualityNote;
  final String speedNote;

  const ModelBenchmarkProfile({
    required this.tier,
    required this.displayName,
    required this.shortTag,
    required this.sizeBytes,
    required this.supportedLanguages,
    required this.chrfPp,
    required this.avgOutputTokPerSecByClass,
    required this.avgPageSecByClass,
    required this.qualityNote,
    required this.speedNote,
  });

  double avgOutputTokPerSec(DeviceTierClass deviceClass) =>
      avgOutputTokPerSecByClass[deviceClass] ??
      avgOutputTokPerSecByClass[DeviceTierClass.standardCpu]!;

  double avgPageSec(DeviceTierClass deviceClass) =>
      avgPageSecByClass[deviceClass] ??
      avgPageSecByClass[DeviceTierClass.standardCpu]!;
}

class ModelComparisonDelta {
  final DeviceTierClass deviceClass;
  final LlamaTier fasterTier;
  final double hymtOutputTokPerSec;
  final double qwenOutputTokPerSec;
  final double outputTokPerSecDiff;
  final double speedRatio;
  final double chrfPpDiff;
  final String speedSummary;
  final String qualitySummary;

  const ModelComparisonDelta({
    required this.deviceClass,
    required this.fasterTier,
    required this.hymtOutputTokPerSec,
    required this.qwenOutputTokPerSec,
    required this.outputTokPerSecDiff,
    required this.speedRatio,
    required this.chrfPpDiff,
    required this.speedSummary,
    required this.qualitySummary,
  });
}

class SampleTranslationPair {
  final String sourceJa;
  final String hymtKo;
  final String qwenKo;
  final String highlightNote;

  const SampleTranslationPair({
    required this.sourceJa,
    required this.hymtKo,
    required this.qwenKo,
    required this.highlightNote,
  });
}

class ModelRecommendation {
  final DeviceCapabilityReport? capability;
  final DeviceTierClass deviceClass;
  final LlamaTier recommendedTier;
  final LlamaBackend recommendedBackend;
  final String headline;
  final String rationale;
  final int bundleTotalBytes;
  final bool isFallbackProbe;

  const ModelRecommendation({
    required this.capability,
    required this.deviceClass,
    required this.recommendedTier,
    required this.recommendedBackend,
    required this.headline,
    required this.rationale,
    required this.bundleTotalBytes,
    required this.isFallbackProbe,
  });
}

class TranslationModelCatalog {
  TranslationModelCatalog._();

  /// ogkalu/comic-text-and-bubble-detector INT8 (~11.1 MB)
  static const int detectorSizeBytes = 11639194;

  /// muscgab/manga-ocr-nar-small-distil INT8 (~30 MB)
  static const int jaOcrSizeBytes = 31457280;

  /// PP-OCRv5 English ONNX (~7.5 MB)
  static const int enOcrSizeBytes = 7864320;

  /// PP-OCRv5 Mobile ZH ONNX (~15.9 MB)
  static const int zhOcrSizeBytes = 16672358;

  static final ModelBenchmarkProfile tier1Profile = ModelBenchmarkProfile(
    tier: LlamaTier.tier1,
    displayName: 'HY-MT1.5 1.6B (통합 고품질)',
    shortTag: '일·영·중 통합',
    sizeBytes: LlamaCatalogSpec.tier1.estimatedSizeBytes,
    supportedLanguages: const ['ja', 'en', 'zh'],
    chrfPp: 36.45,
    avgOutputTokPerSecByClass: const {
      DeviceTierClass.flagshipNpu: 52.0,
      DeviceTierClass.midHighGpu: 24.0,
      DeviceTierClass.standardCpu: 11.0,
    },
    avgPageSecByClass: const {
      DeviceTierClass.flagshipNpu: 2.11,
      DeviceTierClass.midHighGpu: 4.50,
      DeviceTierClass.standardCpu: 9.20,
    },
    qualityNote: '문맥·구어체·장문 대사 표현력 우수 · 일본어/영어/중국어 지원',
    speedNote: 'NPU/GPU 환경에서 페이지당 약 2~4초대 안정적 번역',
  );

  static final ModelBenchmarkProfile tier2Profile = ModelBenchmarkProfile(
    tier: LlamaTier.tier2,
    displayName: 'Qwen3 0.47B (일본어 고속 경량)',
    shortTag: '일본어 전용 · 초고속',
    sizeBytes: LlamaCatalogSpec.tier2.estimatedSizeBytes,
    supportedLanguages: const ['ja'],
    chrfPp: 33.00,
    avgOutputTokPerSecByClass: const {
      DeviceTierClass.flagshipNpu: 102.0,
      DeviceTierClass.midHighGpu: 58.0,
      DeviceTierClass.standardCpu: 36.0,
    },
    avgPageSecByClass: const {
      DeviceTierClass.flagshipNpu: 1.10,
      DeviceTierClass.midHighGpu: 1.85,
      DeviceTierClass.standardCpu: 1.40,
    },
    qualityNote: '짧은 대사 위주 빠른 직역·의역 · 일본어→한국어 전용',
    speedNote: '저사양·CPU 전용 기기에서도 발열 적고 초고속 출력',
  );

  static const List<SampleTranslationPair> sampleComparisons = [
    SampleTranslationPair(
      sourceJa: 'うーん…いや…男ならだいたいこんなもんだと思うけど',
      hymtKo: '음… 아니요… 남자라면 대부분 이런 식일 것 같아요.',
      qwenKo: '음… 아니… 남자라면 대충 이런 거라고 생각하지만',
      highlightNote: '말투와 자연스러운 어미 마무리에서 HY-MT1.5가 더 매끄럽습니다.',
    ),
    SampleTranslationPair(
      sourceJa: '王を部屋から出してくれ。部屋から出してくれさえすれば、俺も交渉する',
      hymtKo: '제발 왕을 방에서 꺼내 주세요. 방에서 내보내 주기만 하면 저도 협상하겠습니다.',
      qwenKo: '왕을 방에서 내보내줘. 방에서 내보내주면 나도 협상할게.',
      highlightNote: '긴 복문·조건절의 뉘앙스 보존력이 HY-MT1.5가 높고, Qwen3는 간결하게 출력합니다.',
    ),
  ];

  static ModelBenchmarkProfile profileFor(LlamaTier tier) =>
      tier == LlamaTier.tier1 ? tier1Profile : tier2Profile;

  static int defaultBundleBytes(LlamaTier tier) =>
      profileFor(tier).sizeBytes + detectorSizeBytes + jaOcrSizeBytes;

  static bool supportsLanguage(LlamaTier tier, String langCode) {
    final norm = langCode.trim().toLowerCase();
    return profileFor(tier).supportedLanguages.contains(norm);
  }

  static ModelComparisonDelta compareForDevice(DeviceTierClass deviceClass) {
    final hymtTok = tier1Profile.avgOutputTokPerSec(deviceClass);
    final qwenTok = tier2Profile.avgOutputTokPerSec(deviceClass);
    final tokDiff = qwenTok - hymtTok;
    final ratio = hymtTok > 0 ? qwenTok / hymtTok : 1.0;
    final chrfDiff = tier1Profile.chrfPp - tier2Profile.chrfPp;

    return ModelComparisonDelta(
      deviceClass: deviceClass,
      fasterTier: LlamaTier.tier2,
      hymtOutputTokPerSec: hymtTok,
      qwenOutputTokPerSec: qwenTok,
      outputTokPerSecDiff: tokDiff,
      speedRatio: ratio,
      chrfPpDiff: chrfDiff,
      speedSummary:
          'Qwen3가 평균 +${tokDiff.toStringAsFixed(0)} tok/s (약 ${ratio.toStringAsFixed(1)}배) 더 빠른 출력',
      qualitySummary:
          'HY-MT1.5가 번역 품질 +${chrfDiff.toStringAsFixed(2)} chrF++ 우위 (장문·문맥·영/중 지원)',
    );
  }

  static ModelRecommendation recommend(DeviceCapabilityReport? capability) {
    if (capability == null || capability.rawProbe.totalRamMb <= 0) {
      return ModelRecommendation(
        capability: capability,
        deviceClass: DeviceTierClass.standardCpu,
        recommendedTier: LlamaTier.tier2,
        recommendedBackend: LlamaBackend.cpu,
        headline: 'Qwen3 0.47B (일본어 고속 경량) 추천',
        rationale:
            '기기 사양을 자동 확인할 수 없어 호환성과 속도가 검증된 경량 모델을 우선 추천합니다. (영/중 번역 필요 시 HY-MT1.5 선택)',
        bundleTotalBytes: defaultBundleBytes(LlamaTier.tier2),
        isFallbackProbe: true,
      );
    }

    final recTier = capability.recommendedTier;
    final recBackend = capability.recommendedBackend;
    final ramGb = (capability.rawProbe.totalRamMb / 1024.0).toStringAsFixed(1);

    switch (capability.deviceClass) {
      case DeviceTierClass.flagshipNpu:
        return ModelRecommendation(
          capability: capability,
          deviceClass: capability.deviceClass,
          recommendedTier: recTier,
          recommendedBackend: recBackend,
          headline: 'HY-MT1.5 1.6B (통합 고품질) 추천',
          rationale:
              'Hexagon NPU와 ${ramGb}GB RAM이 감지되어 고품질 3개 언어 통합 모델을 쾌적하게 실행할 수 있습니다.',
          bundleTotalBytes: defaultBundleBytes(recTier),
          isFallbackProbe: false,
        );
      case DeviceTierClass.midHighGpu:
        return ModelRecommendation(
          capability: capability,
          deviceClass: capability.deviceClass,
          recommendedTier: recTier,
          recommendedBackend: recBackend,
          headline: 'HY-MT1.5 1.6B (통합 고품질) 추천',
          rationale:
              'Vulkan GPU와 ${ramGb}GB RAM 환경입니다. 번역 품질 우선이면 HY-MT1.5, 빠른 페이지 전환이 우선이면 Qwen3를 선택하세요.',
          bundleTotalBytes: defaultBundleBytes(recTier),
          isFallbackProbe: false,
        );
      case DeviceTierClass.standardCpu:
        return ModelRecommendation(
          capability: capability,
          deviceClass: capability.deviceClass,
          recommendedTier: recTier,
          recommendedBackend: recBackend,
          headline: 'Qwen3 0.47B (일본어 고속 경량) 추천',
          rationale:
              'RAM ${ramGb}GB / CPU 중심 환경이므로 메모리 부담과 대기 시간이 적은 초경량 일본어 모델을 추천합니다.',
          bundleTotalBytes: defaultBundleBytes(recTier),
          isFallbackProbe: false,
        );
    }
  }

  static String formatBytesMb(int bytes) {
    final mb = bytes / (1024 * 1024);
    if (mb >= 1024) {
      return '${(mb / 1024).toStringAsFixed(2)} GB';
    }
    if (mb >= 100) {
      return '${mb.round()} MB';
    }
    return '${mb.toStringAsFixed(1)} MB';
  }
}

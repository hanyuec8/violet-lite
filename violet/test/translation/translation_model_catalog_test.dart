import 'package:flutter_test/flutter_test.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/translation_model_catalog.dart';

void main() {
  test('recommend selects HY-MT1.5 tier1 for flagship NPU devices', () {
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
    final rec = TranslationModelCatalog.recommend(cap);
    expect(rec.recommendedTier, LlamaTier.tier1);
    expect(rec.recommendedBackend, LlamaBackend.htp);
    expect(rec.isFallbackProbe, isFalse);
    expect(
      rec.bundleTotalBytes,
      LlamaCatalogSpec.tier1.estimatedSizeBytes +
          TranslationModelCatalog.detectorSizeBytes +
          TranslationModelCatalog.jaOcrSizeBytes,
    );
  });

  test('recommend falls back safely to Qwen3 tier2 when capability is null or low RAM', () {
    final recNull = TranslationModelCatalog.recommend(null);
    expect(recNull.recommendedTier, LlamaTier.tier2);
    expect(recNull.isFallbackProbe, isTrue);

    final lowRamCap = DeviceCapabilityDetector.evaluate(
      const LlamaDeviceProbeInfo(
        socModel: 'Exynos',
        totalRamMb: 5120,
        supportsHtp: false,
        supportsVulkan: true,
        recommendedTier: 'tier2',
        availableBackends: ['vulkan', 'cpu'],
      ),
    );
    final recLow = TranslationModelCatalog.recommend(lowRamCap);
    expect(recLow.recommendedTier, LlamaTier.tier2);
    expect(recLow.isFallbackProbe, isFalse);
  });

  test('compareForDevice computes output token speed delta and chrF++ quality delta', () {
    final delta = TranslationModelCatalog.compareForDevice(DeviceTierClass.flagshipNpu);
    expect(delta.fasterTier, LlamaTier.tier2);
    expect(delta.outputTokPerSecDiff, greaterThan(0));
    expect(delta.speedRatio, greaterThan(1.5));
    expect(delta.chrfPpDiff, closeTo(3.45, 0.05));
    expect(delta.speedSummary, contains('tok/s'));
    expect(delta.qualitySummary, contains('chrF++'));
  });

  test('supportsLanguage enforces HY-MT1.5-only rule for EN and ZH', () {
    expect(TranslationModelCatalog.supportsLanguage(LlamaTier.tier1, 'ja'), isTrue);
    expect(TranslationModelCatalog.supportsLanguage(LlamaTier.tier1, 'en'), isTrue);
    expect(TranslationModelCatalog.supportsLanguage(LlamaTier.tier1, 'zh'), isTrue);
    expect(TranslationModelCatalog.supportsLanguage(LlamaTier.tier2, 'ja'), isTrue);
    expect(TranslationModelCatalog.supportsLanguage(LlamaTier.tier2, 'en'), isFalse);
    expect(TranslationModelCatalog.supportsLanguage(LlamaTier.tier2, 'zh'), isFalse);
  });
}

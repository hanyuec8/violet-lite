# On-Device Translation Model Manager UX Enhancement Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Upgrade Violet's On-Device Translation Model Manager (`translation_model_manager_sheet.dart` & `translation_group.dart`) into a device-aware, first-entry-guided UX that recommends the optimal model from hardware capability, visualizes benchmark output-token speed and translation quality trade-offs between `HY-MT1.5 1.6B` and `Qwen3 0.47B`, bundles YOLO detector + default Japanese OCR into one-tap setup, enforces clear `HY-MT1.5`-only translation guardrails for optional English/Chinese OCR downloads, and concludes first-time setup with a transparent opt-in invitation for anonymous translation quality improvement (`TranslationTelemetryService`) with explicit notice that participation can be changed anytime.

**Architecture:** Extract static benchmark profiles, device recommendation rationales, and language-dependency rules into a pure Dart domain module (`translation_model_catalog.dart`), isolate multi-step bundled installation with skip/retry state into `translation_bundle_installer.dart`, render the speed/quality trade-off matrix in a dedicated widget (`model_comparison_card.dart`), and refactor `TranslationModelManagerSheetBody` into an adaptive two-mode bottom sheet (First-Entry Guided Setup vs. Installed Management Dashboard) with a dynamic status summary tile in `translation_group.dart`.

**Tech Stack:** Flutter `3.35.4` (Dart `^3.9.2`), `flutter_test`, existing `LlamaJaKoEngine` (`DeviceCapabilityDetector`, `LlamaCatalogSpec`, `setTierOverride`, `setBackendOverride`, `checkDiskSpaceForSize`, `runBenchmarkSample`), `ComicDetectorEngine`, `MangaOcrNarEngine`, `PpOcrV5Engine`, `PipelineService`, `Settings` (`themeWhat`, `majorColor`).

**Spec:** User UX specification (device-aware first-entry model recommendation, benchmark average output tokens/sec & translation quality delta display, bundled detector + default JA OCR download, optional EN/ZH OCR with explicit HY-MT1.5-only translation notice, plus elevated UX polish) grounded in `violet/docs/superpowers/plans/2026-12-13-violet-on-device-translation-integration.md` (`HY-MT1.5 1.6B` NPU 2.11s/p · `chrF++ 36.45` vs `Qwen3 0.47B` NPU 1.10s/p / CPU 1.40s/p · `chrF++ ~33.0`), `LlamaCatalogSpec` (`tier1` 953 MB / ~909 MiB, `tier2` 277 MB / ~264 MiB), `ComicDetectorEngine` (11.1 MB), `MangaOcrNarEngine` (30 MB), and `PpOcrV5Engine` (`en` 7.5 MB, `zh` 15.9 MB).

## Global Constraints

- **Exact model & OCR sizes:** Derive LLM sizes from `LlamaCatalogSpec.forTier(...).estimatedSizeBytes` (`tier1`: `953261792` ≈ 909 MB, `tier2`: `276695968` ≈ 264 MB) instead of hardcoded stale strings (`~1.16 GB` / `~340 MB`); detector = 11.1 MB, JA OCR = 30 MB, EN OCR = 7.5 MB, ZH OCR = 15.9 MB.
- **Language-translation hard rule:** `Qwen3 0.47B` (`tier2`) translates Japanese (`ja → ko`) ONLY; English (`en → ko`) and Chinese (`zh → ko`) translation strictly require `HY-MT1.5 1.6B` (`tier1`), matching `PipelineService.hasRequiredModelsFor`.
- **Reference vs. measured metrics clarity:** Always label static benchmark numbers as reference baselines (`기준 벤치마크`) and distinguish them visually from live on-device measurements (`내 기기 실측`) produced by `LlamaJaKoEngine.runBenchmarkSample`.
- **Violet theme parity:** Support both dark (`Settings.themeWhat.value == true`) and light themes using `Settings.majorColor.value` as accent, with zero hardcoded light-only or dark-only unreadable text colors.
- **Strict opt-in telemetry at setup completion:** Anonymous telemetry MUST remain `enabled = false` by default. The final setup step presents a clear, non-coercive opt-in choice (`참여하기` / `지금은 안 함`) explaining collected vs. excluded fields and explicitly stating that users can opt in or opt out anytime (`설정 > 번역 > 번역 품질 개선 참여 (익명)`).
- **Non-breaking existing engine contracts:** Do not alter Rust FFI signatures, manifest schemas, or `PipelineService` routing rules; consume existing `LlamaJaKoEngine`, `ComicDetectorEngine`, `MangaOcrNarEngine`, `PpOcrV5Engine`, and `TranslationTelemetryService` APIs (injectable via optional callbacks/deps for deterministic widget & unit tests).

## Review Focus

- **Device probe failure or `totalRamMb == 0` / unknown SoC:** `buildRecommendation(null)` or `totalRamMb == 0` must gracefully fall back to `standardCpu` (`Qwen3 0.47B` recommended) with a clear "기기 사양 자동 확인 불가 — 호환성 우선 경량 모델 추천" message instead of crashing or hanging on `'기기 가속기 진단 중...'`.
- **Partial bundle installation failure (e.g., YOLO + JA OCR succeed, LLM download fails due to network/disk):** Completed steps must remain marked installed, the error banner must name the failed step, and tapping retry must skip already-installed components and resume only the remaining step(s).
- **Installing EN/ZH OCR while only `Qwen3 0.47B` (or no LLM) is installed:** UI must clearly display the `HY-MT1.5 필요` badge and intercept the install tap with a choice dialog (`HY-MT1.5 + 선택 OCR 함께 설치` / `OCR만 설치` / `취소`) so users are never surprised when EN/ZH comics don't translate.
- **Deleting `HY-MT1.5` while EN/ZH OCR is installed (or deleting YOLO detector while any LLM is installed):** Must show a confirmation dialog warning that EN/ZH translation (or all on-device translation) will stop working before deleting.
- **Insufficient disk space (`checkDiskSpaceForSize` returns `hasEnoughSpace == false`):** Must display an inline warning with required vs. available MB before download starts, and allow switching to the lighter `Qwen3 0.47B` bundle (~305 MB total) if `HY-MT1.5` (~950 MB total) does not fit.
- **Dismissing or skipping the final telemetry opt-in prompt:** Closing the sheet or tapping `지금은 안 함` must leave `TranslationTelemetryService.instance.enabled == false`, call `clearBuffer()`, never auto-enable telemetry, and avoid re-prompting on subsequent openings once dismissed or already enabled.

---

## File Structure

| Action | File Path | Responsibility |
| :--- | :--- | :--- |
| Create | `violet/lib/component/translation/translation_model_catalog.dart` | Pure Dart catalog of model specs, per-device-tier benchmark profiles (avg output tok/s, page latency, `chrF++` quality delta, sample translations), recommendation builder, and EN/ZH OCR dependency helpers. |
| Create | `violet/lib/component/translation/translation_bundle_installer.dart` | Multi-step bundled installer (`BundleStep`, `BundleInstallProgress`, `TranslationBundleInstaller`) that skips installed steps, aggregates weighted progress, and supports partial-failure retry. |
| Create | `violet/lib/pages/settings/widgets/model_comparison_card.dart` | Side-by-side / stacked visual comparison widget for `HY-MT1.5 1.6B` vs `Qwen3 0.47B` showing output token speed delta, translation quality (`chrF++`) delta, language support chips, expandable translation preview, and on-device measured speed. |
| Modify | `violet/lib/pages/settings/translation_model_manager_sheet.dart` | Adaptive two-mode Model Manager UI (First-Entry Recommendation Hero + One-Tap Bundle Setup vs. Installed Dashboard + Live Benchmark + Language/OCR Guardrails + Active Tier Switcher + Collapsible Advanced Settings). |
| Modify | `violet/lib/pages/settings/groups/translation_group.dart` | Dynamic installation status subtitle on the `온디바이스 번역 모델 관리` tile reflecting installed LLM and ready languages. |
| Create | `violet/test/translation/translation_model_catalog_test.dart` | Unit tests for device-tier recommendations, benchmark delta formatting, null/unknown probe fallback, and disk/size math. |
| Create | `violet/test/translation/translation_bundle_installer_test.dart` | Unit tests for one-tap bundle ordering, skipping installed components, weighted progress, and partial-failure retry. |
| Modify | `violet/test/translation/translation_settings_test.dart` | Widget tests covering first-entry onboarding mode, installed management mode, speed/quality delta display, EN/ZH OCR HY-MT1.5 guardrail dialog, delete warning dialog, and insufficient disk space banner. |

---

### Task 1: Model Benchmark Catalog & Device Recommendation Domain Logic

**Files:**
- Create: `violet/lib/component/translation/translation_model_catalog.dart`
- Test: `violet/test/translation/translation_model_catalog_test.dart`

**Interfaces:**
- Consumes: `LlamaTier`, `LlamaBackend`, `LlamaCatalogSpec`, `DeviceTierClass`, `DeviceCapabilityReport` from `violet/lib/component/translation/llama_jako_engine.dart`.
- Produces:
  - `class ModelBenchmarkProfile` (`tier`, `displayName`, `shortTag`, `sizeBytes`, `supportedLanguages`, `chrfPp`, `avgOutputTokPerSecByClass`, `avgPageSecByClass`, `qualityNote`, `speedNote`)
  - `class ModelComparisonDelta` (`fasterTier`, `speedRatio`, `outputTokPerSecDiff`, `chrfPpDiff`, `speedSummary`, `qualitySummary`)
  - `class SampleTranslationPair` (`sourceJa`, `hymtKo`, `qwenKo`, `highlightNote`)
  - `class ModelRecommendation` (`capability`, `recommendedTier`, `recommendedBackend`, `headline`, `rationale`, `bundleTotalBytes`, `isFallbackProbe`)
  - `class TranslationModelCatalog`:
    - `static const int detectorSizeBytes = 11639194;` (~11.1 MB)
    - `static const int jaOcrSizeBytes = 31457280;` (~30 MB)
    - `static const int enOcrSizeBytes = 7864320;` (~7.5 MB)
    - `static const int zhOcrSizeBytes = 16672358;` (~15.9 MB)
    - `static ModelBenchmarkProfile profileFor(LlamaTier tier)`
    - `static ModelComparisonDelta compareForDevice(DeviceTierClass deviceClass)`
    - `static ModelRecommendation recommend(DeviceCapabilityReport? capability)`
    - `static int defaultBundleBytes(LlamaTier tier)` (LLM + YOLO + JA OCR)
    - `static bool supportsLanguage(LlamaTier tier, String langCode)` (`tier1`: `ja/en/zh`, `tier2`: `ja` only)
    - `static String formatBytesMb(int bytes)`
    - `static const List<SampleTranslationPair> sampleComparisons`

- [ ] **Step 1: Write failing unit tests in `violet/test/translation/translation_model_catalog_test.dart`**

```dart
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
    expect(rec.bundleTotalBytes,
        LlamaCatalogSpec.tier1.estimatedSizeBytes +
            TranslationModelCatalog.detectorSizeBytes +
            TranslationModelCatalog.jaOcrSizeBytes);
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/translation/translation_model_catalog_test.dart` (cwd: `violet`)
Expected: FAIL with missing `translation_model_catalog.dart`.

- [ ] **Step 3: Implement `violet/lib/component/translation/translation_model_catalog.dart`**

Pin exact reference benchmark values derived from Galaxy S25 20p & 391-line holdout evaluations:
- `LlamaTier.tier1` (`HY-MT1.5 1.6B`):
  - `sizeBytes`: `LlamaCatalogSpec.tier1.estimatedSizeBytes` (`953261792`, ~909 MB)
  - `supportedLanguages`: `['ja', 'en', 'zh']`
  - `chrfPp`: `36.45`
  - `avgOutputTokPerSecByClass`: `{flagshipNpu: 52.0, midHighGpu: 24.0, standardCpu: 11.0}`
  - `avgPageSecByClass`: `{flagshipNpu: 2.11, midHighGpu: 4.50, standardCpu: 9.20}`
- `LlamaTier.tier2` (`Qwen3 0.47B`):
  - `sizeBytes`: `LlamaCatalogSpec.tier2.estimatedSizeBytes` (`276695968`, ~264 MB)
  - `supportedLanguages`: `['ja']`
  - `chrfPp`: `33.00`
  - `avgOutputTokPerSecByClass`: `{flagshipNpu: 102.0, midHighGpu: 58.0, standardCpu: 36.0}`
  - `avgPageSecByClass`: `{flagshipNpu: 1.10, midHighGpu: 1.85, standardCpu: 1.40}`
- `compareForDevice(deviceClass)` computes:
  - `outputTokPerSecDiff = qwenTok - hymtTok`
  - `speedRatio = qwenTok / hymtTok`
  - `chrfPpDiff = hymt.chrfPp - qwen.chrfPp` (`+3.45`)
  - Human-readable Korean `speedSummary` (e.g., `'Qwen3가 평균 +50 tok/s (약 2.0배) 더 빠름'`) and `qualitySummary` (e.g., `'HY-MT1.5가 번역 품질 +3.45 chrF++ 우위 (장문·문맥·영/중 지원)'`).
- `sampleComparisons`: 2 concise manga dialogue pairs comparing `HY-MT1.5` (natural tone/context) vs `Qwen3` (concise/direct).

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/translation/translation_model_catalog_test.dart` (cwd: `violet`)
Expected: PASS (4/4).

- [ ] **Step 5: Commit**

```bash
git add violet/lib/component/translation/translation_model_catalog.dart violet/test/translation/translation_model_catalog_test.dart
git commit -m "feat(translation): add device recommendation and benchmark delta catalog"
```

---

### Task 2: Bundled Multi-Step Model Installer (Translator + YOLO + Default JA OCR + Optional EN/ZH)

**Files:**
- Create: `violet/lib/component/translation/translation_bundle_installer.dart`
- Test: `violet/test/translation/translation_bundle_installer_test.dart`

**Interfaces:**
- Consumes: `LlamaTier`, `LlamaCatalogSpec`, `LlamaJaKoEngine`, `ComicDetectorEngine`, `MangaOcrNarEngine`, `PpOcrV5Engine`, `PpOcrSpec`, `TranslationModelCatalog`.
- Produces:
  - `enum BundleComponentId { yoloDetector, jaOcr, enOcr, zhOcr, llamaTier1, llamaTier2 }`
  - `class BundleStep` (`id`, `label`, `estimatedBytes`, `isInstalled`, `download`)
  - `class BundleInstallProgress` (`overallProgress`, `currentStepIndex`, `totalSteps`, `currentComponent`, `stepLabel`, `detailMessage`, `completedComponents`)
  - `class BundleInstallException implements Exception` (`failedComponent`, `failedLabel`, `completedComponents`, `cause`)
  - `class TranslationBundleInstaller`:
    - `Future<void> installSteps({required List<BundleStep> steps, required void Function(BundleInstallProgress) onProgress})`
    - `static List<BundleStep> buildDefaultBundleSteps(LlamaTier tier, {bool includeEnOcr = false, bool includeZhOcr = false, ...injectable hooks for testing})`

- [ ] **Step 1: Write failing unit tests in `violet/test/translation/translation_bundle_installer_test.dart`**

```dart
import 'package:flutter_test/flutter_test.dart';
import 'package:violet/component/translation/translation_bundle_installer.dart';

void main() {
  test('installSteps runs YOLO -> JA OCR -> LLM in order and skips already-installed steps', () async {
    final executed = <BundleComponentId>[];
    final progressEvents = <BundleInstallProgress>[];
    final installer = TranslationBundleInstaller();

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
    final installer = TranslationBundleInstaller();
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
```

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/translation/translation_bundle_installer_test.dart` (cwd: `violet`)
Expected: FAIL with missing `translation_bundle_installer.dart`.

- [ ] **Step 3: Implement `violet/lib/component/translation/translation_bundle_installer.dart`**

- Filter `steps` via `await step.isInstalled()` to collect only pending steps; if empty, emit a single completed progress (`overallProgress: 1.0`) and return.
- Compute byte-weighted `overallProgress` across pending steps so a 909 MB LLM download moves smoothly rather than jumping from 66% to 100%.
- Wrap step execution in `try/catch` and throw `BundleInstallException` containing `failedComponent`, `failedLabel`, `completedComponents`, and `cause`.
- Provide `buildDefaultBundleSteps` ordering: `yoloDetector` → `jaOcr` → optional `enOcr` / `zhOcr` → `llamaTier1` or `llamaTier2`.

- [ ] **Step 4: Run test to verify it passes**

Run: `flutter test test/translation/translation_bundle_installer_test.dart` (cwd: `violet`)
Expected: PASS (2/2).

- [ ] **Step 5: Commit**

```bash
git add violet/lib/component/translation/translation_bundle_installer.dart violet/test/translation/translation_bundle_installer_test.dart
git commit -m "feat(translation): add bundled multi-step installer with skip and partial retry"
```

---

### Task 3: Visual Model Comparison Card (Output Token Speed & Quality Delta + Sample Preview)

**Files:**
- Create: `violet/lib/pages/settings/widgets/model_comparison_card.dart`
- Test: `violet/test/translation/translation_settings_test.dart` (covered in Task 4 widget suite)

**Interfaces:**
- Consumes: `DeviceTierClass`, `LlamaTier`, `LlamaBenchmarkResult` (`llama_jako_engine.dart`), `TranslationModelCatalog`, `ModelBenchmarkProfile`, `ModelComparisonDelta` (`translation_model_catalog.dart`).
- Produces:
  - `class ModelComparisonCard extends StatefulWidget`:
    - `final DeviceTierClass deviceClass`
    - `final LlamaTier recommendedTier`
    - `final bool isDark`
    - `final Color accent`
    - `final Map<LlamaTier, LlamaBenchmarkResult> measuredResults` (optional live benchmark badges)

- [ ] **Step 1: Implement `violet/lib/pages/settings/widgets/model_comparison_card.dart`**

Design the compact, scannable comparison card:
1. **Header**: `'모델 속도 · 번역 품질 비교'` + subtle pill `'기준 벤치마크 (${deviceClass.label})'`.
2. **Output Token Speed Comparison Bar**:
   - Row 1: `HY-MT1.5 1.6B` — bar proportional to `hymtTok / maxTok` + `'평균 ${hymtTok.toStringAsFixed(0)} tok/s · ~${hymtPageSec.toStringAsFixed(1)}초/쪽'` (if `measuredResults[tier1]` exists, append `'실측 ${res.tokensPerSec!.toStringAsFixed(1)} tok/s'` chip).
   - Row 2: `Qwen3 0.47B` — bar proportional to `qwenTok / maxTok` + `'평균 ${qwenTok.toStringAsFixed(0)} tok/s · ~${qwenPageSec.toStringAsFixed(1)}초/쪽'`.
   - Callout chip: `delta.speedSummary` (e.g., `'출력 토큰 차이: Qwen3가 평균 +50 tok/s (약 2.0배 빠름)'`).
3. **Translation Quality & Language Delta**:
   - Quality bar comparing `chrF++ 36.45` (`HY-MT1.5`) vs `33.00` (`Qwen3`) with callout `delta.qualitySummary` (`'+3.45 chrF++ · 문맥·구어체·장문 표현력 우위'`).
   - Language support row: `HY-MT1.5`: `[일] [영] [중]` vs `Qwen3`: `[일본어 전용]`.
4. **Expandable "실제 번역 예시 보기" (`ExpansionTile` / inline toggle)**:
   - Collapsed by default to keep the sheet compact; expands to show `TranslationModelCatalog.sampleComparisons` so non-technical users immediately feel what `+3.45 chrF++` means in manga dialogue.

- [ ] **Step 2: Run static analysis**

Run: `flutter analyze lib/pages/settings/widgets/model_comparison_card.dart` (cwd: `violet`)
Expected: `No issues found!`

- [ ] **Step 3: Commit**

```bash
git add violet/lib/pages/settings/widgets/model_comparison_card.dart
git commit -m "feat(settings): add model speed and translation quality comparison card"
```

---

### Task 4: Adaptive Model Manager Sheet (Onboarding Hero, One-Tap Bundle, OCR Guardrails, Active Tier & Advanced Section)

**Files:**
- Modify: `violet/lib/pages/settings/translation_model_manager_sheet.dart:1-433`
- Test: `violet/test/translation/translation_settings_test.dart`

**Interfaces:**
- Consumes: `TranslationModelCatalog`, `TranslationBundleInstaller`, `ModelComparisonCard`, `LlamaJaKoEngine`, `ComicDetectorEngine`, `MangaOcrNarEngine`, `PpOcrV5Engine`, `PipelineService`, `TranslationTelemetryService`.
- Produces:
  - Updated `TranslationModelManagerSheetBody` with optional test injection parameters:
    - `initialCapabilityForTest` (existing)
    - `initialInstalledStateForTest` (`TranslationInstalledSnapshot?`)
    - `initialDiskSpaceForTest` (`DiskSpaceStatus?`)
    - `bundleInstallerForTest` (`TranslationBundleInstaller?`)
    - `onTelemetryToggleForTest` (`Future<void> Function(bool enabled)?`)
    - `initialTelemetryEnabledForTest` (`bool?`)

- [ ] **Step 1: Expand widget tests in `violet/test/translation/translation_settings_test.dart`**

Add tests pinning every spec requirement and Review Focus item:
1. **First-entry onboarding mode (nothing installed, SM8750 flagship NPU):**
   - Renders `'내 기기 맞춤 추천'` hero card with `SM8750`, recommended `HY-MT1.5 1.6B`, and one-tap CTA `'추천 구성으로 바로 시작하기'` (mentioning `검출기 + 일본어 OCR 포함`).
   - Renders `ModelComparisonCard` showing output token speed difference (`tok/s`) and translation quality difference (`chrF++`).
   - Renders `'영어·중국어 번역은 HY-MT1.5 1.6B 모델에서만 지원됩니다'` notice in the additional OCR section.
2. **Low-RAM / null probe fallback:**
   - Recommends `Qwen3 0.47B` (`tier2`) with low-RAM/fallback rationale.
3. **EN/ZH OCR guardrail when `HY-MT1.5` is NOT installed:**
   - Tapping `'설치'` on `영어 OCR` opens the confirmation dialog with `'HY-MT1.5 + 영어 OCR 함께 설치'` and `'OCR만 설치'` options.
4. **Delete safety guardrail:**
   - When `HY-MT1.5` + `영어 OCR` are installed, tapping `'삭제'` on `HY-MT1.5` opens a warning dialog stating English/Chinese translation will stop.
5. **Insufficient disk space warning:**
   - Injecting `DiskSpaceStatus(requiredBytes: 1900000000, availableBytes: 500000000, hasEnoughSpace: false)` displays the disk space warning banner and suggests the lighter `Qwen3 0.47B` option.
6. **Installed dashboard mode + collapsible advanced settings:**
   - When `tier1` + `YOLO` + `JA OCR` are installed, shows active summary, `'내 기기 속도 측정'` button, and expanding `'고급 설정'` reveals backend chips (`자동 (권장)`, `NPU (HTP)`, `GPU (Vulkan)`, `CPU 전용`).
7. **Final-step telemetry opt-in prompt after first-time bundle install:**
   - Completing a first-time bundle install (when telemetry is currently off) reveals the `'번역 품질 개선 참여 (익명)'` completion card with the privacy summary and explicit notice `'설정 > 번역 > 번역 품질 개선 참여에서 언제든지 참여하거나 해제할 수 있습니다'`.
   - Tapping `'참여하기'` invokes telemetry opt-in (`enabled = true`) and notifies `onUpdated`; tapping `'지금은 안 함'` keeps `enabled = false` and dismisses the prompt.

- [ ] **Step 2: Run test to verify new assertions fail**

Run: `flutter test test/translation/translation_settings_test.dart` (cwd: `violet`)
Expected: FAIL on new UX widgets/copy/dialogs.

- [ ] **Step 3: Refactor `violet/lib/pages/settings/translation_model_manager_sheet.dart`**

Implement the structured 5-section layout:
1. **Top Hero Card (Adaptive)**:
   - **First-entry mode (`!_tier1Installed && !_tier2Installed`)**:
     - Device spec chips (`SoC`, `RAM`, `기기 등급`, `지원 가속기`) + recommendation headline & rationale from `TranslationModelCatalog.recommend(_capability)`.
     - Disk space warning banner if `_diskSpace != null && !_diskSpace!.hasEnoughSpace` (with one-tap switch to lighter `Qwen3` if `recommendedTier == tier1`).
     - Primary one-tap CTA: `'추천 구성으로 바로 시작하기 (약 ${formatBytesMb(rec.bundleTotalBytes)})'` + caption `'추천 번역 모델 + 말풍선 검출기 + 일본어 OCR 일괄 설치'`.
     - Unified bundle progress bar showing `'단계 X/Y · <stepLabel> (<percent>%)'` during installation, plus retry button on `BundleInstallException`.
   - **Installed mode (`_tier1Installed || _tier2Installed`)**:
     - Compact status card: active model name, ready language pills (`일본어 ✓`, `영어 ✓/미설치`, `중국어 ✓/미설치`), total installed size, and `'내 기기 속도 측정'` button calling `LlamaJaKoEngine.instance.runBenchmarkSample()`.
2. **Model Speed & Quality Comparison (`ModelComparisonCard`)**:
   - Directly below hero card (or expandable/inline) showing device-tier output token speed delta (`tok/s`), `chrF++` quality delta, language support, and expandable sample translation preview.
3. **번역 모델 선택 및 설치 (LLM + 필수 코어 자동 포함)**:
   - Two cards (`HY-MT1.5 1.6B`, `Qwen3 0.47B`) with dynamic `'내 기기 추천'` badge (bound to `rec.recommendedTier`, NOT hardcoded to tier1!), exact size from `LlamaCatalogSpec`, supported language pills (`일·영·중` vs `일 전용`), and one-tap `'설치'` that automatically bundles missing YOLO + JA OCR via `TranslationBundleInstaller`.
   - When both `tier1` and `tier2` are installed, show a compact segmented selector (`기본 일본어 번역 모델: HY-MT1.5 (품질) / Qwen3 (속도)`) wired to `LlamaJaKoEngine.instance.setTierOverride(...)`, with caption `'영어·중국어는 항상 HY-MT1.5로 번역됩니다'`.
   - Deleting `HY-MT1.5` while EN or ZH OCR is installed triggers a confirmation dialog warning that EN/ZH translation will pause.
4. **검출기 · OCR 언어 팩**:
   - **기본 필수 팩 카드 (자동 포함)**: Shows combined status of `YOLO 말풍선 검출기 (11.1 MB)` + `일본어 OCR (30 MB)` (`설치됨` / `번역 모델 설치 시 자동 포함`).
   - **추가 언어 OCR (선택)** with prominent info banner: **`영어·중국어 번역은 HY-MT1.5 1.6B 모델에서만 지원됩니다.`**
     - `영어 OCR (PP-OCRv5 EN · 7.5 MB)` & `중국어 OCR (PP-OCRv5 Mobile ZH · 15.9 MB)`.
     - Badge: `'번역 가능'` (green) when `_tier1Installed`, or `'HY-MT1.5 필요'` (amber) when `!_tier1Installed`.
     - Tapping `'설치'` when `!_tier1Installed` opens the dependency dialog (`HY-MT1.5 + <언어> OCR 함께 설치` / `OCR만 설치` / `취소`).
5. **고급 설정 (`ExpansionTile`, collapsed by default)**:
   - `추론 가속기` `ChoiceChip`s (`자동 (권장)`, `NPU (HTP)`, `GPU (Vulkan)`, `CPU 전용`) — disable chips not in `_capability.availableBackends` (except `auto` and `cpu`).
   - Individual delete/reinstall controls for `YOLO 말풍선 검출기` (with warning if any LLM is installed) and `일본어 OCR`, plus `SHA-256 무결성 확인` action for installed LLM(s).
6. **최종 완료 단계 — 번역 품질 개선 참여(익명) 선택 카드 (`_showTelemetryOptInStep`)**:
   - Triggered automatically once right after a first-time bundle installation transitions from "no LLM installed" → "installed" (only when `!_telemetryEnabled` and not yet dismissed).
   - Displays a clear, non-coercive card at the top of the sheet (or completion dialog) containing:
     - Headline: `'설치 완료! 번역 품질 개선에 함께해 주시겠어요?'`
     - Privacy copy: `'원문·번역결과·기기·모델만 익명 전송하며, 작품 ID·페이지·이미지·개인정보는 수집하지 않습니다.'`
     - Explicit reversibility notice: **`'설정 > 번역 > 번역 품질 개선 참여 (익명)에서 언제든지 참여하거나 해제할 수 있습니다.'`**
     - Two equal-weight actions:
       - `FilledButton('참여하기')` → calls `TranslationTelemetryService.instance.updateSettings(enabled: true)` (or `onTelemetryToggleForTest`), calls `widget.onUpdated?.call()` so `translation_group.dart` stays in sync, and dismisses the prompt with a brief confirmation snackbar.
       - `OutlinedButton('지금은 안 함')` → calls `updateSettings(enabled: false)` + `clearBuffer()` and dismisses the prompt.
   - In the installed dashboard footer/chip area, also show current participation status (`품질 개선 참여 중` / `품질 개선 미참여`) with a subtle toggle so users can change their choice anytime directly from Model Manager as well as from `translation_group.dart`.

- [ ] **Step 4: Run test to verify all widget tests pass**

Run: `flutter test test/translation/translation_settings_test.dart` (cwd: `violet`)
Expected: PASS (all test cases).

- [ ] **Step 5: Commit**

```bash
git add violet/lib/pages/settings/translation_model_manager_sheet.dart violet/test/translation/translation_settings_test.dart
git commit -m "feat(settings): redesign translation model manager with guided recommendation, benchmark deltas, and OCR guardrails"
```

---

### Task 5: Dynamic Model Status Summary in Settings Translation Group

**Files:**
- Modify: `violet/lib/pages/settings/groups/translation_group.dart:41-59`
- Test: `violet/test/translation/translation_settings_test.dart`

**Interfaces:**
- Consumes: `LlamaJaKoEngine`, `ComicDetectorEngine`, `MangaOcrNarEngine`, `PpOcrV5Engine`, `showTranslationModelManagerSheet`.
- Produces: `_ModelManagerSummaryTile` StatefulWidget replacing the static subtitle in `translation_group.dart`.

- [ ] **Step 1: Add widget test for dynamic status subtitle in `violet/test/translation/translation_settings_test.dart`**

Verify `buildTranslationModelSummaryLabel({tier1, tier2, det, jaOcr, enOcr, zhOcr})` returns:
- `'미설치 · 탭하여 내 기기 맞춤 모델 추천 받기'` when nothing is installed.
- `'HY-MT1.5 1.6B · 일본어 · 영어 번역 준비됨'` when `tier1 + det + jaOcr + enOcr` are installed.
- `'Qwen3 0.47B · 일본어 고속 번역 준비됨'` when `tier2 + det + jaOcr` are installed.
- `'Qwen3 0.47B · 일본어 준비됨 (영/중 OCR은 HY-MT1.5 필요)'` when `tier2 + det + jaOcr + enOcr` are installed without `tier1`.

- [ ] **Step 2: Run test to verify it fails**

Run: `flutter test test/translation/translation_settings_test.dart` (cwd: `violet`)
Expected: FAIL with undefined `buildTranslationModelSummaryLabel`.

- [ ] **Step 3: Implement `buildTranslationModelSummaryLabel` and `_ModelManagerSummaryTile` in `violet/lib/pages/settings/groups/translation_group.dart`**

Refresh summary on `initState` and inside `showTranslationModelManagerSheet(..., onUpdated: ...)` callback.

- [ ] **Step 4: Run full translation test suite and static analysis**

Run: `flutter test test/translation/ && flutter analyze lib/pages/settings/translation_model_manager_sheet.dart lib/pages/settings/groups/translation_group.dart lib/pages/settings/widgets/model_comparison_card.dart lib/component/translation/translation_model_catalog.dart lib/component/translation/translation_bundle_installer.dart` (cwd: `violet`)
Expected: All tests PASS and `No issues found!`.

- [ ] **Step 5: Commit**

```bash
git add violet/lib/pages/settings/groups/translation_group.dart violet/test/translation/translation_settings_test.dart
git commit -m "feat(settings): show dynamic on-device model readiness summary in translation group"
```

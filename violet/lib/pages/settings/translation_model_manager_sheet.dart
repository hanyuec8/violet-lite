// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:violet/component/translation/comic_detector_engine.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/manga_ocr_nar_engine.dart';
import 'package:violet/component/translation/ppocr_v5_engine.dart';
import 'package:violet/component/translation/translation_bundle_installer.dart';
import 'package:violet/component/translation/translation_model_catalog.dart';
import 'package:violet/component/translation/translation_telemetry.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';
import 'package:violet/pages/settings/widgets/model_comparison_card.dart';
import 'package:violet/settings/settings.dart';

class TranslationInstalledSnapshot {
  final bool det;
  final bool jaOcr;
  final bool enOcr;
  final bool zhOcr;
  final bool tier1;
  final bool tier2;

  const TranslationInstalledSnapshot({
    this.det = false,
    this.jaOcr = false,
    this.enOcr = false,
    this.zhOcr = false,
    this.tier1 = false,
    this.tier2 = false,
  });

  bool get hasAnyLlm => tier1 || tier2;
  bool get hasCoreVision => det && jaOcr;

  int get estimatedInstalledBytes =>
      (det ? TranslationModelCatalog.detectorSizeBytes : 0) +
      (jaOcr ? TranslationModelCatalog.jaOcrSizeBytes : 0) +
      (enOcr ? TranslationModelCatalog.enOcrSizeBytes : 0) +
      (zhOcr ? TranslationModelCatalog.zhOcrSizeBytes : 0) +
      (tier1 ? LlamaCatalogSpec.tier1.estimatedSizeBytes : 0) +
      (tier2 ? LlamaCatalogSpec.tier2.estimatedSizeBytes : 0);
}

Future<void> showTranslationModelManagerSheet({
  required BuildContext context,
  VoidCallback? onUpdated,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Settings.themeWhat.value
        ? const Color(0xFF18181E)
        : Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
    ),
    builder: (ctx) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.86,
      maxChildSize: 0.95,
      minChildSize: 0.5,
      builder: (_, scrollCtrl) => TranslationModelManagerSheetBody(
        scrollController: scrollCtrl,
        onUpdated: onUpdated,
      ),
    ),
  );
}

class TranslationModelManagerSheetBody extends StatefulWidget {
  final ScrollController? scrollController;
  final VoidCallback? onUpdated;

  /// 테스트 주입용 기기 진단 스냅샷
  final DeviceCapabilityReport? initialCapabilityForTest;

  /// 테스트 주입용 설치 상태 스냅샷
  final TranslationInstalledSnapshot? initialInstalledStateForTest;

  /// 테스트 주입용 여유 저장공간 상태
  final DiskSpaceStatus? initialDiskSpaceForTest;

  /// 테스트 주입용 번들 인스톨러
  final TranslationBundleInstaller? bundleInstallerForTest;

  /// 테스트 주입용 번들 스텝 빌더
  final List<BundleStep> Function(
    LlamaTier tier, {
    bool includeEnOcr,
    bool includeZhOcr,
  })? bundleStepsBuilderForTest;

  /// 테스트 주입용 텔레메트리 토글 콜백
  final Future<void> Function(bool enabled)? onTelemetryToggleForTest;

  /// 테스트 주입용 초기 텔레메트리 활성화 여부
  final bool? initialTelemetryEnabledForTest;

  const TranslationModelManagerSheetBody({
    super.key,
    this.scrollController,
    this.onUpdated,
    this.initialCapabilityForTest,
    this.initialInstalledStateForTest,
    this.initialDiskSpaceForTest,
    this.bundleInstallerForTest,
    this.bundleStepsBuilderForTest,
    this.onTelemetryToggleForTest,
    this.initialTelemetryEnabledForTest,
  });

  @override
  State<TranslationModelManagerSheetBody> createState() =>
      _TranslationModelManagerSheetBodyState();
}

class _TranslationModelManagerSheetBodyState
    extends State<TranslationModelManagerSheetBody> {
  DeviceCapabilityReport? _capability;
  bool _probeFinished = false;
  LlamaBackend _backendOverride = LlamaBackend.auto;
  LlamaTier? _tierOverride;
  DiskSpaceStatus? _diskSpace;

  bool _detInstalled = false;
  bool _jaOcrInstalled = false;
  bool _enOcrInstalled = false;
  bool _zhOcrInstalled = false;
  bool _tier1Installed = false;
  bool _tier2Installed = false;

  bool _telemetryEnabled = false;
  bool _showTelemetryOptInStep = false;
  bool _telemetryPromptDismissed = false;

  final Map<String, double> _progress = {};
  final Map<String, String> _statusText = {};
  final Set<String> _busy = {};

  BundleInstallProgress? _bundleProgress;
  String? _bundleError;
  LlamaTier? _failedBundleTier;
  bool _failedIncludeEn = false;
  bool _failedIncludeZh = false;

  bool _benchmarkRunning = false;
  final Map<LlamaTier, LlamaBenchmarkResult> _measuredBenchmarks = {};
  String? _shaVerifyMessage;

  TranslationBundleInstaller get _bundleInstaller =>
      widget.bundleInstallerForTest ?? const TranslationBundleInstaller();

  bool get _hasAnyLlm => _tier1Installed || _tier2Installed;

  @override
  void initState() {
    super.initState();
    _capability = widget.initialCapabilityForTest;
    if (widget.initialCapabilityForTest != null) {
      _probeFinished = true;
    }
    if (widget.initialInstalledStateForTest != null) {
      _applySnapshot(widget.initialInstalledStateForTest!);
    }
    if (widget.initialDiskSpaceForTest != null) {
      _diskSpace = widget.initialDiskSpaceForTest;
    }
    if (widget.initialTelemetryEnabledForTest != null) {
      _telemetryEnabled = widget.initialTelemetryEnabledForTest!;
    }
    unawaited(_refreshState());
  }

  void _applySnapshot(TranslationInstalledSnapshot snap) {
    _detInstalled = snap.det;
    _jaOcrInstalled = snap.jaOcr;
    _enOcrInstalled = snap.enOcr;
    _zhOcrInstalled = snap.zhOcr;
    _tier1Installed = snap.tier1;
    _tier2Installed = snap.tier2;
  }

  Future<void> _refreshState() async {
    final isTestInjected = widget.initialInstalledStateForTest != null;
    final llama = LlamaJaKoEngine.instance;

    DeviceCapabilityReport? cap = widget.initialCapabilityForTest;
    if (cap == null && !isTestInjected) {
      try {
        await llama.ensureSettingsLoaded();
        cap = await llama.detectDeviceCapability();
      } catch (_) {}
    }

    if (isTestInjected) {
      if (!mounted) return;
      setState(() {
        _capability = cap;
        _probeFinished = true;
        _diskSpace = widget.initialDiskSpaceForTest ?? _diskSpace;
        _telemetryEnabled = widget.initialTelemetryEnabledForTest ?? _telemetryEnabled;
      });
      return;
    }

    await TranslationTelemetryService.instance.ensureLoaded();

    final det = await ComicDetectorEngine.instance.isInstalled();
    final jaOcr = await MangaOcrNarEngine.instance.isInstalled();
    final enOcr = await PpOcrV5Engine.instance.isInstalled(PpOcrSpec.en);
    final zhOcr = await PpOcrV5Engine.instance.isInstalled(PpOcrSpec.zh);
    final t1 = await llama.isTierInstalled(LlamaTier.tier1);
    final t2 = await llama.isTierInstalled(LlamaTier.tier2);

    final rec = TranslationModelCatalog.recommend(cap);
    DiskSpaceStatus? space = widget.initialDiskSpaceForTest;
    if (space == null) {
      try {
        space = await llama.checkDiskSpaceForSize(rec.bundleTotalBytes);
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _capability = cap;
      _probeFinished = true;
      _backendOverride = llama.backendOverride;
      _tierOverride = llama.tierOverride;
      _diskSpace = space;
      _detInstalled = det;
      _jaOcrInstalled = jaOcr;
      _enOcrInstalled = enOcr;
      _zhOcrInstalled = zhOcr;
      _tier1Installed = t1;
      _tier2Installed = t2;
      _telemetryEnabled = TranslationTelemetryService.instance.enabled;
    });
  }

  Future<void> _runBundleInstall(
    LlamaTier tier, {
    bool includeEnOcr = false,
    bool includeZhOcr = false,
  }) async {
    if (_bundleProgress != null) return;
    final wasFirstTime = !_hasAnyLlm;

    setState(() {
      _bundleError = null;
      _failedBundleTier = null;
      _failedIncludeEn = false;
      _failedIncludeZh = false;
      _bundleProgress = BundleInstallProgress(
        overallProgress: 0.0,
        currentStepIndex: 1,
        totalSteps: 3 + (includeEnOcr ? 1 : 0) + (includeZhOcr ? 1 : 0),
        currentComponent: BundleComponentId.yoloDetector,
        stepLabel: '설치 준비 중',
        detailMessage: '필수 구성 요소를 확인하고 있습니다...',
        completedComponents: const [],
      );
    });

    final steps = widget.bundleStepsBuilderForTest != null
        ? widget.bundleStepsBuilderForTest!(
            tier,
            includeEnOcr: includeEnOcr,
            includeZhOcr: includeZhOcr,
          )
        : TranslationBundleInstaller.buildDefaultBundleSteps(
            tier,
            includeEnOcr: includeEnOcr,
            includeZhOcr: includeZhOcr,
          );

    try {
      await _bundleInstaller.installSteps(
        steps: steps,
        onProgress: (p) {
          if (!mounted) return;
          setState(() => _bundleProgress = p);
        },
      );
      PipelineService.instance.clearCache();
      widget.onUpdated?.call();

      if (widget.initialInstalledStateForTest != null) {
        if (!mounted) return;
        setState(() {
          _detInstalled = true;
          _jaOcrInstalled = true;
          if (includeEnOcr) _enOcrInstalled = true;
          if (includeZhOcr) _zhOcrInstalled = true;
          if (tier == LlamaTier.tier1) _tier1Installed = true;
          if (tier == LlamaTier.tier2) _tier2Installed = true;
          _bundleProgress = null;
          if (wasFirstTime && !_telemetryEnabled && !_telemetryPromptDismissed) {
            _showTelemetryOptInStep = true;
          }
        });
      } else {
        await _refreshState();
        if (!mounted) return;
        setState(() {
          _bundleProgress = null;
          if (wasFirstTime &&
              _hasAnyLlm &&
              !_telemetryEnabled &&
              !_telemetryPromptDismissed) {
            _showTelemetryOptInStep = true;
          }
        });
      }
    } on BundleInstallException catch (e) {
      if (widget.initialInstalledStateForTest == null) {
        await _refreshState();
      }
      if (!mounted) return;
      setState(() {
        _bundleProgress = null;
        _bundleError = e.toString();
        _failedBundleTier = tier;
        _failedIncludeEn = includeEnOcr;
        _failedIncludeZh = includeZhOcr;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _bundleProgress = null;
        _bundleError = '설치 오류: $e';
        _failedBundleTier = tier;
        _failedIncludeEn = includeEnOcr;
        _failedIncludeZh = includeZhOcr;
      });
    }
  }

  Future<void> _runAction(
    String id,
    Future<void> Function(void Function(double p, String msg) report) action,
  ) async {
    if (_busy.contains(id)) return;
    setState(() {
      _busy.add(id);
      _progress[id] = 0.0;
      _statusText[id] = '준비 중...';
    });
    try {
      await action((p, msg) {
        if (!mounted) return;
        setState(() {
          _progress[id] = p.clamp(0.0, 1.0);
          _statusText[id] = msg;
        });
      });
      PipelineService.instance.clearCache();
      widget.onUpdated?.call();
      await _refreshState();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('작업 오류: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy.remove(id);
          _progress.remove(id);
          _statusText.remove(id);
        });
      }
    }
  }

  Future<void> _setTelemetryEnabled(
    bool enabled, {
    bool fromOptInStep = false,
  }) async {
    if (widget.onTelemetryToggleForTest != null) {
      await widget.onTelemetryToggleForTest!(enabled);
    } else {
      await TranslationTelemetryService.instance.updateSettings(enabled: enabled);
      if (!enabled) {
        await TranslationTelemetryService.instance.clearBuffer();
      }
    }
    widget.onUpdated?.call();
    if (!mounted) return;
    setState(() {
      _telemetryEnabled = enabled;
      if (fromOptInStep) {
        _showTelemetryOptInStep = false;
        _telemetryPromptDismissed = true;
      }
    });
    if (fromOptInStep) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enabled
                ? '번역 품질 개선에 참여합니다. 설정 > 번역에서 언제든지 해제할 수 있습니다.'
                : '참여하지 않도록 설정했습니다. 설정 > 번역에서 언제든지 다시 참여할 수 있습니다.',
          ),
        ),
      );
    }
  }

  Future<void> _setBackend(LlamaBackend backend) async {
    final llama = LlamaJaKoEngine.instance;
    await llama.unloadModel();
    await llama.setBackendOverride(backend);
    PipelineService.instance.clearCache();
    widget.onUpdated?.call();
    if (!mounted) return;
    setState(() => _backendOverride = backend);
  }

  Future<void> _setTierOverride(LlamaTier tier) async {
    final llama = LlamaJaKoEngine.instance;
    await llama.unloadModel();
    await llama.setTierOverride(tier);
    PipelineService.instance.clearCache();
    widget.onUpdated?.call();
    if (!mounted) return;
    setState(() => _tierOverride = tier);
  }

  Future<void> _runLiveBenchmark() async {
    if (_benchmarkRunning || !_hasAnyLlm) return;
    setState(() => _benchmarkRunning = true);
    try {
      final res = await LlamaJaKoEngine.instance.runBenchmarkSample();
      if (!mounted) return;
      setState(() {
        _benchmarkRunning = false;
        if (res.success && res.tier != null) {
          _measuredBenchmarks[res.tier!] = res;
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(res.message)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _benchmarkRunning = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('벤치마크 오류: $e')),
      );
    }
  }

  Future<void> _verifySha256() async {
    final tiers = <LlamaTier>[
      if (_tier1Installed) LlamaTier.tier1,
      if (_tier2Installed) LlamaTier.tier2,
    ];
    if (tiers.isEmpty) return;
    setState(() => _shaVerifyMessage = 'SHA-256 무결성 검증 중...');
    final results = <String>[];
    for (final tier in tiers) {
      final info = await LlamaJaKoEngine.instance.inspectModel(
        tier,
        verifySha256: true,
      );
      final name = tier == LlamaTier.tier1 ? 'HY-MT1.5' : 'Qwen3';
      results.add(
        info.sha256Verified == true ? '$name 통과' : '$name 불일치/확인 불가',
      );
    }
    if (!mounted) return;
    setState(() => _shaVerifyMessage = 'SHA-256 검증: ${results.join(' · ')}');
  }

  Future<void> _onAdditionalOcrInstallTap(PpOcrSpec spec) async {
    final langName = spec.id == PpOcrSpec.en.id ? '영어' : '중국어';
    if (_tier1Installed) {
      await _runAction(
        spec.id,
        (report) => PpOcrV5Engine.instance.downloadModel(
          spec,
          onProgress: (p) => report(p / 100.0, '다운로드 중 $p%'),
        ),
      );
      return;
    }

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$langName 번역은 HY-MT1.5 필요'),
        content: Text(
          '$langName OCR만 설치하면 대사 인식은 가능하지만, $langName → 한국어 번역은 HY-MT1.5 1.6B 모델에서만 지원됩니다.\n\n함께 설치할까요?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'cancel'),
            child: const Text('취소'),
          ),
          OutlinedButton(
            onPressed: () => Navigator.pop(ctx, 'ocr_only'),
            child: const Text('OCR만 설치'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'bundle'),
            child: Text('HY-MT1.5 + $langName OCR 함께 설치'),
          ),
        ],
      ),
    );

    if (!mounted || choice == null || choice == 'cancel') return;
    if (choice == 'bundle') {
      await _runBundleInstall(
        LlamaTier.tier1,
        includeEnOcr: spec.id == PpOcrSpec.en.id,
        includeZhOcr: spec.id == PpOcrSpec.zh.id,
      );
    } else if (choice == 'ocr_only') {
      await _runAction(
        spec.id,
        (report) => PpOcrV5Engine.instance.downloadModel(
          spec,
          onProgress: (p) => report(p / 100.0, '다운로드 중 $p%'),
        ),
      );
    }
  }

  Future<void> _onDeleteTier1Tap() async {
    if (_enOcrInstalled || _zhOcrInstalled) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('HY-MT1.5 1.6B 삭제 확인'),
          content: const Text(
            'HY-MT1.5 1.6B를 삭제하면 설치된 영어·중국어 OCR이 있더라도 영어·중국어 번역이 중단됩니다. 계속 삭제할까요?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('삭제'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    await _runAction(
      'llama_tier1',
      (_) => LlamaJaKoEngine.instance.deleteModel(LlamaTier.tier1),
    );
  }

  Future<void> _onDeleteDetectorTap() async {
    if (_hasAnyLlm) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('말풍선 검출기 삭제 확인'),
          content: const Text(
            'YOLO 말풍선 검출기는 모든 언어 번역의 필수 구성 요소입니다. 삭제하면 온디바이스 번역이 동작하지 않습니다.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: Colors.redAccent),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('삭제'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }

    await _runAction(
      'yolo_det',
      (_) => ComicDetectorEngine.instance.deleteModel(),
    );
  }

  Widget _buildTagChip(String text, {required Color color, required bool isDark}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }

  Widget _buildTelemetryOptInCard(bool isDark, Color accent) {
    final subColor = isDark ? Colors.white70 : Colors.black87;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.volunteer_activism_outlined, size: 18, color: accent),
              const SizedBox(width: 6),
              const Expanded(
                child: Text(
                  '설치 완료! 번역 품질 개선에 함께해 주시겠어요?',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                icon: const Icon(Icons.close, size: 18),
                onPressed: () => _setTelemetryEnabled(false, fromOptInStep: true),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '원문·번역결과·기기·모델만 익명 전송하며, 작품 ID·페이지·이미지·개인정보는 수집하지 않습니다.',
            style: TextStyle(fontSize: 11.5, color: subColor),
          ),
          const SizedBox(height: 4),
          Text(
            '설정 > 번역 > 번역 품질 개선 참여 (익명)에서 언제든지 참여하거나 해제할 수 있습니다.',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: accent,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _setTelemetryEnabled(false, fromOptInStep: true),
                  child: const Text('지금은 안 함', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: accent),
                  onPressed: () => _setTelemetryEnabled(true, fromOptInStep: true),
                  child: const Text('참여하기', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildOnboardingHeroCard(
    ModelRecommendation rec,
    bool isDark,
    Color accent,
  ) {
    final cap = rec.capability;
    final ramLabel = cap != null && cap.rawProbe.totalRamMb > 0
        ? 'RAM ${(cap.rawProbe.totalRamMb / 1024.0).toStringAsFixed(1)} GB'
        : 'RAM 확인 불가';
    final socLabel = cap != null && cap.rawProbe.socModel.trim().isNotEmpty
        ? cap.rawProbe.socModel.trim()
        : 'SoC 미확인';
    final subColor = isDark ? Colors.white70 : Colors.black87;
    final hasSpaceIssue = _diskSpace != null && !_diskSpace!.hasEnoughSpace;

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome, size: 17, color: accent),
              const SizedBox(width: 6),
              const Text(
                '내 기기 맞춤 추천',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 8),
          if (!_probeFinished)
            Text(
              '기기 가속기 진단 중...',
              style: TextStyle(fontSize: 12, color: subColor),
            )
          else
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _buildTagChip(socLabel, color: accent, isDark: isDark),
                _buildTagChip(ramLabel, color: Colors.blueGrey, isDark: isDark),
                _buildTagChip(rec.deviceClass.label, color: Colors.teal, isDark: isDark),
              ],
            ),
          const SizedBox(height: 10),
          Text(
            rec.headline,
            style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          Text(
            rec.rationale,
            style: TextStyle(fontSize: 12, color: subColor),
          ),
          if (hasSpaceIssue) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: Colors.orange.withValues(alpha: isDark ? 0.18 : 0.12),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '여유 저장 공간 부족: 안전 설치에 약 ${(_diskSpace!.requiredBytes / (1024 * 1024)).ceil()} MB 필요'
                    '${_diskSpace!.availableBytes != null ? ' (현재 ${(_diskSpace!.availableBytes! / (1024 * 1024)).floor()} MB 남음)' : ''}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.orangeAccent : Colors.orange.shade900,
                    ),
                  ),
                  if (rec.recommendedTier == LlamaTier.tier1) ...[
                    const SizedBox(height: 6),
                    TextButton.icon(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                      ),
                      icon: const Icon(Icons.bolt, size: 15),
                      label: Text(
                        '경량 모델(Qwen3 0.47B · 약 ${TranslationModelCatalog.formatBytesMb(TranslationModelCatalog.defaultBundleBytes(LlamaTier.tier2))})로 대신 설치',
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      onPressed: _bundleProgress == null
                          ? () => _runBundleInstall(LlamaTier.tier2)
                          : null,
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: accent,
                padding: const EdgeInsets.symmetric(vertical: 11),
              ),
              icon: const Icon(Icons.download_rounded, size: 18),
              label: Text(
                '추천 구성으로 바로 시작하기 (약 ${TranslationModelCatalog.formatBytesMb(rec.bundleTotalBytes)})',
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              onPressed: _bundleProgress == null
                  ? () => _runBundleInstall(rec.recommendedTier)
                  : null,
            ),
          ),
          const SizedBox(height: 5),
          Text(
            '추천 번역 모델 + YOLO 말풍선 검출기 + 일본어 OCR 기본 포함',
            style: TextStyle(
              fontSize: 11,
              color: isDark ? Colors.white60 : Colors.black54,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInstalledDashboardCard(
    ModelRecommendation rec,
    bool isDark,
    Color accent,
  ) {
    final snap = TranslationInstalledSnapshot(
      det: _detInstalled,
      jaOcr: _jaOcrInstalled,
      enOcr: _enOcrInstalled,
      zhOcr: _zhOcrInstalled,
      tier1: _tier1Installed,
      tier2: _tier2Installed,
    );
    final activeModelLabel = _tier1Installed && _tier2Installed
        ? (_tierOverride == LlamaTier.tier2
            ? 'Qwen3 0.47B (일본어 우선) · HY-MT1.5 (영/중)'
            : 'HY-MT1.5 1.6B (기본) · Qwen3 보유')
        : (_tier1Installed ? 'HY-MT1.5 1.6B (통합)' : 'Qwen3 0.47B (일본어 고속)');

    final jaReady = _detInstalled && _jaOcrInstalled && _hasAnyLlm;
    final enReady = _detInstalled && _enOcrInstalled && _tier1Installed;
    final zhReady = _detInstalled && _zhOcrInstalled && _tier1Installed;

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.30)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_outline, size: 18, color: accent),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  activeModelLabel,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                TranslationModelCatalog.formatBytesMb(snap.estimatedInstalledBytes),
                style: TextStyle(
                  fontSize: 11.5,
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _buildTagChip(
                jaReady ? '일본어 ✓' : '일본어 미완료',
                color: jaReady ? Colors.teal : Colors.orange,
                isDark: isDark,
              ),
              _buildTagChip(
                enReady ? '영어 ✓' : '영어 미설치',
                color: enReady ? Colors.teal : Colors.blueGrey,
                isDark: isDark,
              ),
              _buildTagChip(
                zhReady ? '중국어 ✓' : '중국어 미설치',
                color: zhReady ? Colors.teal : Colors.blueGrey,
                isDark: isDark,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  icon: _benchmarkRunning
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.speed, size: 16),
                  label: Text(
                    _benchmarkRunning ? '측정 중...' : '내 기기 속도 측정',
                    style: const TextStyle(fontSize: 12),
                  ),
                  onPressed: _benchmarkRunning ? null : _runLiveBenchmark,
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => _setTelemetryEnabled(!_telemetryEnabled),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
                  decoration: BoxDecoration(
                    color: (_telemetryEnabled ? Colors.teal : Colors.blueGrey)
                        .withValues(alpha: isDark ? 0.18 : 0.12),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _telemetryEnabled
                            ? Icons.volunteer_activism
                            : Icons.volunteer_activism_outlined,
                        size: 14,
                        color: _telemetryEnabled ? Colors.teal : Colors.blueGrey,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _telemetryEnabled ? '품질 개선 참여 중' : '품질 개선 미참여',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _telemetryEnabled ? Colors.teal : Colors.blueGrey,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildBundleProgressBanner(bool isDark, Color accent) {
    final prog = _bundleProgress;
    if (prog == null && _bundleError == null) return const SizedBox.shrink();

    if (prog != null) {
      final pct = (prog.overallProgress * 100).round();
      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF22222A) : Colors.grey.shade100,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '단계 ${prog.currentStepIndex}/${prog.totalSteps} · ${prog.stepLabel}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                  ),
                ),
                Text(
                  '$pct%',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            LinearProgressIndicator(
              value: prog.overallProgress > 0 ? prog.overallProgress : null,
            ),
            if (prog.detailMessage.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                prog.detailMessage,
                style: TextStyle(
                  fontSize: 11,
                  color: isDark ? Colors.white60 : Colors.black54,
                ),
              ),
            ],
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: Colors.redAccent.withValues(alpha: isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, size: 18, color: Colors.redAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _bundleError!,
              style: const TextStyle(fontSize: 11.5),
            ),
          ),
          if (_failedBundleTier != null)
            TextButton(
              onPressed: () => _runBundleInstall(
                _failedBundleTier!,
                includeEnOcr: _failedIncludeEn,
                includeZhOcr: _failedIncludeZh,
              ),
              child: const Text('다시 시도', style: TextStyle(fontSize: 12)),
            ),
        ],
      ),
    );
  }

  Widget _buildModelCard({
    required String id,
    required String title,
    required String subtitle,
    required bool installed,
    required VoidCallback onInstall,
    required VoidCallback onDelete,
    String? badge,
    Color? badgeColor,
  }) {
    final isDark = Settings.themeWhat.value;
    final accent = Settings.majorColor.value;
    final isBusy = _busy.contains(id) || _bundleProgress != null;
    final prog = _progress[id];
    final st = _statusText[id];
    final resolvedBadgeColor = badgeColor ?? accent;

    return Card(
      color: isDark ? const Color(0xFF22222A) : Colors.grey.shade100,
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              title,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (badge != null) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: resolvedBadgeColor.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                badge,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: resolvedBadgeColor,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: isDark ? Colors.white60 : Colors.black54,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (_busy.contains(id))
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  )
                else if (installed)
                  OutlinedButton(
                    onPressed: isBusy ? null : onDelete,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('삭제', style: TextStyle(fontSize: 12)),
                  )
                else
                  FilledButton(
                    onPressed: isBusy ? null : onInstall,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('설치', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
            if (_busy.contains(id) && prog != null) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: prog > 0 ? prog : null),
              if (st != null && st.isNotEmpty) ...[
                const SizedBox(height: 4),
                Text(
                  st,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.white70 : Colors.black54,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Settings.themeWhat.value;
    final accent = Settings.majorColor.value;
    final rec = TranslationModelCatalog.recommend(_capability);
    final t1Profile = TranslationModelCatalog.tier1Profile;
    final t2Profile = TranslationModelCatalog.tier2Profile;
    final availableBackends = _capability?.availableBackends;

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      children: [
        Center(
          child: Container(
            width: 38,
            height: 4,
            margin: const EdgeInsets.only(bottom: 12),
            decoration: BoxDecoration(
              color: isDark ? Colors.white24 : Colors.black26,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        const Text(
          '온디바이스 번역 모델 관리',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 10),
        if (_showTelemetryOptInStep) _buildTelemetryOptInCard(isDark, accent),
        if (!_hasAnyLlm)
          _buildOnboardingHeroCard(rec, isDark, accent)
        else
          _buildInstalledDashboardCard(rec, isDark, accent),
        _buildBundleProgressBanner(isDark, accent),
        const SizedBox(height: 12),
        ModelComparisonCard(
          deviceClass: rec.deviceClass,
          recommendedTier: rec.recommendedTier,
          isDark: isDark,
          accent: accent,
          measuredResults: _measuredBenchmarks,
        ),
        const SizedBox(height: 14),
        const Text(
          '번역 모델 (LLM · 검출기/일본어 OCR 자동 포함)',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        _buildModelCard(
          id: 'llama_tier1',
          title: t1Profile.displayName,
          subtitle:
              '일본어 · 영어 · 중국어 → 한국어 (${TranslationModelCatalog.formatBytesMb(t1Profile.sizeBytes)}, NPU/GPU/CPU)',
          badge: rec.recommendedTier == LlamaTier.tier1 ? '내 기기 추천' : '일·영·중 통합',
          installed: _tier1Installed,
          onInstall: () => _runBundleInstall(LlamaTier.tier1),
          onDelete: _onDeleteTier1Tap,
        ),
        _buildModelCard(
          id: 'llama_tier2',
          title: t2Profile.displayName,
          subtitle:
              '일본어 → 한국어 전용 (${TranslationModelCatalog.formatBytesMb(t2Profile.sizeBytes)}, 초고속 경량)',
          badge: rec.recommendedTier == LlamaTier.tier2 ? '내 기기 추천' : '일본어 전용',
          badgeColor:
              rec.recommendedTier == LlamaTier.tier2 ? accent : Colors.blueGrey,
          installed: _tier2Installed,
          onInstall: () => _runBundleInstall(LlamaTier.tier2),
          onDelete: () => _runAction(
            'llama_tier2',
            (_) => LlamaJaKoEngine.instance.deleteModel(LlamaTier.tier2),
          ),
        ),
        if (_tier1Installed && _tier2Installed) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(11),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF22222A) : Colors.grey.shade100,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '기본 일본어 번역 모델',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  children: [
                    ChoiceChip(
                      label: const Text('HY-MT1.5 (품질 우선)', style: TextStyle(fontSize: 11.5)),
                      selected: _tierOverride != LlamaTier.tier2,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => _setTierOverride(LlamaTier.tier1),
                    ),
                    ChoiceChip(
                      label: const Text('Qwen3 (속도 우선)', style: TextStyle(fontSize: 11.5)),
                      selected: _tierOverride == LlamaTier.tier2,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => _setTierOverride(LlamaTier.tier2),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '영어·중국어는 선택과 무관하게 항상 HY-MT1.5 1.6B로 자동 번역됩니다.',
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? Colors.white60 : Colors.black54,
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 6),
        const Text(
          '말풍선 검출 · OCR 언어 팩',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF22222A) : Colors.grey.shade100,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Icon(
                (_detInstalled && _jaOcrInstalled)
                    ? Icons.check_circle
                    : Icons.inventory_2_outlined,
                size: 18,
                color: (_detInstalled && _jaOcrInstalled) ? Colors.teal : accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '기본 필수 팩: YOLO 말풍선 검출기 + 일본어 OCR',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      (_detInstalled && _jaOcrInstalled)
                          ? '설치됨 (검출기 11.1 MB · 일본어 OCR 30 MB)'
                          : '번역 모델 설치 시 자동으로 함께 다운로드됩니다 (약 41.1 MB)',
                      style: TextStyle(
                        fontSize: 11,
                        color: isDark ? Colors.white60 : Colors.black54,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: isDark ? 0.16 : 0.14),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.info_outline,
                size: 16,
                color: isDark ? Colors.amberAccent : Colors.amber.shade900,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '영어·중국어 번역은 HY-MT1.5 1.6B 모델에서만 지원됩니다. (Qwen3는 일본어 전용)',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.amber.shade100 : Colors.amber.shade900,
                  ),
                ),
              ),
            ],
          ),
        ),
        _buildModelCard(
          id: PpOcrSpec.en.id,
          title: '영어 OCR (PP-OCRv5 EN)',
          subtitle: '영어 만화 대사 인식 (7.5 MB · 번역은 HY-MT1.5 필요)',
          badge: _tier1Installed ? '번역 가능' : 'HY-MT1.5 필요',
          badgeColor: _tier1Installed ? Colors.teal : Colors.amber.shade700,
          installed: _enOcrInstalled,
          onInstall: () => _onAdditionalOcrInstallTap(PpOcrSpec.en),
          onDelete: () => _runAction(
            PpOcrSpec.en.id,
            (_) => PpOcrV5Engine.instance.deleteModel(PpOcrSpec.en),
          ),
        ),
        _buildModelCard(
          id: PpOcrSpec.zh.id,
          title: '중국어 OCR (PP-OCRv5 Mobile ZH)',
          subtitle: '중국어 가로/세로 만화 대사 인식 (15.9 MB · 번역은 HY-MT1.5 필요)',
          badge: _tier1Installed ? '번역 가능' : 'HY-MT1.5 필요',
          badgeColor: _tier1Installed ? Colors.teal : Colors.amber.shade700,
          installed: _zhOcrInstalled,
          onInstall: () => _onAdditionalOcrInstallTap(PpOcrSpec.zh),
          onDelete: () => _runAction(
            PpOcrSpec.zh.id,
            (_) => PpOcrV5Engine.instance.deleteModel(PpOcrSpec.zh),
          ),
        ),
        const SizedBox(height: 4),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 4),
            title: const Text(
              '고급 설정 (추론 가속기 · 개별 파일 관리)',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '추론 가속기',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        for (final b in const [
                          (LlamaBackend.auto, '자동 (권장)'),
                          (LlamaBackend.htp, 'NPU (HTP)'),
                          (LlamaBackend.vulkan, 'GPU (Vulkan)'),
                          (LlamaBackend.cpu, 'CPU 전용'),
                        ])
                          ChoiceChip(
                            label: Text(b.$2, style: const TextStyle(fontSize: 12)),
                            selected: _backendOverride == b.$1,
                            visualDensity: VisualDensity.compact,
                            onSelected: (b.$1 == LlamaBackend.auto ||
                                    b.$1 == LlamaBackend.cpu ||
                                    availableBackends == null ||
                                    availableBackends.contains(b.$1))
                                ? (_) => _setBackend(b.$1)
                                : null,
                          ),
                      ],
                    ),
                    if (_hasAnyLlm) ...[
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: const Icon(Icons.verified_user_outlined, size: 15),
                            label: const Text(
                              'SHA-256 무결성 확인',
                              style: TextStyle(fontSize: 11.5),
                            ),
                            onPressed: _verifySha256,
                          ),
                          if (_shaVerifyMessage != null) ...[
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _shaVerifyMessage!,
                                style: TextStyle(
                                  fontSize: 11,
                                  color: isDark ? Colors.white70 : Colors.black54,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                    const SizedBox(height: 10),
                    _buildModelCard(
                      id: 'yolo_det',
                      title: 'YOLO 말풍선 검출기 (필수)',
                      subtitle: '모든 언어 공통 말풍선 박스 검출 (11.1 MB)',
                      badge: '필수',
                      installed: _detInstalled,
                      onInstall: () => _runAction(
                        'yolo_det',
                        (report) => ComicDetectorEngine.instance.downloadModel(
                          onProgress: (p) => report(p / 100.0, '다운로드 중 $p%'),
                        ),
                      ),
                      onDelete: _onDeleteDetectorTap,
                    ),
                    _buildModelCard(
                      id: 'ja_ocr',
                      title: '일본어 OCR (Manga-OCR NAR INT8)',
                      subtitle: '세로쓰기 일본어 만화 대사 인식 (30 MB)',
                      installed: _jaOcrInstalled,
                      onInstall: () => _runAction(
                        'ja_ocr',
                        (report) => MangaOcrNarEngine.instance.downloadModel(
                          onProgress: (p, msg) => report(p / 100.0, '$msg ($p%)'),
                        ),
                      ),
                      onDelete: () => _runAction(
                        'ja_ocr',
                        (_) => MangaOcrNarEngine.instance.deleteModel(),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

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
      initialChildSize: 0.78,
      maxChildSize: 0.94,
      minChildSize: 0.48,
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
        _diskSpace = widget.initialDiskSpaceForTest ?? _diskSpace;
        _telemetryEnabled =
            widget.initialTelemetryEnabledForTest ?? _telemetryEnabled;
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
        detailMessage: '',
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
                ? '참여해 주셔서 감사합니다. 설정 > 번역에서 언제든지 해제할 수 있어요.'
                : '참여하지 않도록 설정했어요. 설정 > 번역에서 언제든지 다시 참여할 수 있어요.',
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
        SnackBar(content: Text('측정 오류: $e')),
      );
    }
  }

  Future<void> _verifySha256() async {
    final tiers = <LlamaTier>[
      if (_tier1Installed) LlamaTier.tier1,
      if (_tier2Installed) LlamaTier.tier2,
    ];
    if (tiers.isEmpty) return;
    setState(() => _shaVerifyMessage = '무결성 확인 중...');
    final results = <String>[];
    for (final tier in tiers) {
      final info = await LlamaJaKoEngine.instance.inspectModel(
        tier,
        verifySha256: true,
      );
      final name = tier == LlamaTier.tier1 ? 'HY-MT' : 'Qwen3';
      results.add(info.sha256Verified == true ? '$name 정상' : '$name 확인 불가');
    }
    if (!mounted) return;
    setState(() => _shaVerifyMessage = results.join(' · '));
  }

  Future<void> _onAdditionalOcrInstallTap(PpOcrSpec spec) async {
    final langName = spec.id == PpOcrSpec.en.id ? '영어' : '중국어';
    if (_tier1Installed) {
      await _runAction(
        spec.id,
        (report) => PpOcrV5Engine.instance.downloadModel(
          spec,
          onProgress: (p) => report(p / 100.0, '$p%'),
        ),
      );
      return;
    }

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('$langName 번역은 HY-MT가 필요해요'),
        content: Text(
          '$langName OCR만 받으면 글자 인식만 되고 번역은 되지 않아요.\n고품질 번역 (HY-MT)과 함께 설치할까요?',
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
            child: Text('HY-MT + $langName 함께 설치'),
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
          onProgress: (p) => report(p / 100.0, '$p%'),
        ),
      );
    }
  }

  Future<void> _onDeleteTier1Tap() async {
    if (_enOcrInstalled || _zhOcrInstalled) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('고품질 번역 (HY-MT) 삭제'),
          content: const Text(
            'HY-MT를 삭제하면 영어·중국어 번역이 중단됩니다. 계속 삭제할까요?',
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
          title: const Text('말풍선 인식기 삭제'),
          content: const Text(
            '말풍선 인식기를 삭제하면 모든 언어의 번역이 동작하지 않습니다.',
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

  Widget _buildBadge(String text, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.20 : 0.12),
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
              Expanded(
                child: Text(
                  '설치 완료! 번역 품질 개선에 함께해 주시겠어요?',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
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
          const SizedBox(height: 5),
          Text(
            '번역 문장만 익명으로 전달되며, 작품·이미지·개인정보는 수집하지 않아요.',
            style: TextStyle(fontSize: 12, color: subColor),
          ),
          const SizedBox(height: 3),
          Text(
            '설정 > 번역에서 언제든지 참여하거나 해제할 수 있어요.',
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
                  onPressed: () =>
                      _setTelemetryEnabled(false, fromOptInStep: true),
                  child: const Text('지금은 안 함', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: FilledButton(
                  style: FilledButton.styleFrom(backgroundColor: accent),
                  onPressed: () =>
                      _setTelemetryEnabled(true, fromOptInStep: true),
                  child: const Text('참여하기', style: TextStyle(fontSize: 12)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderBanner(ModelRecommendation rec, bool isDark, Color accent) {
    final subColor = isDark ? Colors.white70 : Colors.black54;
    final hasSpaceIssue = _diskSpace != null && !_diskSpace!.hasEnoughSpace;

    if (!_hasAnyLlm) {
      return Container(
        padding: const EdgeInsets.all(13),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: accent.withValues(alpha: 0.30)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '내 기기에서는 ${rec.headline}',
              style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            Text(
              rec.rationale,
              style: TextStyle(fontSize: 12, color: subColor),
            ),
            if (hasSpaceIssue) ...[
              const SizedBox(height: 8),
              Text(
                '저장 공간이 부족해요 (필요 약 ${(_diskSpace!.requiredBytes / (1024 * 1024)).ceil()} MB'
                '${_diskSpace!.availableBytes != null ? ' / 남음 ${(_diskSpace!.availableBytes! / (1024 * 1024)).floor()} MB' : ''})',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: isDark ? Colors.orangeAccent : Colors.orange.shade900,
                ),
              ),
            ],
            const SizedBox(height: 11),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                ),
                onPressed: _bundleProgress == null
                    ? () => _runBundleInstall(rec.recommendedTier)
                    : null,
                child: Text(
                  '추천 모델로 바로 시작하기 (약 ${TranslationModelCatalog.formatBytesMb(rec.bundleTotalBytes)})',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final activeName = _tier1Installed && _tier2Installed
        ? (_tierOverride == LlamaTier.tier2 ? '빠른 번역 (Qwen3)' : '고품질 번역 (HY-MT)')
        : (_tier1Installed ? '고품질 번역 (HY-MT)' : '빠른 번역 (Qwen3)');
    final readyLangs = <String>[
      if (_detInstalled && _jaOcrInstalled) '일본어',
      if (_detInstalled && _enOcrInstalled && _tier1Installed) '영어',
      if (_detInstalled && _zhOcrInstalled && _tier1Installed) '중국어',
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.check_circle, size: 18, color: accent),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '사용 중: $activeName',
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  readyLangs.isEmpty
                      ? '번역 준비 필요'
                      : '${readyLangs.join(' · ')} 번역 가능',
                  style: TextStyle(fontSize: 11.5, color: subColor),
                ),
              ],
            ),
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
                    '설치 중 (${prog.currentStepIndex}/${prog.totalSteps}) · ${prog.stepLabel}',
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
          ],
        ),
      );
    }

    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.redAccent.withValues(alpha: isDark ? 0.18 : 0.10),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline, size: 17, color: Colors.redAccent),
          const SizedBox(width: 8),
          Expanded(
            child: Text(_bundleError!, style: const TextStyle(fontSize: 11.5)),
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

  Widget _buildModelChoiceCard({
    required String id,
    required String title,
    required String metaLine,
    required String comparisonLine,
    required bool installed,
    required VoidCallback onInstall,
    required VoidCallback onDelete,
    String? badge,
    Color? badgeColor,
  }) {
    final isDark = Settings.themeWhat.value;
    final accent = Settings.majorColor.value;
    final isBusy = _busy.contains(id) || _bundleProgress != null;
    final subColor = isDark ? Colors.white60 : Colors.black54;

    return Card(
      color: isDark ? const Color(0xFF22222A) : Colors.grey.shade100,
      margin: const EdgeInsets.only(bottom: 8),
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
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
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 6),
                        _buildBadge(badge, badgeColor ?? accent, isDark),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    metaLine,
                    style: TextStyle(fontSize: 11.5, color: subColor),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    comparisonLine,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : Colors.black87,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (_busy.contains(id))
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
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
      ),
    );
  }

  Widget _buildAdditionalOcrRow({
    required PpOcrSpec spec,
    required String label,
    required bool installed,
    required bool isDark,
    required Color accent,
  }) {
    final isBusy = _busy.contains(spec.id);
    final disabled = isBusy || _bundleProgress != null;
    final prog = _progress[spec.id];

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Text(
                      '$label (${spec.sizeLabel})',
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 6),
                    if (!_tier1Installed)
                      _buildBadge('HY-MT 필요', Colors.amber.shade700, isDark)
                    else if (installed)
                      _buildBadge('사용 가능', Colors.teal, isDark),
                  ],
                ),
              ),
              if (isBusy)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              else if (installed)
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: disabled
                      ? null
                      : () => _runAction(
                            spec.id,
                            (_) => PpOcrV5Engine.instance.deleteModel(spec),
                          ),
                  child: const Text('삭제', style: TextStyle(fontSize: 12)),
                )
              else
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: disabled ? null : () => _onAdditionalOcrInstallTap(spec),
                  child: const Text('설치', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ),
        if (isBusy && prog != null)
          LinearProgressIndicator(value: prog > 0 ? prog : null),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Settings.themeWhat.value;
    final accent = Settings.majorColor.value;
    final subColor = isDark ? Colors.white60 : Colors.black54;

    final rec = TranslationModelCatalog.recommend(_capability);
    final delta = TranslationModelCatalog.compareForDevice(rec.deviceClass);
    final t1 = TranslationModelCatalog.tier1Profile;
    final t2 = TranslationModelCatalog.tier2Profile;
    final qualityPct =
        t2.chrfPp > 0 ? ((delta.chrfPpDiff / t2.chrfPp) * 100).round() : 10;
    final availableBackends = _capability?.availableBackends;

    return ListView(
      controller: widget.scrollController,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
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
        _buildHeaderBanner(rec, isDark, accent),
        _buildBundleProgressBanner(isDark, accent),
        const SizedBox(height: 14),
        const Text(
          '번역 모델 선택',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        _buildModelChoiceCard(
          id: 'llama_tier1',
          title: t1.displayName,
          metaLine:
              '일·영·중 지원 · ${TranslationModelCatalog.formatBytesMb(t1.sizeBytes)} · 평균 ${delta.hymtOutputTokPerSec.toStringAsFixed(0)} 토큰/초',
          comparisonLine: '번역 품질 약 +$qualityPct% 더 자연스러움 (장문·문맥 우수)',
          badge: rec.recommendedTier == LlamaTier.tier1 ? '내 기기 추천' : null,
          installed: _tier1Installed,
          onInstall: () => _runBundleInstall(LlamaTier.tier1),
          onDelete: _onDeleteTier1Tap,
        ),
        _buildModelChoiceCard(
          id: 'llama_tier2',
          title: t2.displayName,
          metaLine:
              '일본어 전용 · ${TranslationModelCatalog.formatBytesMb(t2.sizeBytes)} · 평균 ${delta.qwenOutputTokPerSec.toStringAsFixed(0)} 토큰/초',
          comparisonLine:
              '출력 +${delta.outputTokPerSecDiff.toStringAsFixed(0)} 토큰/초 (약 ${delta.speedRatio.toStringAsFixed(1)}배 빠름)',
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
        Padding(
          padding: const EdgeInsets.only(left: 2, bottom: 12),
          child: Text(
            '설치 시 말풍선 인식과 일본어 읽기가 자동으로 함께 설치돼요.',
            style: TextStyle(fontSize: 11.5, color: subColor),
          ),
        ),
        const Text(
          '추가 언어 읽기 (선택)',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF22222A) : Colors.grey.shade100,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.info_outline,
                    size: 14,
                    color: isDark ? Colors.amberAccent : Colors.amber.shade900,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '영어·중국어 번역은 고품질 번역 (HY-MT)에서만 지원돼요.',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.amber.shade100 : Colors.amber.shade900,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              _buildAdditionalOcrRow(
                spec: PpOcrSpec.en,
                label: '영어 OCR',
                installed: _enOcrInstalled,
                isDark: isDark,
                accent: accent,
              ),
              Divider(
                height: 8,
                color: isDark ? Colors.white10 : Colors.black12,
              ),
              _buildAdditionalOcrRow(
                spec: PpOcrSpec.zh,
                label: '중국어 OCR',
                installed: _zhOcrInstalled,
                isDark: isDark,
                accent: accent,
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(top: 6),
            title: Text(
              '고급 설정 및 상세 비교',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: subColor,
              ),
            ),
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_capability != null) ...[
                      Text(
                        _capability!.diagnosticsSummary,
                        style: TextStyle(fontSize: 11, color: subColor),
                      ),
                      const SizedBox(height: 10),
                    ],
                    ModelComparisonCard(
                      deviceClass: rec.deviceClass,
                      recommendedTier: rec.recommendedTier,
                      isDark: isDark,
                      accent: accent,
                      measuredResults: _measuredBenchmarks,
                    ),
                    if (_tier1Installed && _tier2Installed) ...[
                      const SizedBox(height: 12),
                      const Text(
                        '기본 일본어 번역 모델',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        children: [
                          ChoiceChip(
                            label: const Text('HY-MT (품질)', style: TextStyle(fontSize: 11.5)),
                            selected: _tierOverride != LlamaTier.tier2,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => _setTierOverride(LlamaTier.tier1),
                          ),
                          ChoiceChip(
                            label: const Text('Qwen3 (속도)', style: TextStyle(fontSize: 11.5)),
                            selected: _tierOverride == LlamaTier.tier2,
                            visualDensity: VisualDensity.compact,
                            onSelected: (_) => _setTierOverride(LlamaTier.tier2),
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 12),
                    const Text(
                      '추론 가속기',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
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
                            label: Text(b.$2, style: const TextStyle(fontSize: 11.5)),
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
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            icon: _benchmarkRunning
                                ? const SizedBox(
                                    width: 13,
                                    height: 13,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.speed, size: 15),
                            label: Text(
                              _benchmarkRunning ? '측정 중...' : '내 기기 속도 측정',
                              style: const TextStyle(fontSize: 11.5),
                            ),
                            onPressed: _benchmarkRunning ? null : _runLiveBenchmark,
                          ),
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: _verifySha256,
                            child: const Text(
                              '파일 무결성 확인',
                              style: TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ],
                      ),
                      if (_shaVerifyMessage != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          _shaVerifyMessage!,
                          style: TextStyle(fontSize: 11, color: subColor),
                        ),
                      ],
                    ],
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            '기본 팩: 말풍선 인식(11.1 MB) · 일본어 OCR(30 MB)',
                            style: TextStyle(fontSize: 11.5, color: subColor),
                          ),
                        ),
                        if (_detInstalled)
                          TextButton(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.redAccent,
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: _onDeleteDetectorTap,
                            child: const Text('인식기 삭제', style: TextStyle(fontSize: 11.5)),
                          ),
                      ],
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

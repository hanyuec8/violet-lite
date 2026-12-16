// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:violet/component/translation/comic_detector_engine.dart';
import 'package:violet/component/translation/ja_short_cache.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/manga_ocr_nar_engine.dart';
import 'package:violet/component/translation/translation_bundle_installer.dart';
import 'package:violet/component/translation/translation_model_catalog.dart';
import 'package:violet/component/translation/translation_telemetry.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';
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

  bool get hasAnyLlm => tier2;
  bool get hasCoreVision => det && jaOcr;

  int get estimatedInstalledBytes =>
      (det ? TranslationModelCatalog.detectorSizeBytes : 0) +
      (jaOcr ? TranslationModelCatalog.jaOcrSizeBytes : 0) +
      (tier2 ? LlamaCatalogSpec.tier2.estimatedSizeBytes : 0);
}

Future<void> showTranslationModelManagerSheet({
  required BuildContext context,
  VoidCallback? onUpdated,
  bool autoStartInstall = false,
  LlamaModelUpdateInfo? pendingUpdateInfo,
  bool autoStartUpdate = false,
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
      initialChildSize: 0.62,
      maxChildSize: 0.90,
      minChildSize: 0.42,
      builder: (_, scrollCtrl) => TranslationModelManagerSheetBody(
        scrollController: scrollCtrl,
        onUpdated: onUpdated,
        autoStartInstall: autoStartInstall,
        pendingUpdateInfo: pendingUpdateInfo,
        autoStartUpdate: autoStartUpdate,
      ),
    ),
  );
}

Widget _buildTelemetryDialogRow({
  required IconData icon,
  required String title,
  required String body,
  required Color accent,
  required Color titleColor,
  required Color bodyColor,
}) {
  return Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 1),
          child: Icon(icon, size: 17, color: accent),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: titleColor,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                body,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: bodyColor,
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

Future<bool?> showTelemetryOptInDialog(BuildContext context) {
  final isDark = Settings.themeWhat.value;
  final major = Settings.majorColor.value;
  final accent = isDark ? Color.lerp(major, Colors.white, 0.35)! : major;
  final titleColor = isDark ? Colors.white : Colors.black87;
  final bodyColor = isDark ? Colors.white.withValues(alpha: 0.82) : Colors.black87;
  final subColor = isDark ? Colors.white70 : Colors.black54;

  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: isDark ? const Color(0xFF1C1C24) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accent.withValues(alpha: 0.35)),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
      actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: major.withValues(alpha: isDark ? 0.28 : 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(Icons.cloud_upload_outlined, size: 18, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '번역 품질 개선 참여 (익명)',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: titleColor,
              ),
            ),
          ),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '더 자연스러운 만화 번역을 위해 익명 번역 데이터를 수집할까요?',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: subColor),
            ),
            const SizedBox(height: 14),
            _buildTelemetryDialogRow(
              icon: Icons.description_outlined,
              title: '전송되는 정보',
              body: '대사 원문, 번역 결과, 기기 모델, 번역 모델 정보만 전송합니다.',
              accent: accent,
              titleColor: titleColor,
              bodyColor: bodyColor,
            ),
            _buildTelemetryDialogRow(
              icon: Icons.lock_outline_rounded,
              title: '수집하지 않는 정보',
              body: '작품 ID, 페이지 이미지, 개인정보는 절대 수집하지 않습니다.',
              accent: accent,
              titleColor: titleColor,
              bodyColor: bodyColor,
            ),
            _buildTelemetryDialogRow(
              icon: Icons.settings_outlined,
              title: '언제든 변경 가능',
              body: '설정 > 번역에서 참여 여부를 언제든지 바꿀 수 있습니다.',
              accent: accent,
              titleColor: titleColor,
              bodyColor: bodyColor,
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(foregroundColor: subColor),
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('건너뛰기'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: major,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text(
            '참여하기',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

class TranslationModelManagerSheetBody extends StatefulWidget {
  final ScrollController? scrollController;
  final VoidCallback? onUpdated;
  final bool autoStartInstall;
  final LlamaModelUpdateInfo? pendingUpdateInfo;
  final bool autoStartUpdate;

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
    this.autoStartInstall = false,
    this.pendingUpdateInfo,
    this.autoStartUpdate = false,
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
  DiskSpaceStatus? _diskSpace;

  bool _detInstalled = false;
  bool _jaOcrInstalled = false;
  bool _tier2Installed = false;
  LlamaModelManifest? _localManifest;
  LlamaModelUpdateInfo? _pendingUpdateInfo;
  Future<void> Function()? _pendingRetryAction;

  bool _telemetryEnabled = false;
  bool _telemetryPromptDismissed = false;

  final Map<String, double> _progress = {};
  final Map<String, String> _statusText = {};
  final Set<String> _busy = {};

  BundleInstallProgress? _bundleProgress;
  String? _bundleError;

  TranslationBundleInstaller get _bundleInstaller =>
      widget.bundleInstallerForTest ?? const TranslationBundleInstaller();

  int get _bundleTotalBytes =>
      TranslationModelCatalog.detectorSizeBytes +
      TranslationModelCatalog.jaOcrSizeBytes +
      LlamaCatalogSpec.tier2.estimatedSizeBytes;

  @override
  void initState() {
    super.initState();
    if (widget.initialInstalledStateForTest != null) {
      _applySnapshot(widget.initialInstalledStateForTest!);
    }
    if (widget.initialDiskSpaceForTest != null) {
      _diskSpace = widget.initialDiskSpaceForTest;
    }
    if (widget.initialTelemetryEnabledForTest != null) {
      _telemetryEnabled = widget.initialTelemetryEnabledForTest!;
    }
    _pendingUpdateInfo = widget.pendingUpdateInfo;
    unawaited(_initAndMaybeAutoInstall());
  }

  Future<void> _initAndMaybeAutoInstall() async {
    await _refreshState();
    if (!mounted) return;
    if (widget.autoStartUpdate && (_pendingUpdateInfo?.hasUpdate ?? false)) {
      await _runModelUpdate();
      return;
    }
    if (!widget.autoStartInstall) return;
    final allReady = _detInstalled && _jaOcrInstalled && _tier2Installed;
    if (!allReady) {
      await _runBundleInstall();
    }
  }

  void _applySnapshot(TranslationInstalledSnapshot snap) {
    _detInstalled = snap.det;
    _jaOcrInstalled = snap.jaOcr;
    _tier2Installed = snap.tier2;
  }

  Future<void> _refreshState() async {
    final isTestInjected = widget.initialInstalledStateForTest != null;
    if (isTestInjected) {
      if (!mounted) return;
      setState(() {
        _diskSpace = widget.initialDiskSpaceForTest ?? _diskSpace;
        _telemetryEnabled =
            widget.initialTelemetryEnabledForTest ?? _telemetryEnabled;
      });
      return;
    }

    final llama = LlamaJaKoEngine.instance;
    try {
      await llama.ensureSettingsLoaded();
      if (llama.tierOverride != LlamaTier.tier2) {
        await llama.setTierOverride(LlamaTier.tier2);
      }
      if (llama.backendOverride != LlamaBackend.auto) {
        await llama.setBackendOverride(LlamaBackend.auto);
      }
    } catch (_) {}

    await TranslationTelemetryService.instance.ensureLoaded();

    final det = await ComicDetectorEngine.instance.isInstalled();
    final jaOcr = await MangaOcrNarEngine.instance.isInstalled();
    final t2Info = await llama.inspectModel(LlamaTier.tier2);
    final t2 = t2Info.isInstalled;

    DiskSpaceStatus? space = widget.initialDiskSpaceForTest;
    if (space == null) {
      try {
        space = await llama.checkDiskSpaceForSize(_bundleTotalBytes);
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _diskSpace = space;
      _detInstalled = det;
      _jaOcrInstalled = jaOcr;
      _tier2Installed = t2;
      _localManifest = t2Info.manifest;
      _telemetryEnabled = TranslationTelemetryService.instance.enabled;
    });

    if (t2 && _pendingUpdateInfo == null && !widget.autoStartUpdate) {
      unawaited(_checkRemoteModelUpdate());
    }
  }

  Future<void> _checkRemoteModelUpdate() async {
    final info = await LlamaJaKoEngine.instance.checkModelUpdate(
      tier: LlamaTier.tier2,
      forceCheck: true,
    );
    if (!mounted || info == null || !info.hasUpdate) return;
    setState(() => _pendingUpdateInfo = info);
  }

  Future<void> _runModelUpdate() async {
    final info = _pendingUpdateInfo;
    if (info == null || _bundleProgress != null) return;
    setState(() {
      _bundleError = null;
      _pendingRetryAction = _runModelUpdate;
      _bundleProgress = BundleInstallProgress(
        overallProgress: 0.0,
        currentStepIndex: 1,
        totalSteps: 1,
        currentComponent: BundleComponentId.llamaTier2,
        stepLabel: '번역 모델 업데이트 (${info.remoteManifest.modelId})',
        detailMessage: '업데이트 준비 중...',
        completedComponents: const [],
      );
    });

    try {
      await LlamaJaKoEngine.instance.updateInstalledModel(
        updateInfo: info,
        onProgress: (p) {
          if (!mounted) return;
          setState(() {
            _bundleProgress = BundleInstallProgress(
              overallProgress: (p.percent / 100.0).clamp(0.0, 1.0),
              currentStepIndex: 1,
              totalSteps: 1,
              currentComponent: BundleComponentId.llamaTier2,
              stepLabel: '번역 모델 업데이트 (${info.remoteManifest.modelId})',
              detailMessage: p.message,
              completedComponents: const [],
            );
          });
        },
      );
      await JaShortUtteranceCache.instance.clear();
      PipelineService.instance.clearCache();
      widget.onUpdated?.call();
      if (!mounted) return;
      setState(() {
        _pendingUpdateInfo = null;
        _bundleProgress = null;
        _pendingRetryAction = null;
      });
      await _refreshState();
    } on InsufficientDiskSpaceException catch (e) {
      if (!mounted) return;
      setState(() {
        _bundleProgress = null;
        _bundleError = e.toString();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _bundleProgress = null;
        _bundleError = '모델 업데이트 오류: $e';
      });
    }
  }

  Future<void> _runBundleInstall() async {
    if (_bundleProgress != null) return;
    final wasFirstTime = !_tier2Installed;

    setState(() {
      _bundleError = null;
      _pendingRetryAction = _runBundleInstall;
      _bundleProgress = const BundleInstallProgress(
        overallProgress: 0.0,
        currentStepIndex: 1,
        totalSteps: 3,
        currentComponent: BundleComponentId.yoloDetector,
        stepLabel: '설치 준비 중',
        detailMessage: '',
        completedComponents: [],
      );
    });

    final steps = widget.bundleStepsBuilderForTest != null
        ? widget.bundleStepsBuilderForTest!(
            LlamaTier.tier2,
            includeEnOcr: false,
            includeZhOcr: false,
          )
        : TranslationBundleInstaller.buildDefaultBundleSteps(
            LlamaTier.tier2,
            includeEnOcr: false,
            includeZhOcr: false,
          );

    try {
      await _bundleInstaller.installSteps(
        steps: steps,
        onProgress: (p) {
          if (!mounted) return;
          setState(() => _bundleProgress = p);
        },
      );
      if (widget.initialInstalledStateForTest == null) {
        await LlamaJaKoEngine.instance.setTierOverride(LlamaTier.tier2);
        await LlamaJaKoEngine.instance.setBackendOverride(LlamaBackend.auto);
      }
      PipelineService.instance.clearCache();
      widget.onUpdated?.call();

      if (widget.initialInstalledStateForTest != null) {
        if (!mounted) return;
        final shouldPrompt =
            wasFirstTime && !_telemetryEnabled && !_telemetryPromptDismissed;
        setState(() {
          _detInstalled = true;
          _jaOcrInstalled = true;
          _tier2Installed = true;
          _bundleProgress = null;
        });
        if (shouldPrompt) {
          await _promptTelemetryOptInDialog();
        }
      } else {
        await _refreshState();
        if (!mounted) return;
        final shouldPrompt = wasFirstTime &&
            _tier2Installed &&
            !_telemetryEnabled &&
            !_telemetryPromptDismissed;
        setState(() {
          _bundleProgress = null;
        });
        if (shouldPrompt) {
          await _promptTelemetryOptInDialog();
        }
      }
    } on BundleInstallException catch (e) {
      if (widget.initialInstalledStateForTest == null) {
        await _refreshState();
      }
      if (!mounted) return;
      setState(() {
        _bundleProgress = null;
        _bundleError = e.toString();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _bundleProgress = null;
        _bundleError = '설치 오류: $e';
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

  Future<void> _setTelemetryOptIn(bool enabled) async {
    if (widget.onTelemetryToggleForTest != null) {
      await widget.onTelemetryToggleForTest!(enabled);
    } else {
      await TranslationTelemetryService.instance.updateSettings(enabled: enabled);
    }
    if (!mounted) return;
    setState(() {
      _telemetryEnabled = enabled;
      _telemetryPromptDismissed = true;
    });
    widget.onUpdated?.call();
  }

  Future<void> _promptTelemetryOptInDialog() async {
    if (!mounted) return;
    _telemetryPromptDismissed = true;
    final choice = await showTelemetryOptInDialog(context);
    if (!mounted || choice == null) return;
    await _setTelemetryOptIn(choice);
  }

  Widget _buildBadge(String text, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }

  Widget _buildOnboardingOrStatusBanner(bool isDark, Color accent) {
    final subColor = isDark ? Colors.white70 : Colors.black54;
    final hasSpaceIssue = _diskSpace != null && !_diskSpace!.hasEnoughSpace;

    if (!_tier2Installed) {
      return Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(color: accent.withValues(alpha: 0.30)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '일본어 만화 오프라인 번역',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 5),
            Text(
              'Qwen3 0.47B 번역 모델과 말풍선 인식·일본어 읽기가 한 번에 설치되며, '
              '기기 하드웨어(NPU/GPU/CPU)에 맞춰 자동 가속됩니다.',
              style: TextStyle(fontSize: 12, color: subColor, height: 1.4),
            ),
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.black.withValues(alpha: 0.25)
                    : Colors.white.withValues(alpha: 0.7),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(
                '• 성능: 플래그십 NPU 기준 페이지당 약 1.2초(CPU 약 1.7초), RAM 약 400~750 MB\n'
                '• 주의: 일본어 전용 · 경량 모델 특성상 일부 오역 및 연속 사용 시 발열 발생 가능',
                style: TextStyle(fontSize: 11, color: subColor, height: 1.45),
              ),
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
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: _bundleProgress == null ? _runBundleInstall : null,
                child: Text(
                  '번역 모델 설치하고 시작하기 (약 ${TranslationModelCatalog.formatBytesMb(_bundleTotalBytes)})',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }

    final visionReady = _detInstalled && _jaOcrInstalled;
    final hasModelUpdate = _pendingUpdateInfo?.hasUpdate ?? false;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(
            hasModelUpdate
                ? Icons.system_update_rounded
                : (visionReady ? Icons.check_circle : Icons.info_outline),
            size: 18,
            color: accent,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasModelUpdate
                      ? '새 번역 모델 업데이트 있음 (${_pendingUpdateInfo!.remoteManifest.modelId})'
                      : (visionReady ? '일본어 번역 준비 완료' : '말풍선·일본어 OCR 추가 설치 필요'),
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 2),
                Text(
                  'Qwen3 0.47B · 자동 가속 (NPU/GPU/CPU)',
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

    final subColor = isDark ? Colors.white70 : Colors.black54;
    if (_bundleError != null) {
      return Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: Colors.redAccent.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.redAccent.withValues(alpha: 0.35)),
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
            TextButton(
              onPressed: _pendingRetryAction ?? _runBundleInstall,
              child: const Text('다시 시도'),
            ),
          ],
        ),
      );
    }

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
                  '설치 중 (${prog!.currentStepIndex}/${prog.totalSteps}) · ${prog.stepLabel}',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
              ),
              Text(
                '${(prog.overallProgress * 100).round()}%',
                style: TextStyle(fontSize: 12, color: accent, fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 6),
          LinearProgressIndicator(value: prog.overallProgress),
          if (prog.detailMessage.isNotEmpty) ...[
            const SizedBox(height: 5),
            Text(
              prog.detailMessage,
              style: TextStyle(fontSize: 11, color: subColor),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildSingleModelCard(bool isDark, Color accent) {
    final spec = LlamaCatalogSpec.tier2;
    final subColor = isDark ? Colors.white70 : Colors.black54;
    final busy = _busy.contains('llama_tier2') || _bundleProgress != null;
    final hasUpdate = _tier2Installed && (_pendingUpdateInfo?.hasUpdate ?? false);
    final titleLabel = _localManifest != null
        ? 'Qwen3 0.47B (${_localManifest!.modelId})'
        : 'Qwen3 0.47B (32K · v3-dpo Q4_0)';

    return Card(
      color: isDark ? const Color(0xFF22222A) : Colors.grey.shade100,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: _tier2Installed
              ? accent.withValues(alpha: 0.45)
              : Colors.transparent,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 11, 12, 11),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    titleLabel,
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
                  ),
                ),
                _buildBadge(
                  hasUpdate ? '업데이트 있음' : (_tier2Installed ? '설치됨' : '미설치'),
                  _tier2Installed ? accent : Colors.blueGrey,
                  isDark,
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '일본어 만화 전용 · ${TranslationModelCatalog.formatBytesMb(spec.estimatedSizeBytes)} · 말풍선 인식 & 일본어 OCR 포함',
              style: TextStyle(fontSize: 11.5, color: subColor),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                _buildComponentChip('번역 LLM', _tier2Installed, isDark, accent),
                const SizedBox(width: 6),
                _buildComponentChip('말풍선 인식', _detInstalled, isDark, accent),
                const SizedBox(width: 6),
                _buildComponentChip('일본어 OCR', _jaOcrInstalled, isDark, accent),
                const Spacer(),
                if (_tier2Installed) ...[
                  if (hasUpdate) ...[
                    FilledButton.tonal(
                      onPressed: busy ? null : _runModelUpdate,
                      child: const Text('업데이트', style: TextStyle(fontSize: 12)),
                    ),
                    const SizedBox(width: 4),
                  ],
                  TextButton(
                    onPressed: busy
                        ? null
                        : () => _runAction(
                              'llama_tier2',
                              (_) async {
                                await LlamaJaKoEngine.instance
                                    .deleteModel(LlamaTier.tier2);
                                await ComicDetectorEngine.instance.deleteModel();
                                await MangaOcrNarEngine.instance.deleteModel();
                                await Settings.autoTranslate.setValue(false);
                              },
                            ),
                    child: const Text(
                      '삭제',
                      style: TextStyle(color: Colors.redAccent, fontSize: 12),
                    ),
                  ),
                ] else
                  FilledButton.tonal(
                    onPressed: busy ? null : _runBundleInstall,
                    child: const Text('설치', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildComponentChip(String label, bool ok, bool isDark, Color accent) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: ok
            ? accent.withValues(alpha: isDark ? 0.16 : 0.10)
            : (isDark ? Colors.white10 : Colors.black.withValues(alpha: 0.05)),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          color: ok ? accent : (isDark ? Colors.white54 : Colors.black45),
          fontWeight: ok ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final major = Settings.majorColor.value;
    final accent = isDark ? Color.lerp(major, Colors.white, 0.35)! : major;

    return SafeArea(
      child: ListView(
        controller: widget.scrollController,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  '온디바이스 번역 모델 관리',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _buildOnboardingOrStatusBanner(isDark, accent),
          _buildBundleProgressBanner(isDark, accent),
          const SizedBox(height: 14),
          const Text(
            '설치 구성',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          _buildSingleModelCard(isDark, accent),
        ],
      ),
    );
  }
}

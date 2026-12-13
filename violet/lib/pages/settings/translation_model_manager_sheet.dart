// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:violet/component/translation/comic_detector_engine.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/manga_ocr_nar_engine.dart';
import 'package:violet/component/translation/ppocr_v5_engine.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';
import 'package:violet/settings/settings.dart';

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
      initialChildSize: 0.82,
      maxChildSize: 0.94,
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

  const TranslationModelManagerSheetBody({
    super.key,
    this.scrollController,
    this.onUpdated,
    this.initialCapabilityForTest,
  });

  @override
  State<TranslationModelManagerSheetBody> createState() =>
      _TranslationModelManagerSheetBodyState();
}

class _TranslationModelManagerSheetBodyState
    extends State<TranslationModelManagerSheetBody> {
  DeviceCapabilityReport? _capability;
  LlamaBackend _backendOverride = LlamaBackend.auto;
  bool _detInstalled = false;
  bool _jaOcrInstalled = false;
  bool _enOcrInstalled = false;
  bool _zhOcrInstalled = false;
  bool _tier1Installed = false;
  bool _tier2Installed = false;

  final Map<String, double> _progress = {};
  final Map<String, String> _statusText = {};
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _capability = widget.initialCapabilityForTest;
    unawaited(_refreshState());
  }

  Future<void> _refreshState() async {
    final llama = LlamaJaKoEngine.instance;
    await llama.ensureSettingsLoaded();
    DeviceCapabilityReport? cap = widget.initialCapabilityForTest;
    if (cap == null) {
      try {
        cap = await llama.detectDeviceCapability();
      } catch (_) {}
    }

    final det = await ComicDetectorEngine.instance.isInstalled();
    final jaOcr = await MangaOcrNarEngine.instance.isInstalled();
    final enOcr = await PpOcrV5Engine.instance.isInstalled(PpOcrSpec.en);
    final zhOcr = await PpOcrV5Engine.instance.isInstalled(PpOcrSpec.zh);
    final t1 = await llama.isTierInstalled(LlamaTier.tier1);
    final t2 = await llama.isTierInstalled(LlamaTier.tier2);

    if (!mounted) return;
    setState(() {
      _capability = cap;
      _backendOverride = llama.backendOverride;
      _detInstalled = det;
      _jaOcrInstalled = jaOcr;
      _enOcrInstalled = enOcr;
      _zhOcrInstalled = zhOcr;
      _tier1Installed = t1;
      _tier2Installed = t2;
    });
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
          SnackBar(content: Text('다운로드 오류: $e')),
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

  Future<void> _setBackend(LlamaBackend backend) async {
    final llama = LlamaJaKoEngine.instance;
    await llama.unloadModel();
    await llama.setBackendOverride(backend);
    PipelineService.instance.clearCache();
    widget.onUpdated?.call();
    if (!mounted) return;
    setState(() => _backendOverride = backend);
  }

  Widget _buildModelCard({
    required String id,
    required String title,
    required String subtitle,
    required bool installed,
    required Future<void> Function(void Function(double, String) report) onDownload,
    required Future<void> Function() onDelete,
    String? badge,
  }) {
    final isDark = Settings.themeWhat.value;
    final accent = Settings.majorColor.value;
    final isBusy = _busy.contains(id);
    final prog = _progress[id];
    final st = _statusText[id];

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
                                fontSize: 14,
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
                                color: accent.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                badge,
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: accent,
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
                if (isBusy)
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.2),
                  )
                else if (installed)
                  OutlinedButton(
                    onPressed: () => _runAction(id, (_) => onDelete()),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.redAccent,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('삭제', style: TextStyle(fontSize: 12)),
                  )
                else
                  FilledButton(
                    onPressed: () => _runAction(id, onDownload),
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      visualDensity: VisualDensity.compact,
                    ),
                    child: const Text('설치', style: TextStyle(fontSize: 12)),
                  ),
              ],
            ),
            if (isBusy && prog != null) ...[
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
    final cap = _capability;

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
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            cap?.diagnosticsSummary ?? '기기 가속기 진단 중...',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? Colors.white : Colors.black87,
            ),
          ),
        ),
        const SizedBox(height: 12),
        const Text(
          '추론 가속기',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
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
                onSelected: (_) => _setBackend(b.$1),
              ),
          ],
        ),
        const SizedBox(height: 14),
        const Text(
          '번역 모델 (LLM)',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        _buildModelCard(
          id: 'llama_tier1',
          title: 'HY-MT1.5 1.6B (통합 번역)',
          subtitle: '일본어 · 영어 · 중국어 → 한국어 (~1.16 GB, NPU/CPU)',
          badge: '권장',
          installed: _tier1Installed,
          onDownload: (report) {
            final spec = LlamaCatalogSpec.forTier(LlamaTier.tier1);
            return LlamaJaKoEngine.instance.downloadFromManifestUrl(
              manifestUrl: spec.defaultManifestUrl!,
              fallbackManifestUrl: spec.fallbackManifestUrl,
              onProgress: (p) => report(p.percent / 100.0, p.message),
            );
          },
          onDelete: () => LlamaJaKoEngine.instance.deleteModel(LlamaTier.tier1),
        ),
        _buildModelCard(
          id: 'llama_tier2',
          title: 'Qwen3 0.47B (일본어 고속 경량)',
          subtitle: '일본어 → 한국어 전용 (~340 MB, 저사양/초고속)',
          installed: _tier2Installed,
          onDownload: (report) {
            final spec = LlamaCatalogSpec.forTier(LlamaTier.tier2);
            return LlamaJaKoEngine.instance.downloadFromManifestUrl(
              manifestUrl: spec.defaultManifestUrl!,
              fallbackManifestUrl: spec.fallbackManifestUrl,
              onProgress: (p) => report(p.percent / 100.0, p.message),
            );
          },
          onDelete: () => LlamaJaKoEngine.instance.deleteModel(LlamaTier.tier2),
        ),
        const SizedBox(height: 10),
        const Text(
          '말풍선 검출 · OCR 모델',
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 6),
        _buildModelCard(
          id: 'yolo_det',
          title: 'YOLO 말풍선 검출기 (필수)',
          subtitle: '모든 언어 공통 말풍선 박스 검출 (~12 MB)',
          badge: '필수',
          installed: _detInstalled,
          onDownload: (report) => ComicDetectorEngine.instance.downloadModel(
            onProgress: (p) => report(p / 100.0, '다운로드 중 $p%'),
          ),
          onDelete: () => ComicDetectorEngine.instance.deleteModel(),
        ),
        _buildModelCard(
          id: 'ja_ocr',
          title: '일본어 OCR (Manga-OCR NAR INT8)',
          subtitle: '세로쓰기 일본어 만화 대사 인식 (~30 MB)',
          installed: _jaOcrInstalled,
          onDownload: (report) => MangaOcrNarEngine.instance.downloadModel(
            onProgress: (p, msg) => report(p / 100.0, '$msg ($p%)'),
          ),
          onDelete: () => MangaOcrNarEngine.instance.deleteModel(),
        ),
        _buildModelCard(
          id: 'en_ocr',
          title: '영어 OCR (PP-OCRv5 EN)',
          subtitle: '영어 만화 대사 인식 (7.5 MB)',
          installed: _enOcrInstalled,
          onDownload: (report) => PpOcrV5Engine.instance.downloadModel(
            PpOcrSpec.en,
            onProgress: (p) => report(p / 100.0, '다운로드 중 $p%'),
          ),
          onDelete: () => PpOcrV5Engine.instance.deleteModel(PpOcrSpec.en),
        ),
        _buildModelCard(
          id: 'zh_ocr',
          title: '중국어 OCR (PP-OCRv5 Mobile ZH)',
          subtitle: '중국어 가로/세로 만화 대사 인식 (15.9 MB)',
          installed: _zhOcrInstalled,
          onDownload: (report) => PpOcrV5Engine.instance.downloadModel(
            PpOcrSpec.zh,
            onProgress: (p) => report(p / 100.0, '다운로드 중 $p%'),
          ),
          onDelete: () => PpOcrV5Engine.instance.deleteModel(PpOcrSpec.zh),
        ),
      ],
    );
  }
}

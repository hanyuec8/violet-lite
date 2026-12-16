// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'package:flutter/material.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:violet/component/translation/comic_detector_engine.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/manga_ocr_nar_engine.dart';
import 'package:violet/component/translation/translation_model_catalog.dart';
import 'package:violet/component/translation/translation_telemetry.dart';
import 'package:violet/pages/settings/settings_widgets.dart';
import 'package:violet/pages/settings/translation_model_manager_sheet.dart';
import 'package:violet/settings/settings.dart';

String buildTranslationModelSummaryLabel({
  bool tier1 = false,
  required bool tier2,
  required bool det,
  required bool jaOcr,
  bool enOcr = false,
  bool zhOcr = false,
  bool hasModelUpdate = false,
}) {
  if (!tier2) {
    return '미설치 · 탭하여 일본어 번역 모델 설치';
  }
  if (!det || !jaOcr) {
    return 'Qwen3 0.47B · 말풍선 검출기/OCR 설치 필요';
  }
  if (hasModelUpdate) {
    return 'Qwen3 0.47B · 새 번역 모델 업데이트 있음';
  }
  return 'Qwen3 0.47B · 일본어 고속 번역 준비됨';
}

bool shouldShowTranslationModelManager({
  required bool autoTranslateEnabled,
  required bool hasInstalledModels,
}) {
  return autoTranslateEnabled || hasInstalledModels;
}

Future<bool> _areCoreTranslationModelsInstalled() async {
  try {
    final t2 = await LlamaJaKoEngine.instance.isTierInstalled(LlamaTier.tier2);
    final det = await ComicDetectorEngine.instance.isInstalled();
    final jaOcr = await MangaOcrNarEngine.instance.isInstalled();
    return t2 && det && jaOcr;
  } catch (_) {
    return false;
  }
}

Future<bool> _areAnyTranslationModelsInstalled() async {
  try {
    final t2 = await LlamaJaKoEngine.instance.isTierInstalled(LlamaTier.tier2);
    final det = await ComicDetectorEngine.instance.isInstalled();
    final jaOcr = await MangaOcrNarEngine.instance.isInstalled();
    return t2 || det || jaOcr;
  } catch (_) {
    return false;
  }
}

Widget _buildNoticeRow({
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

Future<bool?> showTranslationModelUpdateDialog(
  BuildContext context,
  LlamaModelUpdateInfo updateInfo,
) async {
  final isDark = Settings.themeWhat.value;
  final major = Settings.majorColor.value;
  final accent = isDark ? Color.lerp(major, Colors.white, 0.35)! : major;
  final titleColor = isDark ? Colors.white : Colors.black87;
  final bodyColor = isDark ? Colors.white.withValues(alpha: 0.82) : Colors.black87;
  final subColor = isDark ? Colors.white70 : Colors.black54;
  final remote = updateInfo.remoteManifest;
  final local = updateInfo.localManifest;

  return showDialog<bool>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => AlertDialog(
      backgroundColor: isDark ? const Color(0xFF1C1C24) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: accent.withValues(alpha: 0.35)),
      ),
      titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      contentPadding: const EdgeInsets.fromLTRB(20, 6, 20, 12),
      actionsPadding: const EdgeInsets.fromLTRB(12, 0, 16, 16),
      title: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(7),
            decoration: BoxDecoration(
              color: major.withValues(alpha: isDark ? 0.28 : 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(Icons.system_update_rounded, size: 18, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '새 번역 모델 업데이트',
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
              '더 나은 번역 품질을 위한 최신 온디바이스 모델이 출시되었습니다.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: subColor),
            ),
            const SizedBox(height: 14),
            _buildNoticeRow(
              icon: Icons.auto_awesome_outlined,
              title: '모델 버전',
              body: '${local.modelId} → ${remote.modelId}',
              accent: accent,
              titleColor: titleColor,
              bodyColor: bodyColor,
            ),
            _buildNoticeRow(
              icon: Icons.sd_storage_outlined,
              title: '다운로드 용량',
              body:
                  '약 ${TranslationModelCatalog.formatBytesMb(remote.sizeBytes)} (Wi-Fi 환경 및 여유 공간 권장)',
              accent: accent,
              titleColor: titleColor,
              bodyColor: bodyColor,
            ),
            _buildNoticeRow(
              icon: Icons.sync_rounded,
              title: '안전 교체',
              body: 'SHA-256 무결성 검증 후 기존 모델과 단문 캐시를 자동으로 교체합니다.',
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
        TextButton(
          style: TextButton.styleFrom(foregroundColor: subColor),
          onPressed: () => Navigator.of(ctx).pop(null),
          child: const Text('나중에'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: major,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text(
            '지금 업데이트',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
}

Future<bool> showAutoTranslateNoticeDialog(BuildContext context) async {
  final isDark = Settings.themeWhat.value;
  final major = Settings.majorColor.value;
  final accent = isDark
      ? Color.lerp(major, Colors.white, 0.35)!
      : major;
  final titleColor = isDark ? Colors.white : Colors.black87;
  final bodyColor = isDark ? Colors.white.withValues(alpha: 0.82) : Colors.black87;
  final subColor = isDark ? Colors.white70 : Colors.black54;

  final res = await showDialog<bool>(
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
            child: Icon(MdiIcons.translate, size: 18, color: accent),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '온디바이스 자동번역 안내',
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
              '기기에 경량 AI 모델(Qwen3 0.47B)을 내려받아 인터넷 없이 일본어 만화를 번역합니다.',
              style: TextStyle(fontSize: 12.5, height: 1.45, color: subColor),
            ),
            const SizedBox(height: 14),
            _buildNoticeRow(
              icon: Icons.speed_rounded,
              title: '처리 성능',
              body: '플래그십 NPU 기준 페이지당 약 1.2초(CPU 약 1.7초), RAM 약 400~750 MB 사용',
              accent: accent,
              titleColor: titleColor,
              bodyColor: bodyColor,
            ),
            _buildNoticeRow(
              icon: Icons.translate_rounded,
              title: '지원 언어',
              body: '일본어 만화 전용으로 동작합니다.',
              accent: accent,
              titleColor: titleColor,
              bodyColor: bodyColor,
            ),
            _buildNoticeRow(
              icon: Icons.warning_amber_rounded,
              title: '품질 및 발열 주의',
              body: '경량 모델 특성상 손글씨·효과음·슬랭은 오역되거나 누락될 수 있으며, 연속 열람 시 배터리 소모와 발열이 늘어날 수 있습니다.',
              accent: accent,
              titleColor: titleColor,
              bodyColor: bodyColor,
            ),
            _buildNoticeRow(
              icon: Icons.sd_storage_outlined,
              title: '필요 저장 공간',
              body: '설치 약 305 MB (안전 설치 여유 공간 650 MB 권장)',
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
          child: const Text('취소'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: major,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          ),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: const Text(
            '확인 후 모델 설치',
            style: TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ],
    ),
  );
  return res ?? false;
}

Future<void> _handleAutoTranslateToggle(
  BuildContext context,
  bool nextValue,
  VoidCallback reload,
) async {
  if (!nextValue) {
    await Settings.autoTranslate.setValue(false);
    reload();
    return;
  }

  final ready = await _areCoreTranslationModelsInstalled();
  if (ready) {
    await Settings.autoTranslate.setValue(true);
    reload();
    return;
  }

  if (!context.mounted) return;
  final confirmed = await showAutoTranslateNoticeDialog(context);
  if (!confirmed || !context.mounted) return;

  await showTranslationModelManagerSheet(
    context: context,
    autoStartInstall: true,
    onUpdated: () async {
      final installed = await _areCoreTranslationModelsInstalled();
      if (installed && !Settings.autoTranslate.value) {
        await Settings.autoTranslate.setValue(true);
      }
      reload();
    },
  );
  final installedAfter = await _areCoreTranslationModelsInstalled();
  if (Settings.autoTranslate.value != installedAfter) {
    await Settings.autoTranslate.setValue(installedAfter);
  }
  reload();
}

List<Widget> buildTranslationGroup(
  BuildContext context,
  VoidCallback reload,
) {
  return [
    const SettingGroupName(name: '번역'),
    _TranslationSettingItems(reload: reload),
  ];
}

class _TranslationSettingItems extends StatefulWidget {
  final VoidCallback reload;

  const _TranslationSettingItems({required this.reload});

  @override
  State<_TranslationSettingItems> createState() =>
      _TranslationSettingItemsState();
}

class _TranslationSettingItemsState extends State<_TranslationSettingItems> {
  bool _hasInstalledModels = false;

  @override
  void initState() {
    super.initState();
    _refreshInstalledStatus();
  }

  @override
  void didUpdateWidget(covariant _TranslationSettingItems oldWidget) {
    super.didUpdateWidget(oldWidget);
    _refreshInstalledStatus();
  }

  Future<void> _refreshInstalledStatus() async {
    final installed = await _areAnyTranslationModelsInstalled();
    if (!mounted || installed == _hasInstalledModels) return;
    setState(() => _hasInstalledModels = installed);
  }

  @override
  Widget build(BuildContext context) {
    final showModelManager = shouldShowTranslationModelManager(
      autoTranslateEnabled: Settings.autoTranslate.value,
      hasInstalledModels: _hasInstalledModels,
    );

    return buildSettingItems([
      InkWell(
        customBorder: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8.0)),
        ),
        child: ListTile(
          leading: Icon(MdiIcons.translate, color: Settings.majorColor.value),
          title: const Text('자동번역'),
          subtitle: const Text('한국어가 아닌 작품 열람 시 자동으로 번역합니다'),
          trailing: Switch(
            value: Settings.autoTranslate.value,
            onChanged: (newValue) =>
                _handleAutoTranslateToggle(context, newValue, widget.reload),
            activeTrackColor: Settings.majorColor.value,
            activeThumbColor: Settings.majorAccentColor.value,
          ),
        ),
        onTap: () => _handleAutoTranslateToggle(
          context,
          !Settings.autoTranslate.value,
          widget.reload,
        ),
      ),
      if (showModelManager) ...[
        _ModelManagerSummaryTile(
          onUpdated: () {
            _refreshInstalledStatus();
            widget.reload();
          },
        ),
        _TelemetryOptInTile(onChanged: widget.reload),
      ],
    ]);
  }
}

class _ModelManagerSummaryTile extends StatefulWidget {
  final VoidCallback onUpdated;

  const _ModelManagerSummaryTile({required this.onUpdated});

  @override
  State<_ModelManagerSummaryTile> createState() =>
      _ModelManagerSummaryTileState();
}

class _ModelManagerSummaryTileState extends State<_ModelManagerSummaryTile> {
  String _summary = 'Qwen3 0.47B · 일본어 만화 온디바이스 번역 모델 관리';

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  @override
  void didUpdateWidget(covariant _ModelManagerSummaryTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    try {
      final llama = LlamaJaKoEngine.instance;
      final t2 = await llama.isTierInstalled(LlamaTier.tier2);
      final det = await ComicDetectorEngine.instance.isInstalled();
      final jaOcr = await MangaOcrNarEngine.instance.isInstalled();
      final updateInfo = t2 ? llama.latestUpdateInfo : null;
      if (!mounted) return;
      setState(() {
        _summary = buildTranslationModelSummaryLabel(
          tier2: t2,
          det: det,
          jaOcr: jaOcr,
          hasModelUpdate: updateInfo?.hasUpdate ?? false,
        );
      });
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      customBorder: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8.0)),
      ),
      child: ListTile(
        leading: Icon(
          Icons.download_for_offline_outlined,
          color: Settings.majorColor.value,
        ),
        title: const Text('온디바이스 번역 모델 관리'),
        subtitle: Text(_summary),
        trailing: const Icon(Icons.keyboard_arrow_right),
      ),
      onTap: () => showTranslationModelManagerSheet(
        context: context,
        onUpdated: () {
          _loadSummary();
          widget.onUpdated();
        },
      ),
    );
  }
}

class _TelemetryOptInTile extends StatefulWidget {
  final VoidCallback onChanged;

  const _TelemetryOptInTile({required this.onChanged});

  @override
  State<_TelemetryOptInTile> createState() => _TelemetryOptInTileState();
}

class _TelemetryOptInTileState extends State<_TelemetryOptInTile> {
  bool _enabled = TranslationTelemetryService.instance.enabled;

  @override
  void initState() {
    super.initState();
    TranslationTelemetryService.instance.ensureLoaded().then((_) {
      if (!mounted) return;
      setState(() => _enabled = TranslationTelemetryService.instance.enabled);
    });
  }

  @override
  void didUpdateWidget(covariant _TelemetryOptInTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final current = TranslationTelemetryService.instance.enabled;
    if (_enabled != current) {
      _enabled = current;
    }
  }

  Future<void> _toggle(bool value) async {
    setState(() => _enabled = value);
    await TranslationTelemetryService.instance.updateSettings(enabled: value);
    if (!value) {
      await TranslationTelemetryService.instance.clearBuffer();
    }
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return InkWell(
      customBorder: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8.0)),
      ),
      onTap: () => _toggle(!_enabled),
      child: ListTile(
        leading: Icon(
          Icons.cloud_upload_outlined,
          color: Settings.majorColor.value,
        ),
        title: const Text('번역 품질 개선 참여 (익명)'),
        subtitle: const Text(
          '원문·번역결과·기기·모델만 전송하며, 작품 ID·페이지·이미지·개인정보는 수집하지 않습니다',
        ),
        trailing: Switch(
          value: _enabled,
          onChanged: _toggle,
          activeTrackColor: Settings.majorColor.value,
          activeThumbColor: Settings.majorAccentColor.value,
        ),
      ),
    );
  }
}

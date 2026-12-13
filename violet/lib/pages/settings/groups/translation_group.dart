// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'package:flutter/material.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:violet/component/translation/comic_detector_engine.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/manga_ocr_nar_engine.dart';
import 'package:violet/component/translation/ppocr_v5_engine.dart';
import 'package:violet/component/translation/translation_telemetry.dart';
import 'package:violet/pages/settings/settings_widgets.dart';
import 'package:violet/pages/settings/translation_model_manager_sheet.dart';
import 'package:violet/settings/settings.dart';

String buildTranslationModelSummaryLabel({
  required bool tier1,
  required bool tier2,
  required bool det,
  required bool jaOcr,
  required bool enOcr,
  required bool zhOcr,
}) {
  if (!tier1 && !tier2) {
    return '미설치 · 탭하여 내 기기 맞춤 모델 추천 받기';
  }

  final modelLabel = tier1 && tier2
      ? 'HY-MT1.5 · Qwen3'
      : (tier1 ? 'HY-MT1.5 1.6B' : 'Qwen3 0.47B');

  final readyLangs = <String>[
    if (det && jaOcr) '일본어',
    if (det && enOcr && tier1) '영어',
    if (det && zhOcr && tier1) '중국어',
  ];

  if (readyLangs.isEmpty) {
    return '$modelLabel · 말풍선 검출기/OCR 설치 필요';
  }

  final hasUnbackedOcr = !tier1 && (enOcr || zhOcr);
  final langText = readyLangs.join(' · ');
  if (hasUnbackedOcr) {
    return '$modelLabel · $langText 준비됨 (영/중 번역은 HY-MT1.5 필요)';
  }
  if (!tier1 && tier2) {
    return '$modelLabel · $langText 고속 번역 준비됨';
  }
  return '$modelLabel · $langText 번역 준비됨';
}

List<Widget> buildTranslationGroup(
  BuildContext context,
  VoidCallback reload,
) {
  return [
    const SettingGroupName(name: '번역'),
    buildSettingItems([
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
            onChanged: (newValue) async {
              await Settings.autoTranslate.setValue(newValue);
              reload();
            },
            activeTrackColor: Settings.majorColor.value,
            activeThumbColor: Settings.majorAccentColor.value,
          ),
        ),
        onTap: () async {
          await Settings.autoTranslate.setValue(!Settings.autoTranslate.value);
          reload();
        },
      ),
      _ModelManagerSummaryTile(onUpdated: reload),
      _TelemetryOptInTile(onChanged: reload),
    ]),
  ];
}

class _ModelManagerSummaryTile extends StatefulWidget {
  final VoidCallback onUpdated;

  const _ModelManagerSummaryTile({required this.onUpdated});

  @override
  State<_ModelManagerSummaryTile> createState() =>
      _ModelManagerSummaryTileState();
}

class _ModelManagerSummaryTileState extends State<_ModelManagerSummaryTile> {
  String _summary = 'HY-MT1.5 · Qwen3 · OCR 모델 설치 및 NPU/CPU 설정';

  @override
  void initState() {
    super.initState();
    _loadSummary();
  }

  Future<void> _loadSummary() async {
    try {
      final llama = LlamaJaKoEngine.instance;
      final t1 = await llama.isTierInstalled(LlamaTier.tier1);
      final t2 = await llama.isTierInstalled(LlamaTier.tier2);
      final det = await ComicDetectorEngine.instance.isInstalled();
      final jaOcr = await MangaOcrNarEngine.instance.isInstalled();
      final enOcr = await PpOcrV5Engine.instance.isInstalled(PpOcrSpec.en);
      final zhOcr = await PpOcrV5Engine.instance.isInstalled(PpOcrSpec.zh);
      if (!mounted) return;
      setState(() {
        _summary = buildTranslationModelSummaryLabel(
          tier1: t1,
          tier2: t2,
          det: det,
          jaOcr: jaOcr,
          enOcr: enOcr,
          zhOcr: zhOcr,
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

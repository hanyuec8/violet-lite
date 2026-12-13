// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'package:flutter/material.dart';
import 'package:material_design_icons_flutter/material_design_icons_flutter.dart';
import 'package:violet/component/translation/translation_telemetry.dart';
import 'package:violet/pages/settings/settings_widgets.dart';
import 'package:violet/pages/settings/translation_model_manager_sheet.dart';
import 'package:violet/settings/settings.dart';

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
      InkWell(
        customBorder: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8.0)),
        ),
        child: ListTile(
          leading: Icon(Icons.download_for_offline_outlined,
              color: Settings.majorColor.value),
          title: const Text('온디바이스 번역 모델 관리'),
          subtitle: const Text('HY-MT1.5 · Qwen3 · OCR 모델 설치 및 NPU/CPU 설정'),
          trailing: const Icon(Icons.keyboard_arrow_right),
        ),
        onTap: () => showTranslationModelManagerSheet(
          context: context,
          onUpdated: reload,
        ),
      ),
      _TelemetryOptInTile(onChanged: reload),
    ]),
  ];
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
        leading: Icon(Icons.cloud_upload_outlined,
            color: Settings.majorColor.value),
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

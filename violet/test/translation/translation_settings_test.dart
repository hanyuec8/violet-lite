import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/translation_bundle_installer.dart';
import 'package:violet/pages/settings/groups/translation_group.dart';
import 'package:violet/pages/settings/translation_model_manager_sheet.dart';

void main() {
  testWidgets(
      'First-entry onboarding shows single Qwen3 model card and one-tap install CTA',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialInstalledStateForTest: TranslationInstalledSnapshot(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('온디바이스 번역 모델 관리'), findsOneWidget);
    expect(find.text('일본어 만화 오프라인 번역'), findsOneWidget);
    expect(find.textContaining('플래그십 NPU 기준 페이지당 약 1.2초'), findsOneWidget);
    expect(find.textContaining('번역 모델 설치하고 시작하기'), findsOneWidget);
    expect(find.text('Qwen3 0.47B (32K · v3-dpo Q4_0)'), findsOneWidget);
    expect(find.text('추가 언어 읽기 (선택)'), findsNothing);
    expect(find.text('고급 설정 및 상세 비교'), findsNothing);
  });

  testWidgets('Auto-translate notice dialog shows performance and caution bullets',
      (tester) async {
    bool? confirmed;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  confirmed = await showAutoTranslateNoticeDialog(ctx);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('온디바이스 자동번역 안내'), findsOneWidget);
    expect(find.textContaining('플래그십 NPU 기준 페이지당 약 1.2초'), findsOneWidget);
    expect(find.text('확인 후 모델 설치'), findsOneWidget);

    await tester.tap(find.text('확인 후 모델 설치'));
    await tester.pumpAndSettle();
    expect(confirmed, isTrue);
  });

  testWidgets('Displays concise disk warning when free space is low',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialInstalledStateForTest: TranslationInstalledSnapshot(),
            initialDiskSpaceForTest: DiskSpaceStatus(
              requiredBytes: 650000000,
              availableBytes: 200000000,
              hasEnoughSpace: false,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('저장 공간이 부족해요'), findsOneWidget);
  });

  testWidgets('Installed state shows ready status and delete action without advanced panel',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialInstalledStateForTest: TranslationInstalledSnapshot(
              det: true,
              jaOcr: true,
              tier2: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('일본어 번역 준비 완료'), findsOneWidget);
    expect(find.text('설치됨'), findsOneWidget);
    expect(find.text('삭제'), findsOneWidget);
    expect(find.text('고급 설정 및 상세 비교'), findsNothing);
  });

  testWidgets(
      'Completing first-time bundle install shows telemetry opt-in step with reversibility notice',
      (tester) async {
    bool? telemetrySelection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            initialInstalledStateForTest: const TranslationInstalledSnapshot(),
            initialTelemetryEnabledForTest: false,
            onTelemetryToggleForTest: (enabled) async {
              telemetrySelection = enabled;
            },
            bundleStepsBuilderForTest: (
              tier, {
              bool includeEnOcr = false,
              bool includeZhOcr = false,
            }) =>
                [
              BundleStep(
                id: BundleComponentId.yoloDetector,
                label: '말풍선 인식',
                estimatedBytes: 100,
                isInstalled: () async => false,
                download: (r) async => r(1.0, '완료'),
              ),
              BundleStep(
                id: BundleComponentId.jaOcr,
                label: '일본어 OCR',
                estimatedBytes: 100,
                isInstalled: () async => false,
                download: (r) async => r(1.0, '완료'),
              ),
              BundleStep(
                id: BundleComponentId.llamaTier2,
                label: 'Qwen3 0.47B',
                estimatedBytes: 100,
                isInstalled: () async => false,
                download: (r) async => r(1.0, '완료'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('번역 모델 설치하고 시작하기'));
    await tester.pumpAndSettle();

    expect(find.text('번역 품질 개선 참여 (익명)'), findsOneWidget);
    expect(find.text('전송되는 정보'), findsOneWidget);
    expect(find.text('수집하지 않는 정보'), findsOneWidget);
    expect(find.text('언제든 변경 가능'), findsOneWidget);
    expect(find.text('건너뛰기'), findsOneWidget);

    await tester.tap(find.text('참여하기'));
    await tester.pumpAndSettle();

    expect(telemetrySelection, isTrue);
    expect(find.text('번역 품질 개선 참여 (익명)'), findsNothing);
  });

  test('buildTranslationModelSummaryLabel reflects Qwen3 single-model state', () {
    expect(
      buildTranslationModelSummaryLabel(
        tier2: false,
        det: false,
        jaOcr: false,
      ),
      '미설치 · 탭하여 일본어 번역 모델 설치',
    );
    expect(
      buildTranslationModelSummaryLabel(
        tier2: true,
        det: true,
        jaOcr: true,
      ),
      'Qwen3 0.47B · 일본어 고속 번역 준비됨',
    );
  });

  test('shouldShowTranslationModelManager hides entry for first-time off state', () {
    expect(
      shouldShowTranslationModelManager(
        autoTranslateEnabled: false,
        hasInstalledModels: false,
      ),
      isFalse,
    );
    expect(
      shouldShowTranslationModelManager(
        autoTranslateEnabled: true,
        hasInstalledModels: false,
      ),
      isTrue,
    );
    expect(
      shouldShowTranslationModelManager(
        autoTranslateEnabled: false,
        hasInstalledModels: true,
      ),
      isTrue,
    );
  });

  testWidgets('autoStartInstall starts bundle install immediately on sheet open',
      (tester) async {
    bool? telemetrySelection;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TranslationModelManagerSheetBody(
            autoStartInstall: true,
            initialInstalledStateForTest: const TranslationInstalledSnapshot(),
            initialTelemetryEnabledForTest: false,
            onTelemetryToggleForTest: (enabled) async {
              telemetrySelection = enabled;
            },
            bundleStepsBuilderForTest: (_, {bool includeEnOcr = false, bool includeZhOcr = false}) => [
              BundleStep(
                id: BundleComponentId.yoloDetector,
                label: '말풍선 인식',
                estimatedBytes: 100,
                isInstalled: () async => false,
                download: (r) async => r(1.0, '완료'),
              ),
              BundleStep(
                id: BundleComponentId.jaOcr,
                label: '일본어 OCR',
                estimatedBytes: 100,
                isInstalled: () async => false,
                download: (r) async => r(1.0, '완료'),
              ),
              BundleStep(
                id: BundleComponentId.llamaTier2,
                label: 'Qwen3 0.47B',
                estimatedBytes: 100,
                isInstalled: () async => false,
                download: (r) async => r(1.0, '완료'),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('번역 품질 개선 참여 (익명)'), findsOneWidget);
    await tester.tap(find.text('참여하기'));
    await tester.pumpAndSettle();
    expect(telemetrySelection, isTrue);
  });

  testWidgets('Model update dialog and installed sheet show update availability cleanly',
      (tester) async {
    const localManifest = LlamaModelManifest(
      modelId: 'qwen3-0.47b-jako-32k-v3-dpo-q4_0',
      tier: 'tier2',
      archProfile: 'qwen3_compact',
      promptTemplateVersion: 'compact_v1',
      ggufFilename: 'qwen3-0.47b-jako-32k-q4_0.gguf',
      vocabSize: 32768,
      quantType: 'Q4_0',
      sizeBytes: 276701856,
      sha256: 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
      stopTokens: ['<|im_end|>'],
      maxBatchLines: 8,
      maxChunkInputTokens: 350,
    );
    const remoteManifest = LlamaModelManifest(
      modelId: 'qwen3-0.47b-jako-32k-v4-dpo-q4_0',
      tier: 'tier2',
      archProfile: 'qwen3_compact',
      promptTemplateVersion: 'compact_v1',
      ggufFilename: 'qwen3-0.47b-jako-32k-v4-q4_0.gguf',
      vocabSize: 32768,
      quantType: 'Q4_0',
      sizeBytes: 280000000,
      sha256: 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
      stopTokens: ['<|im_end|>'],
      maxBatchLines: 8,
      maxChunkInputTokens: 350,
    );
    const updateInfo = LlamaModelUpdateInfo(
      tier: LlamaTier.tier2,
      localManifest: localManifest,
      remoteManifest: remoteManifest,
      manifestUrl: 'https://example.com/tier2/model_manifest.json',
      hasUpdate: true,
    );

    expect(
      buildTranslationModelSummaryLabel(
        tier2: true,
        det: true,
        jaOcr: true,
        hasModelUpdate: true,
      ),
      'Qwen3 0.47B · 새 번역 모델 업데이트 있음',
    );

    bool? dialogResult;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Column(
              children: [
                ElevatedButton(
                  onPressed: () async {
                    dialogResult = await showTranslationModelUpdateDialog(ctx, updateInfo);
                  },
                  child: const Text('open_update'),
                ),
                Expanded(
                  child: TranslationModelManagerSheetBody(
                    pendingUpdateInfo: updateInfo,
                    initialInstalledStateForTest: const TranslationInstalledSnapshot(
                      det: true,
                      jaOcr: true,
                      tier2: true,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.textContaining('새 번역 모델 업데이트 있음'), findsOneWidget);
    expect(find.text('업데이트 있음'), findsOneWidget);
    expect(find.text('업데이트'), findsOneWidget);

    await tester.tap(find.text('open_update'));
    await tester.pumpAndSettle();

    expect(find.text('새 번역 모델 업데이트'), findsOneWidget);
    expect(find.textContaining('qwen3-0.47b-jako-32k-v3-dpo-q4_0 → qwen3-0.47b-jako-32k-v4-dpo-q4_0'), findsOneWidget);
    await tester.tap(find.text('지금 업데이트'));
    await tester.pumpAndSettle();
    expect(dialogResult, isTrue);
  });

  test('LlamaJaKoEngine checkModelUpdate detects new manifest, honors skip, and removes stale GGUF',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('llama_model_update_test_');
    addTearDown(() async {
      if (await tmpDir.exists()) {
        await tmpDir.delete(recursive: true);
      }
    });

    final oldBytes = utf8.encode('old-gguf-payload-v3');
    final newBytes = utf8.encode('new-gguf-payload-v4');
    final oldSha = crypto.sha256.convert(oldBytes).toString();
    final newSha = crypto.sha256.convert(newBytes).toString();

    final tier2Dir = Directory('${tmpDir.path}/${LlamaCatalogSpec.tier2.dirName}');
    await tier2Dir.create(recursive: true);
    await File('${tier2Dir.path}/old_v3.gguf').writeAsBytes(oldBytes);
    await File('${tier2Dir.path}/model_manifest.json').writeAsString(jsonEncode({
      'model_id': 'qwen3-v3',
      'tier': 'tier2',
      'arch_profile': 'qwen3_compact',
      'prompt_template_version': 'compact_v1',
      'gguf_filename': 'old_v3.gguf',
      'vocab_size': 32768,
      'quant_type': 'Q4_0',
      'size_bytes': oldBytes.length,
      'sha256': oldSha,
      'stop_tokens': ['<|im_end|>'],
      'max_batch_lines': 8,
      'max_chunk_input_tokens': 350,
    }));

    var unloadCount = 0;
    final bridge = _FakeUpdateLlamaBridge(onUnload: () => unloadCount++);
    final engine = LlamaJaKoEngine.forTesting(
      bridge: bridge,
      baseDirProvider: () async => tmpDir,
      httpClientFactory: () => MockClient((req) async {
        if (req.url.path.endsWith('model_manifest.json')) {
          return http.Response(
            jsonEncode({
              'model_id': 'qwen3-v4',
              'tier': 'tier2',
              'arch_profile': 'qwen3_compact',
              'prompt_template_version': 'compact_v1',
              'gguf_filename': 'new_v4.gguf',
              'vocab_size': 32768,
              'quant_type': 'Q4_0',
              'size_bytes': newBytes.length,
              'sha256': newSha,
              'stop_tokens': ['<|im_end|>'],
              'max_batch_lines': 8,
              'max_chunk_input_tokens': 350,
            }),
            200,
          );
        }
        return http.Response.bytes(newBytes, 200);
      }),
    );

    final info = await engine.checkModelUpdate(
      tier: LlamaTier.tier2,
      manifestUrlOverride: 'https://example.com/tier2/model_manifest.json',
      forceCheck: true,
    );
    expect(info, isNotNull);
    expect(info!.hasUpdate, isTrue);
    expect(engine.shouldPromptModelUpdate(info), isTrue);

    await engine.markModelUpdateDismissed(newSha);
    expect(engine.shouldPromptModelUpdate(info), isFalse);

    await engine.updateInstalledModel(updateInfo: info);
    expect(unloadCount, greaterThanOrEqualTo(1));
    expect(await File('${tier2Dir.path}/new_v4.gguf').exists(), isTrue);
    expect(await File('${tier2Dir.path}/old_v3.gguf').exists(), isFalse);
    final updatedManifest = await engine.readInstalledManifest(LlamaTier.tier2);
    expect(updatedManifest?.modelId, 'qwen3-v4');
  });
}

class _FakeUpdateLlamaBridge implements LlamaBridge {
  final VoidCallback onUnload;
  _FakeUpdateLlamaBridge({required this.onUnload});

  @override
  Future<void> cancelPrefetch() async {}

  @override
  Future<int?> getFreeDiskBytes(String directoryPath) async => 1024 * 1024 * 1024;

  @override
  Future<LlamaDeviceProbeInfo> probeDevice() async => const LlamaDeviceProbeInfo(
        socModel: 'TestSoC',
        totalRamMb: 8192,
        supportsHtp: false,
        supportsVulkan: false,
        recommendedTier: 'tier2',
        availableBackends: ['cpu'],
      );

  @override
  Future<LlamaBatchResult> runBatch(LlamaBatchRequest request) async =>
      const LlamaBatchResult(
        translations: [],
        activeBackend: 'cpu',
        offloadedLayers: 0,
        elapsedMs: 1,
      );

  @override
  Future<void> unloadModel() async => onUnload();
}

import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:violet/component/translation/translation_telemetry.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('violet_telemetry_test_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  LabBubbleResult makeBubble(String src, String tgt, String engine) =>
      LabBubbleResult(
        normalizedRect: const Rect.fromLTWH(0.1, 0.1, 0.2, 0.2),
        originalText: src,
        translatedText: tgt,
        ocrEngine: 'Manga-OCR NAR',
        translatorEngine: engine,
      );

  test('resolveArticleTranslationLanguage maps ja/en/zh and skips korean/unsupported', () {
    expect(resolveArticleTranslationLanguage('japanese'), 'ja');
    expect(resolveArticleTranslationLanguage('Japanese'), 'ja');
    expect(resolveArticleTranslationLanguage('english'), 'en');
    expect(resolveArticleTranslationLanguage('chinese'), 'zh');
    expect(resolveArticleTranslationLanguage('zh-CN'), 'zh');
    expect(resolveArticleTranslationLanguage('korean'), isNull);
    expect(resolveArticleTranslationLanguage('n/a'), isNull);
    expect(resolveArticleTranslationLanguage('french'), isNull);
    expect(resolveArticleTranslationLanguage(null), isNull);
    expect(resolveArticleTranslationLanguage(''), isNull);
  });

  test('Opt-in OFF writes nothing; ON filters Rust Dict/Fast-Path/unchanged and enforces minimal schema', () async {
    final svc = TranslationTelemetryService.instance;
    svc.configureForTest(
      baseDirProvider: () async => tempDir,
      deviceInfoProvider: () async => (device: 'SM-S931N', soc: 'SM8750'),
    );

    // 1. Default OFF -> 0 recorded
    final skipped = await svc.recordPageBubbles(
      language: 'ja',
      bubbles: [makeBubble('おはようございます', '좋은 아침이에요', 'HY-MT1.5 1.6B (HTP)')],
      activeBackend: 'htp',
    );
    expect(skipped, 0);
    expect(svc.pendingCount, 0);

    // 2. Enable opt-in -> record mixed bubbles
    await svc.updateSettings(enabled: true);
    final added = await svc.recordPageBubbles(
      language: 'ja',
      bubbles: [
        makeBubble('おはようございます', '좋은 아침이에요', 'HY-MT1.5 1.6B (HTP)'),
        makeBubble('そ、そうか…', '그, 그런가...', 'Rust Dict (0ms)'),
        makeBubble('はい', '네', 'Fast-Path 사전'),
        makeBubble('うん', '응', 'Short Cache'),
        makeBubble('同じ', '同じ', 'HY-MT1.5 1.6B (HTP)'),
        makeBubble('あ', '아', 'HY-MT1.5 1.6B (HTP)'),
        makeBubble('おはようございます', '좋은 아침이에요', 'HY-MT1.5 1.6B (HTP)'), // dup
      ],
      activeBackend: 'HTP',
      recoveredCount: 1,
    );
    expect(added, 1);
    expect(svc.pendingCount, 1);

    final lines = await File('${tempDir.path}/translation_telemetry_buffer.ndjson')
        .readAsLines();
    expect(lines.length, 1);
    final obj = jsonDecode(lines.first) as Map<String, dynamic>;
    expect(
      obj.keys.toSet(),
      equals({'lang', 'src', 'tgt', 'model', 'backend', 'device', 'soc', 'recovered'}),
    );
    expect(obj['lang'], 'ja2ko');
    expect(obj['device'], 'SM-S931N');
    expect(obj['soc'], 'SM8750');
    expect(obj['backend'], 'htp');
    expect(obj['recovered'], isTrue);
  });

  test('flushNow sends gzipped NDJSON with key, deletes buffer on 200, retains on 500, clearBuffer wipes', () async {
    var shouldFail = true;
    String? capturedKey;
    String? capturedEncoding;
    String? decodedBody;

    final svc = TranslationTelemetryService.instance;
    svc.configureForTest(
      baseDirProvider: () async => tempDir,
      deviceInfoProvider: () async => (device: 'SM-S931N', soc: 'SM8750'),
      httpClientFactory: () => MockClient((req) async {
        capturedKey = req.headers['X-Violet-Telemetry-Key'];
        capturedEncoding = req.headers['Content-Encoding'];
        decodedBody = utf8.decode(GZipCodec().decode(req.bodyBytes));
        if (shouldFail) {
          return http.Response('server error', 500);
        }
        return http.Response(
          jsonEncode({'ok': true, 'accepted': 1, 'key': 'raw/2026-12-13/test.ndjson.gz'}),
          200,
        );
      }),
    );

    await svc.updateSettings(
      enabled: true,
      endpointUrl: 'https://example.workers.dev/v1/telemetry/translations',
      ingestKey: 'secret-test-key',
    );
    await svc.recordPageBubbles(
      language: 'en',
      bubbles: [makeBubble('Hello world', '안녕 세상', 'HY-MT1.5 1.6B (HTP)')],
      activeBackend: 'htp',
    );

    // 500 -> retains buffer
    final failRes = await svc.flushNow();
    expect(failRes.ok, isFalse);
    expect(failRes.statusCode, 500);
    expect(svc.pendingCount, 1);

    // 200 -> clears buffer
    shouldFail = false;
    final okRes = await svc.flushNow();
    expect(okRes.ok, isTrue);
    expect(okRes.sentCount, 1);
    expect(okRes.r2Key, 'raw/2026-12-13/test.ndjson.gz');
    expect(capturedKey, 'secret-test-key');
    expect(capturedEncoding, 'gzip');
    expect(decodedBody, contains('"lang":"en2ko"'));
    expect(svc.pendingCount, 0);

    // clearBuffer wipes pending records
    await svc.recordPageBubbles(
      language: 'zh',
      bubbles: [makeBubble('你好世界', '안녕 세상', 'HY-MT1.5 1.6B (HTP)')],
      activeBackend: 'cpu',
    );
    expect(svc.pendingCount, 1);
    await svc.clearBuffer();
    expect(svc.pendingCount, 0);
  });

  test('PipelineService.recordTelemetryIfNeeded records prefetched report once per instance', () async {
    final svc = TranslationTelemetryService.instance;
    svc.configureForTest(
      baseDirProvider: () async => tempDir,
      deviceInfoProvider: () async => (device: 'SM-S931N', soc: 'SM8750'),
    );
    await svc.updateSettings(enabled: true);

    final report = LabPageReport(
      bubbles: [makeBubble('おはようございます', '좋은 아침이에요', 'HY-MT1.5 1.6B (HTP)')],
      detectedRawBoxes: 1,
      imageWidth: 800,
      imageHeight: 1200,
      timing: const StageTiming(
        preprocessMs: 10,
        detectMs: 20,
        ocrMs: 30,
        translateMs: 40,
        activeBackend: 'htp',
        recoveredCount: 0,
      ),
    );

    PipelineService.instance.recordTelemetryIfNeeded('ja', report);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(svc.pendingCount, 1);

    // Calling again for the same report instance is a no-op
    PipelineService.instance.recordTelemetryIfNeeded('ja', report);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(svc.pendingCount, 1);
  });
}

import 'dart:async' show unawaited;
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:violet/src/rust/api/manga_vision.dart' as rust_vision;
import 'package:violet/src/rust/api/translation.dart' as rust_tx;
import 'package:violet/component/translation/comic_detector_engine.dart';
import 'package:violet/component/translation/fastpath_dict_updater.dart';
import 'package:violet/component/translation/ja_fast_path.dart';
import 'package:violet/component/translation/ja_short_cache.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/manga_ocr_engine.dart';
import 'package:violet/component/translation/manga_ocr_nar_engine.dart';
import 'package:violet/component/translation/ppocr_v5_engine.dart';
import 'package:violet/component/translation/translation_telemetry.dart';
import 'package:violet/component/translation/zh_line_cropper.dart';

export 'package:violet/component/translation/ja_fast_path.dart';

typedef VioletTranslationPipeline = PipelineService;
typedef TranslatedBubble = LabBubbleResult;
typedef TranslatedPageResult = LabPageReport;

/// Violet 작품 메타데이터 언어 문자열을 온디바이스 번역 언어 코드로 변환합니다.
/// 한국어(`korean`), 미지정(`n/a`), 미지원 언어는 `null`을 반환해 번역을 건너뜁니다.
String? resolveArticleTranslationLanguage(String? rawLanguage) {
  final norm = (rawLanguage ?? '').trim().toLowerCase();
  if (norm.isEmpty || norm == 'n/a' || norm == 'korean' || norm == 'ko') {
    return null;
  }
  if (norm == 'japanese' || norm == 'ja' || norm == 'jp') return 'ja';
  if (norm == 'english' || norm == 'en') return 'en';
  if (norm == 'chinese' || norm == 'zh' || norm.startsWith('zh-') || norm.startsWith('zh_')) {
    return 'zh';
  }
  return null;
}

enum TranslationDetectionMode { bubbleOnly, includeTextFree }

/// 작품 타입(`Class`)에 따라 말풍선 내부(`text_bubble`)만 번역할지,
/// 말풍선 밖 텍스트(`text_free`)까지 포함해 번역할지 결정합니다.
/// - `artistcg`, `artist_cg`, `gamecg`, `game_cg`, `imageset`: 말풍선 밖 CG 텍스트 포함
/// - `doujinshi`, `manga` 및 타입 미상/기타: 말풍선 내부만 번역
TranslationDetectionMode resolveTranslationDetectionMode(String? rawClass) {
  final norm = (rawClass ?? '').trim().toLowerCase().replaceAll(' ', '_');
  switch (norm) {
    case 'artistcg':
    case 'artist_cg':
    case 'gamecg':
    case 'game_cg':
    case 'imageset':
    case 'image_set':
      return TranslationDetectionMode.includeTextFree;
    default:
      return TranslationDetectionMode.bubbleOnly;
  }
}

String buildTranslationPipelineCacheKey(
  String language,
  String cacheKey, {
  bool bubbleOnly = false,
}) {
  return '$language::${bubbleOnly ? "bubble" : "all"}::$cacheKey';
}

enum BubbleVisualStyle { whiteBubble, darkBubble, floatingCg }

class LabBubbleResult {
  final Rect normalizedRect;
  final String originalText;
  final String translatedText;
  final String ocrEngine;
  final String translatorEngine;
  final BubbleVisualStyle visualStyle;
  final List<Rect> lineRects;
  final int avgBgLuma;
  final Color bgTintColor;

  const LabBubbleResult({
    required this.normalizedRect,
    required this.originalText,
    required this.translatedText,
    required this.ocrEngine,
    required this.translatorEngine,
    this.visualStyle = BubbleVisualStyle.whiteBubble,
    this.lineRects = const [],
    this.avgBgLuma = 40,
    this.bgTintColor = const Color(0x70282828),
  });
}

class StageTiming {
  final double preprocessMs;
  final double detectMs;
  final double ocrMs;
  final double translateMs;
  final double? firstBubbleMs;
  final int recoveredCount;
  final int waveCount;
  final String resourceSummary;
  final double? cpuUtilPct;
  final double? cpuCoresUsed;
  final int cpuTotalCores;
  final int? gpuBusyPct;
  final int? gpuClockMhz;
  final String? activeBackend;
  final int offloadedLayers;
  final double? charsPerSec;
  final int? ramAnonMb;
  final int? ramRssMb;
  final bool usedStreaming;

  const StageTiming({
    required this.preprocessMs,
    required this.detectMs,
    required this.ocrMs,
    required this.translateMs,
    this.firstBubbleMs,
    this.recoveredCount = 0,
    this.waveCount = 0,
    this.resourceSummary = '',
    this.cpuUtilPct,
    this.cpuCoresUsed,
    this.cpuTotalCores = 0,
    this.gpuBusyPct,
    this.gpuClockMhz,
    this.activeBackend,
    this.offloadedLayers = 0,
    this.charsPerSec,
    this.ramAnonMb,
    this.ramRssMb,
    this.usedStreaming = false,
  });

  double get totalMs => preprocessMs + detectMs + ocrMs + translateMs;
}

class _ProcStatSample {
  final int cpuTicks;
  final int wallUs;

  const _ProcStatSample(this.cpuTicks, this.wallUs);

  static _ProcStatSample? capture(int wallUs) {
    if (!Platform.isAndroid && !Platform.isLinux) return null;
    try {
      final raw = File('/proc/self/stat').readAsStringSync();
      final rparen = raw.lastIndexOf(')');
      if (rparen < 0 || rparen + 2 >= raw.length) return null;
      final fields = raw.substring(rparen + 2).trim().split(RegExp(r'\s+'));
      if (fields.length <= 12) return null;
      final utime = int.tryParse(fields[11]) ?? 0;
      final stime = int.tryParse(fields[12]) ?? 0;
      return _ProcStatSample(utime + stime, wallUs);
    } catch (_) {
      return null;
    }
  }

  static ({int? busyPct, int? clockMhz}) readGpuStatus() {
    if (!Platform.isAndroid) return (busyPct: null, clockMhz: null);
    int? busyPct;
    int? clockMhz;
    try {
      final raw = File('/sys/class/kgsl/kgsl-3d0/gpu_busy_percentage')
          .readAsStringSync()
          .trim();
      final m = RegExp(r'(\d+)').firstMatch(raw);
      if (m != null) busyPct = int.tryParse(m.group(1)!);
    } catch (_) {}
    try {
      final rawClk = File('/sys/class/kgsl/kgsl-3d0/clock_mhz')
          .readAsStringSync()
          .trim();
      clockMhz = int.tryParse(rawClk);
    } catch (_) {}
    return (busyPct: busyPct, clockMhz: clockMhz);
  }

  static ({int? rssMb, int? anonMb}) readMemStatusMb() {
    if (!Platform.isAndroid && !Platform.isLinux) {
      return (rssMb: null, anonMb: null);
    }
    try {
      final raw = File('/proc/self/status').readAsStringSync();
      int? parseKb(String key) {
        final m = RegExp('^$key:\\s+(\\d+)\\s+kB', multiLine: true).firstMatch(raw);
        if (m == null) return null;
        return (int.tryParse(m.group(1)!) ?? 0) ~/ 1024;
      }

      final rss = parseKb('VmRSS');
      final anon = parseKb('RssAnon');
      if (rss != null) {
        return (rssMb: rss, anonMb: anon);
      }
    } catch (_) {}
    try {
      final raw = File('/proc/self/statm').readAsStringSync().trim();
      final parts = raw.split(RegExp(r'\s+'));
      if (parts.length < 2) return (rssMb: null, anonMb: null);
      final rssPages = int.tryParse(parts[1]);
      if (rssPages == null) return (rssMb: null, anonMb: null);
      return (rssMb: (rssPages * 4096) ~/ (1024 * 1024), anonMb: null);
    } catch (_) {
      return (rssMb: null, anonMb: null);
    }
  }
}

class LabPageReport {
  final List<LabBubbleResult> bubbles;
  final int detectedRawBoxes;
  final int imageWidth;
  final int imageHeight;
  final StageTiming timing;

  const LabPageReport({
    required this.bubbles,
    required this.detectedRawBoxes,
    required this.imageWidth,
    required this.imageHeight,
    required this.timing,
  });
}

/// Translation Lab v2 단일 파이프라인 서비스 (Dart 픽셀 루프 0)
class PipelineService {
  static final PipelineService instance = PipelineService._internal();
  PipelineService._internal();

  static const int _maxCacheEntries = 8;
  final LinkedHashMap<String, LabPageReport> _pageCache = LinkedHashMap();
  final Map<String, ({Future<LabPageReport> future, LlamaRequestPriority priority})> _inFlight = {};
  final Map<String, List<void Function(LabPageReport)>> _progressListeners = {};
  final Expando<bool> _telemetryRecordedReports = Expando<bool>();
  Future<void> _activeForeground = Future.value();
  Future<void> _foregroundSerialChain = Future.value();
  Future<void> _activePrefetchCpuOp = Future.value();
  int _prefetchEpoch = 0;
  int _activeForegroundCount = 0;

  String _makeCacheKey(
    String language,
    String cacheKey, {
    bool bubbleOnly = false,
  }) =>
      buildTranslationPipelineCacheKey(
        language,
        cacheKey,
        bubbleOnly: bubbleOnly,
      );

  bool isCached(String language, String cacheKey, {bool bubbleOnly = false}) =>
      _pageCache.containsKey(
        _makeCacheKey(language, cacheKey, bubbleOnly: bubbleOnly),
      );

  LabPageReport? getCached(
    String language,
    String cacheKey, {
    bool bubbleOnly = false,
  }) =>
      _pageCache[_makeCacheKey(language, cacheKey, bubbleOnly: bubbleOnly)];

  void clearCache() {
    _prefetchEpoch++;
    _pageCache.clear();
  }

  /// 주어진 언어(`ja`/`en`/`zh`) 번역에 필요한 최소 모델(검출+OCR+LLM)이 설치되어 있는지 확인합니다.
  Future<bool> hasRequiredModelsFor(String language) async {
    final detOk = await ComicDetectorEngine.instance.isInstalled();
    if (!detOk) return false;
    final ocrOk = switch (language) {
      'ja' => await MangaOcrNarEngine.instance.isInstalled() ||
          await MangaOcrEngine.instance.isInstalled(),
      'en' => await PpOcrV5Engine.instance.isInstalled(PpOcrSpec.en),
      'zh' => await PpOcrV5Engine.instance.isInstalled(PpOcrSpec.zh),
      _ => false,
    };
    if (!ocrOk) return false;
    if (language == 'ja') {
      return LlamaJaKoEngine.instance.isAnyInstalled();
    }
    return LlamaJaKoEngine.instance.isTierInstalled(LlamaTier.tier1);
  }

  /// 뷰어 종료 또는 메모리 압박 시 네이티브 LLM 가중치 언로드 및 캐시 정리
  Future<void> releaseRuntimeMemory() async {
    clearCache();
    try {
      await LlamaJaKoEngine.instance.unloadModel();
    } catch (_) {}
  }

  void _throwIfPrefetchStale(int? prefetchEpoch) {
    if (prefetchEpoch != null &&
        (prefetchEpoch != _prefetchEpoch || _activeForegroundCount > 0)) {
      throw const PrefetchPreemptedException();
    }
  }

  Future<T> _runTrackedCpuOp<T>(
    int? prefetchEpoch,
    Future<T> Function() action,
  ) async {
    _throwIfPrefetchStale(prefetchEpoch);
    if (prefetchEpoch == null) {
      return action();
    }
    final f = action();
    _activePrefetchCpuOp = f.then((_) {}, onError: (_) {});
    final res = await f;
    _throwIfPrefetchStale(prefetchEpoch);
    return res;
  }

  static String _normalizeEnglishMangaOcr(String raw) {
    var s = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (s.isEmpty) return s;

    // 하이픈 뒤 공백 제거 (예: OFF-THE- SHOULDER -> OFF-THE-SHOULDER)
    s = s.replaceAll(RegExp(r'([A-Za-z])-\s+([A-Za-z])'), r'$1-$2');
    // 과도한 마침표/말줄임표 정제 (.... -> ..., 앞선 점 제거)
    s = s.replaceAll(RegExp(r'\.{4,}'), '...');

    // 대문자 위주(ALL CAPS) 또는 OCR 대소문자 혼용(JuSt, WaSn't) 판별
    final letters = RegExp(r'[A-Za-z]').allMatches(s).length;
    final uppers = RegExp(r'[A-Z]').allMatches(s).length;
    final hasMixedCaseNoise = RegExp(r'[a-z][A-Z]').hasMatch(s);
    if (letters > 0 && (uppers / letters >= 0.6 || hasMixedCaseNoise)) {
      s = s.toLowerCase();
      // 문장 첫 글자 및 문장 부호(., !, ?) 뒤 첫 글자 대문자화
      var capNext = true;
      final buf = StringBuffer();
      for (var i = 0; i < s.length; i++) {
        final ch = s[i];
        final code = ch.codeUnitAt(0);
        final isLower = code >= 97 && code <= 122;
        if (capNext && isLower) {
          buf.write(ch.toUpperCase());
          capNext = false;
        } else {
          buf.write(ch);
          if (ch == '.' || ch == '!' || ch == '?') {
            capNext = true;
          } else if (ch != ' ' && ch != '"' && ch != "'" && ch != '(' && ch != '[') {
            capNext = false;
          }
        }
      }
      s = buf.toString();
      // 1인칭 대명사 I 및 축약형(I'm, I've, I'll, I'd) 복원
      s = s.replaceAllMapped(
        RegExp(r"\b(i)('m|'ve|'ll|'d)?\b"),
        (m) => 'I${m.group(2) ?? ''}',
      );
      // 자주 쓰이는 약어 대문자 유지
      s = s.replaceAllMapped(
        RegExp(r'\b(ok|tv|pc|hp|mp|sns|ai|id)\b'),
        (m) => m.group(1)!.toUpperCase(),
      );
    }
    return s;
  }

  static String _cleanKoreanOutput(String text) {
    return text
        .replaceAll(RegExp(r'[\u200B-\u200F\uFEFF]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static bool _isNoiseOcrText(String text, String language) {
    final s = text.trim();
    if (s.isEmpty) return true;
    if (language == 'en') {
      final letters = RegExp(r'[A-Za-z]').allMatches(s).length;
      if (letters < 2) return true;
    } else if (language == 'zh') {
      final cjk = RegExp(r'[\u4E00-\u9FFF]').allMatches(s).length;
      if (cjk < 1) return true;
    } else if (language == 'ja') {
      final jp = RegExp(r'[\u3040-\u30FF\u4E00-\u9FFF]').allMatches(s).length;
      if (jp < 1) return true;
    }
    return false;
  }

  Future<void> prefetchBytes({
    required Uint8List imageBytes,
    required String language,
    required String cacheKey,
    bool bubbleOnly = false,
  }) async {
    final fullKey = _makeCacheKey(language, cacheKey, bubbleOnly: bubbleOnly);
    if (_activeForegroundCount > 0 ||
        _pageCache.containsKey(fullKey) ||
        _inFlight.containsKey(fullKey)) {
      return;
    }
    try {
      await _activeForeground;
    } catch (_) {}
    if (_activeForegroundCount > 0 ||
        _pageCache.containsKey(fullKey) ||
        _inFlight.containsKey(fullKey)) {
      return;
    }
    final epoch = _prefetchEpoch;
    try {
      await _processBytesUncachedDeduped(
        imageBytes: imageBytes,
        language: language,
        fullKey: fullKey,
        priority: LlamaRequestPriority.prefetch,
        bubbleOnly: bubbleOnly,
        prefetchEpoch: epoch,
      );
    } catch (_) {}
  }

  Future<LabPageReport> processBytes({
    required Uint8List imageBytes,
    required String language,
    String? cacheKey,
    bool forceRefresh = false,
    bool bubbleOnly = false,
    void Function(LabPageReport partialReport)? onProgress,
  }) {
    if (cacheKey == null) {
      // 포그라운드 진입 즉시 진행 중인 백그라운드 프리패치를 무효화해 ORT/CPU 경합 차단
      _prefetchEpoch++;
      _activeForegroundCount++;
      final prev = _foregroundSerialChain;
      final f = prev.then(
        (_) => _runPipeline(
          imageBytes: imageBytes,
          language: language,
          priority: LlamaRequestPriority.foreground,
          bubbleOnly: bubbleOnly,
          onProgress: onProgress,
        ),
      ).whenComplete(() {
        _activeForegroundCount = math.max(0, _activeForegroundCount - 1);
      });
      _foregroundSerialChain = f.then((_) {}, onError: (_) {});
      _activeForeground = _foregroundSerialChain;
      return f;
    }
    final fullKey = _makeCacheKey(language, cacheKey, bubbleOnly: bubbleOnly);
    if (!forceRefresh) {
      final cached = _pageCache.remove(fullKey);
      if (cached != null) {
        _pageCache[fullKey] = cached;
        recordTelemetryIfNeeded(language, cached);
        return Future.value(cached);
      }
      // 동일 페이지가 이미 백그라운드 프리패치 중이고 다른 포그라운드 작업이 없다면
      // 진행 중인 연산을 파기하지 않고 합류(스트리밍 리스너만 연결)해 잔여 대기시간 단축
      final existing = _inFlight[fullKey];
      if (existing != null &&
          existing.priority == LlamaRequestPriority.prefetch &&
          _activeForegroundCount == 0) {
        if (onProgress != null) {
          (_progressListeners[fullKey] ??= []).add(onProgress);
        }
        return existing.future.then((report) {
          recordTelemetryIfNeeded(language, report);
          return report;
        }).catchError((Object err) {
          if (err is PrefetchPreemptedException) {
            if (identical(_inFlight[fullKey]?.future, existing.future)) {
              _inFlight.remove(fullKey);
            }
            return processBytes(
              imageBytes: imageBytes,
              language: language,
              cacheKey: cacheKey,
              forceRefresh: forceRefresh,
              bubbleOnly: bubbleOnly,
              onProgress: onProgress,
            );
          }
          throw err;
        });
      }
    } else {
      _pageCache.remove(fullKey);
    }
    // 다른 페이지 요청이므로 진행 중인 백그라운드 프리패치를 무효화해 ORT/CPU 경합 차단
    _prefetchEpoch++;
    _activeForegroundCount++;
    final prev = _foregroundSerialChain;
    final future = prev.then(
      (_) => _processBytesUncachedDeduped(
        imageBytes: imageBytes,
        language: language,
        fullKey: fullKey,
        priority: LlamaRequestPriority.foreground,
        bubbleOnly: bubbleOnly,
        onProgress: onProgress,
      ),
    ).whenComplete(() {
      _activeForegroundCount = math.max(0, _activeForegroundCount - 1);
    });
    _foregroundSerialChain = future.then((_) {}, onError: (_) {});
    _activeForeground = _foregroundSerialChain;
    return future;
  }

  Future<LabPageReport> _processBytesUncachedDeduped({
    required Uint8List imageBytes,
    required String language,
    required String fullKey,
    required LlamaRequestPriority priority,
    required bool bubbleOnly,
    int? prefetchEpoch,
    void Function(LabPageReport partialReport)? onProgress,
  }) {
    final existing = _inFlight[fullKey];
    if (existing != null) {
      final isUpgradeToForeground =
          priority == LlamaRequestPriority.foreground &&
          existing.priority == LlamaRequestPriority.prefetch;
      if (!isUpgradeToForeground) {
        return existing.future;
      }
    }
    if (onProgress != null) {
      (_progressListeners[fullKey] ??= []).add(onProgress);
    }
    late final Future<LabPageReport> future;
    future = _runPipeline(
      imageBytes: imageBytes,
      language: language,
      priority: priority,
      bubbleOnly: bubbleOnly,
      prefetchEpoch: prefetchEpoch,
      onProgress: (partial) {
        final listeners = _progressListeners[fullKey];
        if (listeners == null) return;
        for (final cb in List.of(listeners)) {
          cb(partial);
        }
      },
    ).then((report) {
      _pageCache.remove(fullKey);
      _pageCache[fullKey] = report;
      while (_pageCache.length > _maxCacheEntries) {
        _pageCache.remove(_pageCache.keys.first);
      }
      return report;
    }).whenComplete(() {
      _progressListeners.remove(fullKey);
      if (identical(_inFlight[fullKey]?.future, future)) {
        _inFlight.remove(fullKey);
      }
    });
    _inFlight[fullKey] = (future: future, priority: priority);
    return future;
  }

  Future<LabPageReport> _runPipeline({
    required Uint8List imageBytes,
    required String language,
    LlamaRequestPriority priority = LlamaRequestPriority.foreground,
    bool bubbleOnly = false,
    int? prefetchEpoch,
    void Function(LabPageReport partialReport)? onProgress,
  }) async {
    _throwIfPrefetchStale(prefetchEpoch);
    if (priority == LlamaRequestPriority.foreground) {
      // 직전 백그라운드 프리패치의 진행 중 단일 CPU/ORT 단계만 정리 대기 (중복 경합 방지)
      try {
        await _activePrefetchCpuOp;
      } catch (_) {}
    }
    final pageWatch = Stopwatch()..start();
    final useOnnxDetector = await ComicDetectorEngine.instance.isInstalled();
    late final Uint8List lumaBytes;
    late final int procW;
    late final int procH;
    late final int origW;
    late final int origH;
    late final double preprocessMs;
    late final double detectMs;
    late final List<rust_vision.TextBoxInput> boxes;
    Uint8List? rgb640Chw;

    if (useOnnxDetector) {
      final prep = await _runTrackedCpuOp(
        prefetchEpoch,
        () => rust_vision.preprocessForDetector(
          bytes: imageBytes,
          maxLongEdge: 2400,
        ),
      );
      if (prep == null) {
        return const LabPageReport(
          bubbles: [],
          detectedRawBoxes: 0,
          imageWidth: 1,
          imageHeight: 1,
          timing: StageTiming(preprocessMs: 0, detectMs: 0, ocrMs: 0, translateMs: 0),
        );
      }
      lumaBytes = prep.lumaBytes;
      rgb640Chw = prep.rgb640Chw;
      procW = prep.width;
      procH = prep.height;
      origW = prep.origWidth;
      origH = prep.origHeight;
      preprocessMs = prep.preprocessMs;

      final detWatch = Stopwatch()..start();
      final detected = await _runTrackedCpuOp(
        prefetchEpoch,
        () => ComicDetectorEngine.instance.detect(
          rgb640Chw: prep.rgb640Chw,
          targetWidth: procW,
          targetHeight: procH,
          language: language,
          textFreeThreshold: bubbleOnly ? 1.01 : 0.55,
        ),
      );
      detWatch.stop();
      detectMs = detWatch.elapsedMicroseconds / 1000.0;

      if (detected != null) {
        boxes = detected;
      } else {
        boxes = rust_vision.detectWhiteBubblesSync(
          lumaBytes: lumaBytes,
          width: procW,
          height: procH,
        );
      }
    } else {
      final prep = await rust_vision.preprocessAndDetectBubbles(
        bytes: imageBytes,
        maxLongEdge: 2400,
      );
      if (prep == null) {
        return const LabPageReport(
          bubbles: [],
          detectedRawBoxes: 0,
          imageWidth: 1,
          imageHeight: 1,
          timing: StageTiming(preprocessMs: 0, detectMs: 0, ocrMs: 0, translateMs: 0),
        );
      }
      lumaBytes = prep.lumaBytes;
      procW = prep.width;
      procH = prep.height;
      origW = prep.origWidth;
      origH = prep.origHeight;
      preprocessMs = prep.preprocessMs;
      detectMs = prep.detectMs;
      boxes = prep.bubbles;
    }

    // 2. 언어별 OCR 라우팅 (ja -> Rust Zero-Copy Manga-OCR Mobile 일괄/스트리밍 추론, en/zh -> PP-OCRv5)
    final ocrWatch = Stopwatch()..start();
    final extracted = <({Rect normRect, String text, String engine})>[];
    List<String>? streamedJaTranslations;
    List<String>? streamedJaEngines;
    var usedStreamingPipeline = false;
    double? firstBubbleMs;
    var totalRecoveredCount = 0;
    var totalWaveCount = 0;
    _ProcStatSample? streamProcStart;
    final streamWallWatch = Stopwatch();

    final cachedStyles = <Rect, BubbleVisualStyle>{};
    final cachedLineRects = <Rect, List<Rect>>{};

    if (language == 'ja') {
      if (await MangaOcrNarEngine.instance.isInstalled()) {
        final ocrBoxes = <rust_vision.TextBoxInput>[];
        final parentMap = <int>[];
        for (var i = 0; i < boxes.length; i++) {
          final box = boxes[i];
          final normRect = Rect.fromLTWH(
            (box.x / procW).clamp(0.0, 1.0),
            (box.y / procH).clamp(0.0, 1.0),
            (box.width / procW).clamp(0.0, 1.0),
            (box.height / procH).clamp(0.0, 1.0),
          );
          final style = _classifyBubbleStyle(lumaBytes, procW, procH, normRect);
          cachedStyles[normRect] = style;
          if (style == BubbleVisualStyle.floatingCg &&
              normRect.width > 0.18 &&
              normRect.height > 0.18) {
            final lineRects = _extractTightLineRects(lumaBytes, procW, procH, normRect);
            cachedLineRects[normRect] = lineRects;
            if (lineRects.length >= 2 && lineRects.length <= 8) {
              final isHorizontal = normRect.width > normRect.height * 1.6;
              final ordered = [...lineRects];
              if (!isHorizontal) {
                ordered.sort((a, b) => b.left.compareTo(a.left));
              } else {
                ordered.sort((a, b) => a.top.compareTo(b.top));
              }
              for (final lr in ordered) {
                final lx = (lr.left * procW).floor().clamp(0, procW - 2);
                final ly = (lr.top * procH).floor().clamp(0, procH - 2);
                final lw = (lr.width * procW).ceil().clamp(4, procW - lx);
                final lh = (lr.height * procH).ceil().clamp(4, procH - ly);
                ocrBoxes.add(rust_vision.TextBoxInput(x: lx, y: ly, width: lw, height: lh));
                parentMap.add(i);
              }
              continue;
            }
          }
          ocrBoxes.add(box);
          parentMap.add(i);
        }

        final canStreamWithLlama =
            boxes.length >= 4 && await LlamaJaKoEngine.instance.isAnyInstalled();

        if (canStreamWithLlama) {
          usedStreamingPipeline = true;
          streamProcStart = _ProcStatSample.capture(0);
          streamWallWatch.start();

          // 첫 웨이브는 2개로 빠르게 첫 말풍선 표시 및 CPU+NPU 중첩 시작.
          // 남은 말풍선이 8개 이하면 1회 배치로 묶어 웨이브 분할 오버헤드 최소화(예: 10개 -> [2, 8] 2웨이브).
          final boxSlicesByParent = <int, List<rust_vision.TextBoxInput>>{};
          for (var j = 0; j < ocrBoxes.length; j++) {
            boxSlicesByParent.putIfAbsent(parentMap[j], () => <rust_vision.TextBoxInput>[]).add(ocrBoxes[j]);
          }
          final parentWaves = <List<int>>[];
          var waveCursor = 0;
          while (waveCursor < boxes.length) {
            final remaining = boxes.length - waveCursor;
            final waveSize = parentWaves.isEmpty
                ? 2
                : (remaining <= 8 ? remaining : 6);
            final end = math.min(waveCursor + waveSize, boxes.length);
            parentWaves.add([for (var k = waveCursor; k < end; k++) k]);
            waveCursor = end;
          }
          totalWaveCount = parentWaves.length;

          final txOutByParent = <int, String>{};
          final txEngByParent = <int, String>{};
          final srcByParent = <int, ({Rect normRect, String text})>{};
          Future<void> txChain = Future.value();
          var streamPreempted = false;

          for (final waveParents in parentWaves) {
            _throwIfPrefetchStale(prefetchEpoch);
            if (streamPreempted) break;
            final waveOcrBoxes = <rust_vision.TextBoxInput>[];
            final waveOcrParentMap = <int>[];
            for (final pIdx in waveParents) {
              for (final b in boxSlicesByParent[pIdx] ?? const <rust_vision.TextBoxInput>[]) {
                waveOcrBoxes.add(b);
                waveOcrParentMap.add(pIdx);
              }
            }
            if (waveOcrBoxes.isEmpty) continue;

            final waveTextsRaw = await _runTrackedCpuOp(
              prefetchEpoch,
              () => MangaOcrNarEngine.instance.recognizePageBoxes(
                lumaBytes: lumaBytes,
                width: procW,
                height: procH,
                boxes: waveOcrBoxes,
              ),
            );
            if (waveTextsRaw == null) continue;

            final grouped = <int, List<String>>{};
            for (var j = 0; j < waveOcrBoxes.length && j < waveTextsRaw.length; j++) {
              final pIdx = waveOcrParentMap[j];
              final cleaned = _collapseOcrRepetition(waveTextsRaw[j].trim());
              if (cleaned.isNotEmpty) {
                grouped.putIfAbsent(pIdx, () => <String>[]).add(cleaned);
              }
            }

            final waveBubbleIndices = <int>[];
            final waveBubbleTexts = <String>[];
            for (final pIdx in waveParents) {
              final parts = grouped[pIdx];
              if (parts == null || parts.isEmpty) continue;
              final recognized = parts.join('');
              if (!_isNoiseOcrText(recognized, language)) {
                final box = boxes[pIdx];
                final normRect = Rect.fromLTWH(
                  (box.x / procW).clamp(0.0, 1.0),
                  (box.y / procH).clamp(0.0, 1.0),
                  (box.width / procW).clamp(0.0, 1.0),
                  (box.height / procH).clamp(0.0, 1.0),
                );
                extracted.add((
                  normRect: normRect,
                  text: recognized,
                  engine: 'Manga-OCR NAR INT8 (Rust)',
                ));
                srcByParent[pIdx] = (normRect: normRect, text: recognized);
                waveBubbleIndices.add(pIdx);
                waveBubbleTexts.add(recognized);
              }
            }

            if (waveBubbleTexts.isNotEmpty) {
              txChain = txChain.then((_) async {
                if (streamPreempted) return;
                try {
                  final res = await JaTranslationRouter.live.translateJaBatch(
                    waveBubbleTexts,
                    priority: priority,
                  );
                  totalRecoveredCount += res.recoveredCount;
                  for (var k = 0; k < waveBubbleIndices.length; k++) {
                    txOutByParent[waveBubbleIndices[k]] = res.translations[k];
                    txEngByParent[waveBubbleIndices[k]] = res.engines[k];
                  }
                  firstBubbleMs ??= pageWatch.elapsedMicroseconds / 1000.0;
                  if (onProgress != null && txOutByParent.isNotEmpty) {
                    final partialBubbles = <LabBubbleResult>[];
                    for (var bi = 0; bi < boxes.length; bi++) {
                      final translated = txOutByParent[bi];
                      final src = srcByParent[bi];
                      if (translated == null || src == null) continue;
                      final style = cachedStyles[src.normRect] ??
                          _classifyBubbleStyle(lumaBytes, procW, procH, src.normRect);
                      final lineRects = style == BubbleVisualStyle.floatingCg
                          ? (cachedLineRects[src.normRect] ?? const <Rect>[])
                          : const <Rect>[];
                      var avgLuma = 255;
                      var bgTintColor = const Color(0x70282828);
                      if (style == BubbleVisualStyle.floatingCg) {
                        if (rgb640Chw != null) {
                          final rgb = _sampleBorderRgbFromChw640(rgb640Chw, src.normRect);
                          avgLuma = rgb.luma;
                          bgTintColor = Color.fromARGB(135, rgb.r, rgb.g, rgb.b);
                        } else {
                          avgLuma = _sampleBorderLuma(lumaBytes, procW, procH, src.normRect);
                          bgTintColor = Color.fromARGB(120, avgLuma, avgLuma, avgLuma);
                        }
                      }
                      partialBubbles.add(
                        LabBubbleResult(
                          normalizedRect: src.normRect,
                          originalText: src.text,
                          translatedText: translated,
                          ocrEngine: 'Manga-OCR NAR INT8 (Rust)',
                          translatorEngine: txEngByParent[bi] ?? '',
                          visualStyle: style,
                          lineRects: lineRects,
                          avgBgLuma: avgLuma,
                          bgTintColor: bgTintColor,
                        ),
                      );
                    }
                    onProgress(
                      LabPageReport(
                        bubbles: partialBubbles,
                        detectedRawBoxes: boxes.length,
                        imageWidth: origW,
                        imageHeight: origH,
                        timing: StageTiming(
                          preprocessMs: preprocessMs,
                          detectMs: detectMs,
                          ocrMs: ocrWatch.elapsedMicroseconds / 1000.0,
                          translateMs: math.max(
                            0.0,
                            (streamWallWatch.elapsedMicroseconds / 1000.0) -
                                (ocrWatch.elapsedMicroseconds / 1000.0),
                          ),
                          firstBubbleMs: firstBubbleMs,
                          recoveredCount: totalRecoveredCount,
                          waveCount: totalWaveCount,
                        ),
                      ),
                    );
                  }
                } on PrefetchPreemptedException {
                  streamPreempted = true;
                }
              });
            }
          }

          ocrWatch.stop();
          await txChain;
          streamWallWatch.stop();
          if (streamPreempted) {
            throw const PrefetchPreemptedException();
          }

          streamedJaTranslations = <String>[];
          streamedJaEngines = <String>[];
          for (final pIdx in [
            for (var i = 0; i < boxes.length; i++)
              if (txOutByParent.containsKey(i)) i,
          ]) {
            streamedJaTranslations.add(txOutByParent[pIdx]!);
            streamedJaEngines.add(txEngByParent[pIdx]!);
          }
        } else {
          final narTexts = await _runTrackedCpuOp(
            prefetchEpoch,
            () => MangaOcrNarEngine.instance.recognizePageBoxes(
              lumaBytes: lumaBytes,
              width: procW,
              height: procH,
              boxes: ocrBoxes,
            ),
          );
          if (narTexts != null) {
            final grouped = <int, List<String>>{};
            for (var j = 0; j < ocrBoxes.length && j < narTexts.length; j++) {
              final pIdx = parentMap[j];
              final cleaned = _collapseOcrRepetition(narTexts[j].trim());
              if (cleaned.isNotEmpty) {
                grouped.putIfAbsent(pIdx, () => <String>[]).add(cleaned);
              }
            }
            for (var i = 0; i < boxes.length; i++) {
              final parts = grouped[i];
              if (parts == null || parts.isEmpty) continue;
              final recognized = parts.join('');
              if (!_isNoiseOcrText(recognized, language)) {
                final box = boxes[i];
                final normRect = Rect.fromLTWH(
                  (box.x / procW).clamp(0.0, 1.0),
                  (box.y / procH).clamp(0.0, 1.0),
                  (box.width / procW).clamp(0.0, 1.0),
                  (box.height / procH).clamp(0.0, 1.0),
                );
                extracted.add((
                  normRect: normRect,
                  text: recognized,
                  engine: 'Manga-OCR NAR INT8 (Rust)',
                ));
              }
            }
          }
        }
      } else {
        final validBoxes = <rust_vision.TextBoxInput>[];
        final crops224 = <Uint8List>[];
        for (final box in boxes) {
          final crop224 = rust_vision.cropBubbleForMangaOcrSync(
            lumaBytes: lumaBytes,
            width: procW,
            height: procH,
            boxX: box.x,
            boxY: box.y,
            boxW: box.width,
            boxH: box.height,
            targetSize: 224,
          );
          if (crop224 != null) {
            validBoxes.add(box);
            crops224.add(crop224);
          }
        }
        final batchTexts = await MangaOcrEngine.instance.recognizeBatchLuma224(crops224);
        if (batchTexts != null) {
          for (var i = 0; i < validBoxes.length && i < batchTexts.length; i++) {
            final recognized = batchTexts[i];
            if (!_isNoiseOcrText(recognized, language)) {
              final box = validBoxes[i];
              final normRect = Rect.fromLTWH(
                (box.x / procW).clamp(0.0, 1.0),
                (box.y / procH).clamp(0.0, 1.0),
                (box.width / procW).clamp(0.0, 1.0),
                (box.height / procH).clamp(0.0, 1.0),
              );
              extracted.add((
                normRect: normRect,
                text: recognized.trim(),
                engine: 'Manga-OCR Mobile (Rust)',
              ));
            }
          }
        }
      }
    } else {
      final allCrops = <rust_vision.CleanedLineCrop>[];
      final cropRanges = <({int boxIdx, int start, int count})>[];
      for (var i = 0; i < boxes.length; i++) {
        final box = boxes[i];
        final lineCrops = language == 'zh'
            ? ZhLineCropper.extractLineCrops(
                lumaBytes: lumaBytes,
                width: procW,
                height: procH,
                boxX: box.x,
                boxY: box.y,
                boxW: box.width,
                boxH: box.height,
              )
            : rust_vision.extractHorizontalLineCropsSync(
                lumaBytes: lumaBytes,
                width: procW,
                height: procH,
                boxX: box.x,
                boxY: box.y,
                boxW: box.width,
                boxH: box.height,
              );
        final start = allCrops.length;
        allCrops.addAll(lineCrops);
        cropRanges.add((boxIdx: i, start: start, count: lineCrops.length));
      }

      final batchTexts = await _runTrackedCpuOp(
        prefetchEpoch,
        () => PpOcrV5Engine.instance.recognizeLumaLinesBatch(
          lines: allCrops,
          language: language,
          minConfidence: language == 'en' ? 0.40 : 0.55,
        ),
      );

      for (final range in cropRanges) {
        final parts = <String>[];
        for (var j = 0; j < range.count; j++) {
          final idx = range.start + j;
          final txt = idx < batchTexts.length ? batchTexts[idx] : null;
          if (txt != null && txt.isNotEmpty) parts.add(txt);
        }
        String? recognized;
        if (parts.isNotEmpty) {
          recognized = language == 'en' ? parts.join(' ') : parts.join('');
        }
        if (recognized != null && !_isNoiseOcrText(recognized, language)) {
          final box = boxes[range.boxIdx];
          final normRect = Rect.fromLTWH(
            (box.x / procW).clamp(0.0, 1.0),
            (box.y / procH).clamp(0.0, 1.0),
            (box.width / procW).clamp(0.0, 1.0),
            (box.height / procH).clamp(0.0, 1.0),
          );
          extracted.add((
            normRect: normRect,
            text: recognized.trim(),
            engine: 'PP-OCRv5 ($language)',
          ));
        }
      }
    }
    if (ocrWatch.isRunning) {
      ocrWatch.stop();
    }

    // 3. 언어별 고속 번역 라우팅
    //    ja -> 0순위 Rust Dict + Dart Fast-Path (0ms) -> 1순위 LlamaJaKoEngine -> 2순위 Legacy (mT5 -> Fumeto -> NLLB)
    final txWatch = Stopwatch()..start();
    final txProcStart = streamProcStart ?? _ProcStatSample.capture(0);
    final finalBubbles = <LabBubbleResult>[];

    if (extracted.isNotEmpty) {
      final rawTexts = extracted.map((e) => e.text).toList();
      final resolvedTexts = List<String>.filled(extracted.length, '');
      final txEngines = List<String>.filled(extracted.length, '');

      if (language == 'ja') {
        if (streamedJaTranslations != null &&
            streamedJaEngines != null &&
            streamedJaTranslations.length == extracted.length) {
          for (var i = 0; i < extracted.length; i++) {
            resolvedTexts[i] = streamedJaTranslations[i];
            txEngines[i] = streamedJaEngines[i];
          }
        } else {
          final jaResult = await JaTranslationRouter.live.translateJaBatch(
            rawTexts,
            priority: priority,
          );
          totalRecoveredCount += jaResult.recoveredCount;
          for (var i = 0; i < extracted.length; i++) {
            resolvedTexts[i] = jaResult.translations[i];
            txEngines[i] = jaResult.engines[i];
          }
        }
      } else {
        final needNmtIndices = <int>[];
        final needNmtTexts = <String>[];

        for (var i = 0; i < extracted.length; i++) {
          needNmtIndices.add(i);
          final cleanedSrc = language == 'en'
              ? _normalizeEnglishMangaOcr(extracted[i].text)
              : extracted[i].text.replaceAll(RegExp(r'\s+'), ' ').trim();
          needNmtTexts.add(cleanedSrc);
        }

        if (needNmtTexts.isNotEmpty) {
          List<String>? nmtOut;
          var usedEngineLabel = '모델 미설치';

          // 1순위: HY-MT1.5 1.6B (Tier 1) — CJK+EN 다국어(en2ko / zh2ko) 지원
          if ((language == 'en' || language == 'zh') &&
              await LlamaJaKoEngine.instance.isTierInstalled(LlamaTier.tier1)) {
            final llamaResp = await LlamaJaKoEngine.instance.translateBatch(
              needNmtTexts,
              priority: priority,
              preferredTier: LlamaTier.tier1,
              profileIdOverride: language == 'zh'
                  ? 'hymt_official_single_zh'
                  : 'hymt_official_single',
            );
            if (llamaResp != null &&
                llamaResp.translations.length == needNmtTexts.length) {
              nmtOut = llamaResp.translations;
              totalRecoveredCount += llamaResp.recoveredIndices.length;
              usedEngineLabel =
                  'HY-MT1.5 1.6B (${llamaResp.activeBackend.toUpperCase()})';
            }
          }

          for (var j = 0; j < needNmtIndices.length; j++) {
            final idx = needNmtIndices[j];
            if (nmtOut != null && j < nmtOut.length) {
              resolvedTexts[idx] = _cleanKoreanOutput(nmtOut[j]);
              txEngines[idx] = usedEngineLabel;
            } else {
              resolvedTexts[idx] = extracted[idx].text;
              txEngines[idx] = '모델 미설치';
            }
          }
        }
      }

      final styles = [
        for (var i = 0; i < extracted.length; i++)
          cachedStyles[extracted[i].normRect] ??
              _classifyBubbleStyle(lumaBytes, procW, procH, extracted[i].normRect),
      ];
      final hasFloatingCg = styles.any((s) => s == BubbleVisualStyle.floatingCg);
      final tinyRgba = (hasFloatingCg && rgb640Chw == null)
          ? await _decodeTinyRgba64(imageBytes)
          : null;

      for (var i = 0; i < extracted.length; i++) {
        final style = styles[i];
        final lineRects = style == BubbleVisualStyle.floatingCg
            ? (cachedLineRects[extracted[i].normRect] ??
                _extractTightLineRects(
                  lumaBytes,
                  procW,
                  procH,
                  extracted[i].normRect,
                ))
            : const <Rect>[];
        var avgLuma = 255;
        var bgTintColor = const Color(0x70282828);
        if (style == BubbleVisualStyle.floatingCg) {
          if (rgb640Chw != null) {
            final rgb = _sampleBorderRgbFromChw640(
              rgb640Chw,
              extracted[i].normRect,
            );
            avgLuma = rgb.luma;
            bgTintColor = Color.fromARGB(135, rgb.r, rgb.g, rgb.b);
          } else if (tinyRgba != null) {
            final rgb = _sampleBorderRgb(
              tinyRgba.rgba,
              tinyRgba.w,
              tinyRgba.h,
              extracted[i].normRect,
            );
            avgLuma = rgb.luma;
            bgTintColor = Color.fromARGB(135, rgb.r, rgb.g, rgb.b);
          } else {
            avgLuma = _sampleBorderLuma(lumaBytes, procW, procH, extracted[i].normRect);
            bgTintColor = Color.fromARGB(120, avgLuma, avgLuma, avgLuma);
          }
        }
        finalBubbles.add(
          LabBubbleResult(
            normalizedRect: extracted[i].normRect,
            originalText: extracted[i].text,
            translatedText: resolvedTexts[i],
            ocrEngine: extracted[i].engine,
            translatorEngine: txEngines[i],
            visualStyle: style,
            lineRects: lineRects,
            avgBgLuma: avgLuma,
            bgTintColor: bgTintColor,
          ),
        );
      }
    }
    txWatch.stop();
    final ocrMs = ocrWatch.elapsedMicroseconds / 1000.0;
    final txMs = usedStreamingPipeline
        ? math.max(0.0, (streamWallWatch.elapsedMicroseconds / 1000.0) - ocrMs)
        : txWatch.elapsedMicroseconds / 1000.0;
    final cpuSampleWallMs = usedStreamingPipeline
        ? (streamWallWatch.elapsedMicroseconds / 1000.0)
        : txMs;
    final txProcEnd = _ProcStatSample.capture(txWatch.elapsedMicroseconds);
    final totalCores = Platform.numberOfProcessors.clamp(1, 64);
    final memStatus = _ProcStatSample.readMemStatusMb();
    final gpuStatus = _ProcStatSample.readGpuStatus();
    final resParts = <String>[];
    double? cpuUtilPct;
    double? cpuCoresUsed;
    if (txProcStart != null && txProcEnd != null && cpuSampleWallMs > 5.0) {
      final dTicks = (txProcEnd.cpuTicks - txProcStart.cpuTicks).clamp(0, 1 << 30);
      final cpuMs = dTicks * 10.0;
      final coresUsed = (cpuMs / cpuSampleWallMs).clamp(0.0, totalCores.toDouble());
      final utilPct = ((coresUsed / totalCores) * 100.0).clamp(0.0, 100.0);
      cpuCoresUsed = coresUsed;
      cpuUtilPct = utilPct;
      resParts.add(
        'CPU ${utilPct.toStringAsFixed(0)}%(${coresUsed.toStringAsFixed(1)}/$totalCores)',
      );
    } else {
      resParts.add('CPU $totalCores코어');
    }
    final llama = LlamaJaKoEngine.instance;
    final activeBackend = llama.lastActiveBackend?.toLowerCase();
    final layers = llama.lastOffloadedLayers;

    if (gpuStatus.busyPct != null) {
      final clk = gpuStatus.clockMhz != null ? ',${gpuStatus.clockMhz}MHz' : '';
      final gpuTag = (activeBackend == 'vulkan' || activeBackend == 'opencl')
          ? ',${activeBackend!.toUpperCase()} $layers층'
          : '';
      resParts.add('GPU ${gpuStatus.busyPct}%$clk$gpuTag');
    } else if (activeBackend == 'vulkan' || activeBackend == 'opencl') {
      resParts.add('GPU ${activeBackend!.toUpperCase()} $layers층');
    } else {
      resParts.add('GPU 0%');
    }

    if (activeBackend == 'htp') {
      resParts.add('NPU HTP(${layers > 0 ? "$layers층 활성" : "활성"})');
    } else {
      resParts.add('NPU 0%');
    }

    if (llama.lastTokensPerSec != null && llama.lastTokensPerSec! > 0) {
      resParts.add('${llama.lastTokensPerSec!.toStringAsFixed(1)} c/s');
    }
    if (memStatus.rssMb != null) {
      if (memStatus.anonMb != null) {
        resParts.add('RAM ${memStatus.anonMb}MB(RSS ${memStatus.rssMb}MB)');
      } else {
        resParts.add('RSS ${memStatus.rssMb}MB');
      }
    }

    if (usedStreamingPipeline) {
      final firstTag = firstBubbleMs != null
          ? '첫표시 ${firstBubbleMs!.toStringAsFixed(0)}ms'
          : '';
      resParts.add(
        '스트리밍(${totalWaveCount}W${firstTag.isNotEmpty ? ", $firstTag" : ""})',
      );
    }
    if (usedStreamingPipeline || totalRecoveredCount > 0) {
      resParts.add('복구 $totalRecoveredCount건');
    }

    final report = LabPageReport(
      bubbles: finalBubbles,
      detectedRawBoxes: boxes.length,
      imageWidth: origW,
      imageHeight: origH,
      timing: StageTiming(
        preprocessMs: preprocessMs,
        detectMs: detectMs,
        ocrMs: ocrMs,
        translateMs: txMs,
        firstBubbleMs: firstBubbleMs,
        recoveredCount: totalRecoveredCount,
        waveCount: totalWaveCount,
        resourceSummary: resParts.join(' · '),
        cpuUtilPct: cpuUtilPct,
        cpuCoresUsed: cpuCoresUsed,
        cpuTotalCores: totalCores,
        gpuBusyPct: gpuStatus.busyPct,
        gpuClockMhz: gpuStatus.clockMhz,
        activeBackend: activeBackend,
        offloadedLayers: layers,
        charsPerSec: (llama.lastTokensPerSec != null && llama.lastTokensPerSec! > 0)
            ? llama.lastTokensPerSec
            : null,
        ramAnonMb: memStatus.anonMb,
        ramRssMb: memStatus.rssMb,
        usedStreaming: usedStreamingPipeline,
      ),
    );
    if (priority == LlamaRequestPriority.foreground && finalBubbles.isNotEmpty) {
      recordTelemetryIfNeeded(language, report);
    }
    return report;
  }

  /// 프리패치 캐시에서 꺼내 실제로 화면에 표시된 페이지도 1회만 텔레메트리에 적재
  void recordTelemetryIfNeeded(String language, LabPageReport report) {
    if (report.bubbles.isEmpty) return;
    if (_telemetryRecordedReports[report] == true) return;
    _telemetryRecordedReports[report] = true;
    unawaited(
      TranslationTelemetryService.instance.recordPageBubbles(
        language: language,
        bubbles: report.bubbles,
        activeBackend: report.timing.activeBackend,
        recoveredCount: report.timing.recoveredCount,
      ),
    );
  }

  BubbleVisualStyle _classifyBubbleStyle(
    Uint8List luma,
    int w,
    int h,
    Rect normRect,
  ) {
    if (luma.length < w * h || w <= 0 || h <= 0) {
      return BubbleVisualStyle.whiteBubble;
    }
    final x0 = (normRect.left * w).round().clamp(0, w - 1);
    final y0 = (normRect.top * h).round().clamp(0, h - 1);
    final x1 = (normRect.right * w).round().clamp(x0 + 1, w);
    final y1 = (normRect.bottom * h).round().clamp(y0 + 1, h);
    final bw = x1 - x0;
    final bh = y1 - y0;

    final insetX = (bw * 0.05).round();
    final insetY = (bh * 0.05).round();
    final sx0 = (x0 + insetX).clamp(0, w - 1);
    final sy0 = (y0 + insetY).clamp(0, h - 1);
    final sx1 = (x1 - insetX).clamp(sx0 + 1, w);
    final sy1 = (y1 - insetY).clamp(sy0 + 1, h);

    var totalBright = 0;
    var edgeBright = 0;
    var edgeDark = 0;
    var edgeCount = 0;
    const grid = 8;

    for (var gy = 0; gy < grid; gy++) {
      final py = sy0 + ((sy1 - sy0 - 1) * gy) ~/ (grid - 1);
      for (var gx = 0; gx < grid; gx++) {
        final px = sx0 + ((sx1 - sx0 - 1) * gx) ~/ (grid - 1);
        final v = luma[py * w + px];
        if (v >= 210) totalBright++;
        final isEdge = gy == 0 || gy == grid - 1 || gx == 0 || gx == grid - 1;
        if (isEdge) {
          edgeCount++;
          if (v >= 210) edgeBright++;
          if (v <= 45) edgeDark++;
        }
      }
    }

    final totalBrightRatio = totalBright / (grid * grid);
    final edgeBrightRatio = edgeCount > 0 ? edgeBright / edgeCount : 0.0;
    final edgeDarkRatio = edgeCount > 0 ? edgeDark / edgeCount : 0.0;

    if (edgeBrightRatio >= 0.62) {
      return BubbleVisualStyle.whiteBubble;
    }
    if (edgeDarkRatio >= 0.65 && totalBrightRatio <= 0.35) {
      return BubbleVisualStyle.darkBubble;
    }
    return BubbleVisualStyle.floatingCg;
  }

  /// Manga-OCR 디코딩 중 발생한 비정상 반복 음절/한자 중복 정제
  String _collapseOcrRepetition(String text) {
    if (text.length < 4) return text;
    // 1) 3회 이상 연속되는 동일 한자/가나 축약 (例: ししし -> し, たたた -> た)
    var out = text.replaceAllMapped(
      RegExp(r'([\u3040-\u30ff\u4e00-\u9fff])\1{2,}'),
      (m) => m.group(1)!,
    );
    // 2) 비정상 연속 한자 중복 축약 (정상 반복어 人々/色々/時々/日々/年々/段々/徐々/堂々/続々 제외)
    const validKanjiDoubles = {'人', '色', '時', '日', '年', '段', '徐', '堂', '続', '次', '様', '代', '方'};
    out = out.replaceAllMapped(
      RegExp(r'([\u4e00-\u9fff])\1'),
      (m) => validKanjiDoubles.contains(m.group(1)) ? m.group(0)! : m.group(1)!,
    );
    return out;
  }

  Future<({Uint8List rgba, int w, int h})?> _decodeTinyRgba64(
    Uint8List imageBytes,
  ) async {
    try {
      final codec = await instantiateImageCodec(
        imageBytes,
        targetWidth: 64,
        targetHeight: 64,
      );
      final frame = await codec.getNextFrame();
      final img = frame.image;
      final bd = await img.toByteData(format: ImageByteFormat.rawRgba);
      final w = img.width;
      final h = img.height;
      img.dispose();
      codec.dispose();
      if (bd == null) return null;
      return (rgba: bd.buffer.asUint8List(), w: w, h: h);
    } catch (_) {
      return null;
    }
  }

  ({int r, int g, int b, int luma}) _sampleBorderRgb(
    Uint8List rgba,
    int w,
    int h,
    Rect normRect,
  ) {
    if (rgba.length < w * h * 4 || w <= 2 || h <= 2) {
      return (r: 40, g: 40, b: 40, luma: 40);
    }
    final x0 = (normRect.left * w).round().clamp(0, w - 1);
    final y0 = (normRect.top * h).round().clamp(0, h - 1);
    final x1 = (normRect.right * w).round().clamp(x0 + 1, w - 1);
    final y1 = (normRect.bottom * h).round().clamp(y0 + 1, h - 1);
    var sr = 0;
    var sg = 0;
    var sb = 0;
    var cnt = 0;
    void addPx(int px, int py) {
      final off = (py * w + px) * 4;
      sr += rgba[off];
      sg += rgba[off + 1];
      sb += rgba[off + 2];
      cnt++;
    }

    for (var i = 0; i < 4; i++) {
      final px = x0 + ((x1 - x0) * i) ~/ 3;
      final py = y0 + ((y1 - y0) * i) ~/ 3;
      addPx(px, y0);
      addPx(px, y1);
      addPx(x0, py);
      addPx(x1, py);
    }
    final r = (sr ~/ cnt).clamp(0, 255);
    final g = (sg ~/ cnt).clamp(0, 255);
    final b = (sb ~/ cnt).clamp(0, 255);
    final luma = (0.299 * r + 0.587 * g + 0.114 * b).round().clamp(0, 255);
    return (r: r, g: g, b: b, luma: luma);
  }

  ({int r, int g, int b, int luma}) _sampleBorderRgbFromChw640(
    Uint8List rgb640Chw,
    Rect normRect,
  ) {
    const dim = 640;
    const plane = dim * dim;
    if (rgb640Chw.length < 3 * plane) {
      return (r: 40, g: 40, b: 40, luma: 40);
    }
    final x0 = (normRect.left * dim).round().clamp(0, dim - 1);
    final y0 = (normRect.top * dim).round().clamp(0, dim - 1);
    final x1 = (normRect.right * dim).round().clamp(x0, dim - 1);
    final y1 = (normRect.bottom * dim).round().clamp(y0, dim - 1);
    var sr = 0;
    var sg = 0;
    var sb = 0;
    var cnt = 0;
    void addPx(int x, int y) {
      final p = y * dim + x;
      sr += rgb640Chw[p];
      sg += rgb640Chw[plane + p];
      sb += rgb640Chw[2 * plane + p];
      cnt++;
    }
    for (var i = 0; i < 4; i++) {
      final px = x0 + ((x1 - x0) * i) ~/ 3;
      final py = y0 + ((y1 - y0) * i) ~/ 3;
      addPx(px, y0);
      addPx(px, y1);
      addPx(x0, py);
      addPx(x1, py);
    }
    final r = (sr ~/ cnt).clamp(0, 255);
    final g = (sg ~/ cnt).clamp(0, 255);
    final b = (sb ~/ cnt).clamp(0, 255);
    final luma = (0.299 * r + 0.587 * g + 0.114 * b).round().clamp(0, 255);
    return (r: r, g: g, b: b, luma: luma);
  }

  int _sampleBorderLuma(Uint8List luma, int w, int h, Rect normRect) {
    if (luma.length < w * h || w <= 2 || h <= 2) return 40;
    final x0 = (normRect.left * w).round().clamp(0, w - 1);
    final y0 = (normRect.top * h).round().clamp(0, h - 1);
    final x1 = (normRect.right * w).round().clamp(x0 + 1, w - 1);
    final y1 = (normRect.bottom * h).round().clamp(y0 + 1, h - 1);
    var sum = 0;
    var cnt = 0;
    for (var i = 0; i < 4; i++) {
      final px = x0 + ((x1 - x0) * i) ~/ 3;
      final py = y0 + ((y1 - y0) * i) ~/ 3;
      sum += luma[y0 * w + px] + luma[y1 * w + px] + luma[py * w + x0] + luma[py * w + x1];
      cnt += 4;
    }
    return (sum ~/ cnt).clamp(0, 255);
  }

  /// CG 플로팅 텍스트 박스 내부에서 실제 글자 획이 있는 세로/가로 줄별 타이트 영역 추출
  List<Rect> _extractTightLineRects(
    Uint8List luma,
    int w,
    int h,
    Rect normRect,
  ) {
    if (luma.length < w * h || w <= 2 || h <= 2) {
      return [normRect];
    }
    final x0 = (normRect.left * w).round().clamp(0, w - 2);
    final y0 = (normRect.top * h).round().clamp(0, h - 2);
    final x1 = (normRect.right * w).round().clamp(x0 + 2, w - 1);
    final y1 = (normRect.bottom * h).round().clamp(y0 + 2, h - 1);
    final bw = x1 - x0;
    final bh = y1 - y0;
    if (bw < 8 || bh < 8) return [normRect];

    final isHorizontal = bw > bh * 1.6;
    const edgeDiffTh = 26;

    if (!isHorizontal) {
      // 세로쓰기: X축 열(column)별 고대비 획 밀도 프로젝션
      final colHits = List<int>.filled(bw, 0);
      for (var dy = 0; dy < bh; dy++) {
        final rowOff = (y0 + dy) * w;
        for (var dx = 0; dx < bw; dx++) {
          final idx = rowOff + x0 + dx;
          final v = luma[idx];
          final diffX = (v - luma[idx + 1]).abs();
          final diffY = (v - luma[idx + w]).abs();
          if (diffX >= edgeDiffTh || diffY >= edgeDiffTh) {
            colHits[dx]++;
          }
        }
      }
      final colTh = math.max(2, (bh * 0.04).round());
      final active = [for (final c in colHits) c >= colTh];
      // 작은 간격(<= 2px) 병합
      var gap = 0;
      for (var i = 0; i < bw; i++) {
        if (!active[i]) {
          gap++;
        } else {
          if (gap > 0 && gap <= 2 && i > gap) {
            for (var g = i - gap; g < i; g++) {
              active[g] = true;
            }
          }
          gap = 0;
        }
      }

      final rects = <Rect>[];
      var i = 0;
      while (i < bw) {
        if (!active[i]) {
          i++;
          continue;
        }
        final sx = i;
        while (i < bw && active[i]) {
          i++;
        }
        final ex = i;
        if (ex - sx < 4) continue;

        // 해당 열 구간의 Y 상하단 타이트화
        var minY = bh;
        var maxY = -1;
        for (var dy = 0; dy < bh; dy++) {
          final rowOff = (y0 + dy) * w;
          var rowHits = 0;
          for (var dx = sx; dx < ex; dx++) {
            final idx = rowOff + x0 + dx;
            final v = luma[idx];
            if ((v - luma[idx + 1]).abs() >= edgeDiffTh ||
                (v - luma[idx + w]).abs() >= edgeDiffTh) {
              rowHits++;
            }
          }
          if (rowHits >= 1) {
            if (dy < minY) minY = dy;
            if (dy > maxY) maxY = dy;
          }
        }
        if (maxY <= minY) continue;
        final rx0 = ((x0 + sx - 2) / w).clamp(0.0, 1.0);
        final ry0 = ((y0 + minY - 2) / h).clamp(0.0, 1.0);
        final rx1 = ((x0 + ex + 2) / w).clamp(rx0 + 0.005, 1.0);
        final ry1 = ((y0 + maxY + 3) / h).clamp(ry0 + 0.005, 1.0);
        rects.add(Rect.fromLTRB(rx0, ry0, rx1, ry1));
      }
      return rects.isNotEmpty ? rects : [normRect];
    } else {
      // 가로쓰기 자막: Y축 행(row)별 프로젝션
      final rowHits = List<int>.filled(bh, 0);
      for (var dy = 0; dy < bh; dy++) {
        final rowOff = (y0 + dy) * w;
        for (var dx = 0; dx < bw; dx++) {
          final idx = rowOff + x0 + dx;
          final v = luma[idx];
          if ((v - luma[idx + 1]).abs() >= edgeDiffTh ||
              (v - luma[idx + w]).abs() >= edgeDiffTh) {
            rowHits[dy]++;
          }
        }
      }
      final rowTh = math.max(2, (bw * 0.04).round());
      final active = [for (final r in rowHits) r >= rowTh];
      var gap = 0;
      for (var i = 0; i < bh; i++) {
        if (!active[i]) {
          gap++;
        } else {
          if (gap > 0 && gap <= 2 && i > gap) {
            for (var g = i - gap; g < i; g++) {
              active[g] = true;
            }
          }
          gap = 0;
        }
      }
      final rects = <Rect>[];
      var i = 0;
      while (i < bh) {
        if (!active[i]) {
          i++;
          continue;
        }
        final sy = i;
        while (i < bh && active[i]) {
          i++;
        }
        final ey = i;
        if (ey - sy < 4) continue;
        final rx0 = ((x0 - 2) / w).clamp(0.0, 1.0);
        final ry0 = ((y0 + sy - 2) / h).clamp(0.0, 1.0);
        final rx1 = ((x1 + 2) / w).clamp(rx0 + 0.005, 1.0);
        final ry1 = ((y0 + ey + 2) / h).clamp(ry0 + 0.005, 1.0);
        rects.add(Rect.fromLTRB(rx0, ry0, rx1, ry1));
      }
      return rects.isNotEmpty ? rects : [normRect];
    }
  }
}

class RustDictPreprocessItem {
  final String normalizedSource;
  final String translatedText;
  final bool isResolvedByDictionary;

  const RustDictPreprocessItem({
    required this.normalizedSource,
    required this.translatedText,
    required this.isResolvedByDictionary,
  });
}

class JaTranslationBatchOutcome {
  final List<String> translations;
  final List<String> engines;
  final int recoveredCount;
  final int fastPathHitCount;
  final int shortCacheHitCount;

  const JaTranslationBatchOutcome({
    required this.translations,
    required this.engines,
    this.recoveredCount = 0,
    this.fastPathHitCount = 0,
    this.shortCacheHitCount = 0,
  });
}

List<String> splitJapaneseClauses(String raw) {
  final trimmed = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
  if (trimmed.isEmpty) return const [];

  final clauses = <String>[];
  final punctEndRe = RegExp(r'[。！？!?]+[…〜～♡♥♪]*');
  var start = 0;
  for (final m in punctEndRe.allMatches(trimmed)) {
    final seg = trimmed.substring(start, m.end).trim();
    if (seg.isNotEmpty) {
      clauses.add(seg);
    }
    start = m.end;
  }
  final tail = trimmed.substring(start).trim();
  if (tail.isNotEmpty) {
    clauses.add(tail);
  }

  if (clauses.length <= 1 && trimmed.contains(' ')) {
    final spaceParts = trimmed
        .split(' ')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (spaceParts.length >= 2) {
      return spaceParts;
    }
  }
  return clauses;
}

class JaTranslationRouter {
  final List<RustDictPreprocessItem> Function(List<String> texts) rustBatchPreprocess;
  final String Function(String translatedKo, String originalJa) polishKorean;
  final Future<bool> Function() isLlamaInstalled;
  final Future<LlamaTranslationResponse?> Function(
    List<String> texts,
    LlamaRequestPriority priority,
  ) llamaTranslate;
  final Future<void> Function() warmUpMt5;
  final Future<bool> Function() isMt5Installed;
  final Future<List<String>?> Function(List<String> texts) mt5Translate;
  final Future<bool> Function() isFumetoInstalled;
  final Future<List<String>?> Function(List<String> pageLines) fumetoTranslatePage;
  final Future<bool> Function() isKet5Installed;
  final Future<List<String>?> Function(List<String> enLines) ket5Translate;
  final Future<bool> Function() isFirefoxEnKoInstalled;
  final Future<List<String>?> Function(List<String> enLines) firefoxEnKoTranslate;
  final Future<List<String>?> Function(List<String> texts, {required String srcLang})
      onnxNllbTranslate;
  final JaShortUtteranceCache? shortCache;

  const JaTranslationRouter({
    required this.rustBatchPreprocess,
    required this.polishKorean,
    required this.isLlamaInstalled,
    required this.llamaTranslate,
    required this.warmUpMt5,
    required this.isMt5Installed,
    required this.mt5Translate,
    required this.isFumetoInstalled,
    required this.fumetoTranslatePage,
    required this.isKet5Installed,
    required this.ket5Translate,
    required this.isFirefoxEnKoInstalled,
    required this.firefoxEnKoTranslate,
    required this.onnxNllbTranslate,
    this.shortCache,
  });

  static final JaTranslationRouter live = JaTranslationRouter(
    rustBatchPreprocess: (texts) {
      final report = rust_tx.translateMangaJapaneseBatchSync(texts: texts);
      return [
        for (final r in report.results)
          RustDictPreprocessItem(
            normalizedSource: r.normalizedSource,
            translatedText: r.translatedText,
            isResolvedByDictionary: r.isResolvedByDictionary,
          ),
      ];
    },
    polishKorean: (ko, ja) => rust_tx.polishKoreanTranslationSync(
      translatedKo: ko,
      originalJa: ja,
    ),
    isLlamaInstalled: () => LlamaJaKoEngine.instance.isAnyInstalled(),
    llamaTranslate: (texts, priority) => LlamaJaKoEngine.instance.translateBatch(
      texts,
      priority: priority,
    ),
    warmUpMt5: () async {},
    isMt5Installed: () async => false,
    mt5Translate: (_) async => null,
    isFumetoInstalled: () async => false,
    fumetoTranslatePage: (_) async => null,
    isKet5Installed: () async => false,
    ket5Translate: (_) async => null,
    isFirefoxEnKoInstalled: () async => false,
    firefoxEnKoTranslate: (_) async => null,
    onnxNllbTranslate: (_, {required srcLang}) async => null,
    shortCache: JaShortUtteranceCache.instance,
  );

  Future<JaTranslationBatchOutcome> translateJaBatch(
    List<String> rawTexts, {
    LlamaRequestPriority priority = LlamaRequestPriority.foreground,
    bool allowClauseSplit = true,
  }) async {
    if (rawTexts.isEmpty) {
      return const JaTranslationBatchOutcome(translations: [], engines: []);
    }

    await FastPathDictUpdater.initialize();
    if (shortCache != null) {
      await shortCache!.ensureLoaded();
    }

    // 0순위: Rust Dict (0ms) + Layer 1 Fast-Path 사전 (0ms) + Layer 2 로컬 단문 캐시 (0ms)
    final rustItems = rustBatchPreprocess(rawTexts);
    final needNmtIndices = <int>[];
    final needNmtTexts = <String>[];
    final needNmtClauseSlots = <({int bubbleIdx, int clauseIdx})>[];
    final splitClausesByBubble = <int, List<String>>{};
    final resolvedClausesByBubble = <int, List<String?>>{};
    final resolvedTexts = List<String>.filled(rawTexts.length, '');
    final txEngines = List<String>.filled(rawTexts.length, '');
    var fastPathHits = 0;
    var shortCacheHits = 0;

    for (var i = 0; i < rawTexts.length; i++) {
      final item = i < rustItems.length
          ? rustItems[i]
          : RustDictPreprocessItem(
              normalizedSource: rawTexts[i].replaceAll(RegExp(r'\s+'), ' ').trim(),
              translatedText: rawTexts[i],
              isResolvedByDictionary: false,
            );

      if (item.isResolvedByDictionary) {
        resolvedTexts[i] = item.translatedText;
        txEngines[i] = 'Rust Dict (0ms)';
        fastPathHits++;
        continue;
      }

      final fastHit = JaDictFastPath.lookup(item.normalizedSource) ??
          JaDictFastPath.lookup(rawTexts[i]);
      if (fastHit != null) {
        resolvedTexts[i] = fastHit;
        txEngines[i] = 'Rust Dict Fast-Path (0ms)';
        fastPathHits++;
        continue;
      }

      final cachedHit = shortCache?.lookup(item.normalizedSource) ??
          shortCache?.lookup(rawTexts[i]);
      if (cachedHit != null) {
        resolvedTexts[i] = cachedHit;
        txEngines[i] = 'Short Cache (0ms)';
        shortCacheHits++;
        continue;
      }

      // 추론 전 선행 절 분할: 감탄사+후속절 복합 발화(예: おい！そこはっ…)에서
      // 앞 절이 Fast-Path/사전/캐시에 해당하면 0ms 선확정하고 미해결 절만 NPU/CPU 배치에 태웁니다.
      if (allowClauseSplit) {
        final clauses = splitJapaneseClauses(item.normalizedSource);
        if (clauses.length >= 2) {
          final clauseItems = rustBatchPreprocess(clauses);
          final clauseResolved = List<String?>.filled(clauses.length, null);
          var hitAnyClause = false;
          var cacheHitInClauses = 0;
          var fastHitInClauses = 0;
          final unresolvedClauseIndices = <int>[];

          for (var cIdx = 0; cIdx < clauses.length; cIdx++) {
            final cPre = cIdx < clauseItems.length ? clauseItems[cIdx] : null;
            if (cPre != null && cPre.isResolvedByDictionary) {
              clauseResolved[cIdx] = cPre.translatedText;
              hitAnyClause = true;
              fastHitInClauses++;
              continue;
            }
            final normC = cPre?.normalizedSource ?? clauses[cIdx];
            final cFast = JaDictFastPath.lookup(normC) ??
                JaDictFastPath.lookup(clauses[cIdx]);
            if (cFast != null) {
              clauseResolved[cIdx] = cFast;
              hitAnyClause = true;
              fastHitInClauses++;
              continue;
            }
            final cCache = shortCache?.lookup(normC) ??
                shortCache?.lookup(clauses[cIdx]);
            if (cCache != null) {
              clauseResolved[cIdx] = cCache;
              hitAnyClause = true;
              cacheHitInClauses++;
              continue;
            }
            unresolvedClauseIndices.add(cIdx);
          }

          if (hitAnyClause) {
            fastPathHits += fastHitInClauses;
            shortCacheHits += cacheHitInClauses;
            if (unresolvedClauseIndices.isEmpty) {
              final joined = polishKorean(
                [for (final part in clauseResolved) if (part != null) part]
                    .join(' ')
                    .trim(),
                rawTexts[i],
              );
              resolvedTexts[i] = joined;
              txEngines[i] = fastHitInClauses >= cacheHitInClauses
                  ? 'Rust Dict Fast-Path (0ms)'
                  : 'Short Cache (0ms)';
              continue;
            }

            splitClausesByBubble[i] = clauses;
            resolvedClausesByBubble[i] = clauseResolved;
            for (final cIdx in unresolvedClauseIndices) {
              final cNorm = cIdx < clauseItems.length
                  ? clauseItems[cIdx].normalizedSource
                  : clauses[cIdx];
              needNmtIndices.add(i);
              needNmtClauseSlots.add((bubbleIdx: i, clauseIdx: cIdx));
              needNmtTexts.add(cNorm);
            }
            continue;
          }
        }
      }

      needNmtIndices.add(i);
      needNmtClauseSlots.add((bubbleIdx: i, clauseIdx: -1));
      needNmtTexts.add(item.normalizedSource);
    }

    var recoveredCount = 0;
    if (needNmtTexts.isNotEmpty) {
      List<String>? nmtOut;
      var usedEngineLabel = 'NLLB-200 INT8 (Rust)';

      // 1순위: LlamaJaKoEngine (설치된 티어 1 우선, 없으면 티어 2)
      if (await isLlamaInstalled()) {
        final llamaResp = await llamaTranslate(needNmtTexts, priority);
        if (llamaResp != null && llamaResp.translations.length == needNmtTexts.length) {
          nmtOut = llamaResp.translations;
          usedEngineLabel = llamaResp.engineDisplayLabel;
          recoveredCount = llamaResp.recoveredIndices.length;
        }
      }

      // 2순위: 하위 호환 레거시 폴백 (mT5 -> Fumeto -> OnnxNmtEngine)
      if (nmtOut == null && await isMt5Installed()) {
        await warmUpMt5();
        nmtOut = await mt5Translate(needNmtTexts);
        if (nmtOut != null) {
          usedEngineLabel = 'mT5-base Pruned INT8 (Rust)';
        }
      }

      if (nmtOut == null && await isFumetoInstalled()) {
        final pageInputs = List<String>.generate(
          rawTexts.length,
          (i) => i < rustItems.length
              ? rustItems[i].normalizedSource
              : rawTexts[i].replaceAll(RegExp(r'\s+'), ' ').trim(),
        );
        final enPage = await fumetoTranslatePage(pageInputs);
        if (enPage != null && enPage.length == rawTexts.length) {
          final enNeeded = <String>[
            for (final idx in needNmtIndices) enPage[idx],
          ];
          if (await isKet5Installed()) {
            nmtOut = await ket5Translate(enNeeded);
            if (nmtOut != null) {
              usedEngineLabel = 'Fumeto Page + ke-t5 KO INT8';
            }
          }
          if (nmtOut == null && await isFirefoxEnKoInstalled()) {
            nmtOut = await firefoxEnKoTranslate(enNeeded);
            if (nmtOut != null) {
              usedEngineLabel = 'Fumeto Page + Firefox KO';
            }
          }
          if (nmtOut == null) {
            nmtOut = await onnxNllbTranslate(enNeeded, srcLang: 'en');
            if (nmtOut != null) {
              usedEngineLabel = 'Fumeto Page + NLLB KO';
            }
          }
        }
      }

      if (nmtOut == null) {
        nmtOut = await onnxNllbTranslate(needNmtTexts, srcLang: 'ja');
        usedEngineLabel = 'NLLB-200 INT8 (Rust)';
      }

      for (var j = 0; j < needNmtClauseSlots.length; j++) {
        final slot = needNmtClauseSlots[j];
        final idx = slot.bubbleIdx;
        if (nmtOut != null && j < nmtOut.length) {
          final srcClause = needNmtTexts[j];
          var polished = polishKorean(nmtOut[j], srcClause);
          if (allowClauseSplit &&
              slot.clauseIdx < 0 &&
              JaShortUtteranceCache.hasUnresolvedJapaneseKana(polished)) {
            final clauses = splitJapaneseClauses(needNmtTexts[j]);
            if (clauses.length >= 2) {
              try {
                final splitOutcome = await translateJaBatch(
                  clauses,
                  priority: priority,
                  allowClauseSplit: false,
                );
                final joined = polishKorean(
                  splitOutcome.translations.join(' ').trim(),
                  rawTexts[idx],
                );
                if (joined.isNotEmpty &&
                    JaShortUtteranceCache.countJapaneseKana(joined) <
                        JaShortUtteranceCache.countJapaneseKana(polished)) {
                  polished = joined;
                }
              } catch (_) {}
            }
          }
          if (slot.clauseIdx >= 0) {
            resolvedClausesByBubble[idx]![slot.clauseIdx] = polished;
            shortCache?.put(srcClause, polished);
          } else {
            resolvedTexts[idx] = polished;
            txEngines[idx] = usedEngineLabel;
            shortCache?.put(srcClause, polished);
          }
        } else if (slot.clauseIdx < 0) {
          resolvedTexts[idx] = rawTexts[idx];
          txEngines[idx] = '모델 미설치';
        }
      }

      for (final entry in resolvedClausesByBubble.entries) {
        final idx = entry.key;
        final parts = entry.value;
        final origClauses = splitClausesByBubble[idx]!;
        final combined = [
          for (var c = 0; c < parts.length; c++) parts[c] ?? origClauses[c],
        ].join(' ').trim();
        final joined = polishKorean(combined, rawTexts[idx]);
        resolvedTexts[idx] = joined;
        txEngines[idx] = nmtOut != null ? usedEngineLabel : '모델 미설치';
        if (nmtOut != null) {
          final fullSrc = idx < rustItems.length
              ? rustItems[idx].normalizedSource
              : rawTexts[idx];
          shortCache?.put(fullSrc, joined);
        }
      }
    }

    if (shortCache != null) {
      unawaited(shortCache!.persistIfDirty());
    }

    return JaTranslationBatchOutcome(
      translations: resolvedTexts,
      engines: txEngines,
      recoveredCount: recoveredCount,
      fastPathHitCount: fastPathHits,
      shortCacheHitCount: shortCacheHits,
    );
  }
}

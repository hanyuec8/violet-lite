import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/component/translation/violet_translation_pipeline.dart';

class TelemetryFlushResult {
  final bool ok;
  final int sentCount;
  final int statusCode;
  final String? r2Key;
  final String? error;

  const TelemetryFlushResult({
    required this.ok,
    required this.sentCount,
    this.statusCode = 0,
    this.r2Key,
    this.error,
  });
}

/// 추가학습용 익명 번역 데이터 수집기 (원문 / 번역결과 / 기기 / 번역모델)
/// - 작품 ID, 페이지, 이미지, 개인 식별자 일절 미수집
/// - 옵트인(기본 OFF), 로컬 NDJSON 링버퍼(최대 2 MiB), gzip 배치 POST
class TranslationTelemetryService {
  static final TranslationTelemetryService instance =
      TranslationTelemetryService._internal();
  TranslationTelemetryService._internal();

  static const int maxBufferBytes = 2 * 1024 * 1024;
  static const int autoFlushThreshold = 50;
  static const String defaultEndpointUrl = String.fromEnvironment(
    'VIOLET_TELEMETRY_URL',
    defaultValue:
        'https://violet-translation-telemetry.hanyuec8.workers.dev/v1/telemetry/translations',
  );
  static const String defaultIngestKey = String.fromEnvironment(
    'VIOLET_TELEMETRY_KEY',
    defaultValue: '',
  );

  Future<Directory> Function()? _baseDirProvider;
  http.Client Function()? _httpClientFactory;
  Future<({String device, String soc})> Function()? _deviceInfoProvider;

  bool _loaded = false;
  bool _enabled = false;
  String _endpointUrl = defaultEndpointUrl;
  String _ingestKey = defaultIngestKey;
  int _pendingCount = 0;
  int _lastSentCount = 0;
  String? _lastR2Key;
  DateTime? _lastSentAt;
  bool _flushing = false;

  final Set<String> _recentHashes = <String>{};
  String? _cachedDevice;
  String? _cachedSoc;

  bool get enabled => _enabled;
  String get endpointUrl => _endpointUrl;
  String get ingestKey => _ingestKey;
  int get pendingCount => _pendingCount;
  int get lastSentCount => _lastSentCount;
  String? get lastR2Key => _lastR2Key;
  DateTime? get lastSentAt => _lastSentAt;

  @visibleForTesting
  void configureForTest({
    Future<Directory> Function()? baseDirProvider,
    http.Client Function()? httpClientFactory,
    Future<({String device, String soc})> Function()? deviceInfoProvider,
  }) {
    _baseDirProvider = baseDirProvider;
    _httpClientFactory = httpClientFactory;
    _deviceInfoProvider = deviceInfoProvider;
    _loaded = false;
    _enabled = false;
    _endpointUrl = '';
    _ingestKey = '';
    _pendingCount = 0;
    _lastSentCount = 0;
    _lastR2Key = null;
    _lastSentAt = null;
    _recentHashes.clear();
    _cachedDevice = null;
    _cachedSoc = null;
  }

  Future<Directory> _baseDir() async {
    final p = _baseDirProvider;
    if (p != null) return p();
    return getApplicationSupportDirectory();
  }

  Future<File> _settingsFile() async =>
      File('${(await _baseDir()).path}/translation_telemetry_settings.json');

  Future<File> _bufferFile() async =>
      File('${(await _baseDir()).path}/translation_telemetry_buffer.ndjson');

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final sf = await _settingsFile();
      if (await sf.exists()) {
        final raw = jsonDecode(await sf.readAsString());
        if (raw is Map<String, dynamic>) {
          _enabled = raw['enabled'] == true;
          final savedUrl = (raw['endpoint_url'] ?? '').toString().trim();
          final savedKey = (raw['ingest_key'] ?? '').toString().trim();
          _endpointUrl = savedUrl.isNotEmpty ? savedUrl : defaultEndpointUrl;
          _ingestKey = savedKey.isNotEmpty ? savedKey : defaultIngestKey;
        }
      }
    } catch (_) {}
    await _refreshPendingCount();
  }

  Future<void> updateSettings({
    bool? enabled,
    String? endpointUrl,
    String? ingestKey,
  }) async {
    await ensureLoaded();
    if (enabled != null) _enabled = enabled;
    if (endpointUrl != null) _endpointUrl = endpointUrl.trim();
    if (ingestKey != null) _ingestKey = ingestKey.trim();
    try {
      final sf = await _settingsFile();
      await sf.writeAsString(
        jsonEncode({
          'enabled': _enabled,
          'endpoint_url': _endpointUrl,
          'ingest_key': _ingestKey,
        }),
        flush: true,
      );
    } catch (_) {}
  }

  Future<void> _refreshPendingCount() async {
    try {
      final bf = await _bufferFile();
      if (!await bf.exists()) {
        _pendingCount = 0;
        return;
      }
      final lines = await bf.readAsLines();
      _pendingCount = lines.where((l) => l.trim().isNotEmpty).length;
    } catch (_) {
      _pendingCount = 0;
    }
  }

  Future<({String device, String soc})> _resolveDeviceInfo() async {
    if (_cachedDevice != null && _cachedSoc != null) {
      return (device: _cachedDevice!, soc: _cachedSoc!);
    }
    final custom = _deviceInfoProvider;
    if (custom != null) {
      final info = await custom();
      _cachedDevice = info.device;
      _cachedSoc = info.soc;
      return info;
    }
    try {
      final cap = await LlamaJaKoEngine.instance.detectDeviceCapability();
      var dev = Platform.operatingSystem;
      if (Platform.isAndroid) {
        try {
          final res = await Process.run('getprop', const ['ro.product.model'])
              .timeout(const Duration(seconds: 2));
          final model = res.stdout.toString().trim();
          if (model.isNotEmpty) dev = model;
        } catch (_) {}
      }
      final soc = cap.rawProbe.socModel.trim().isNotEmpty
          ? cap.rawProbe.socModel.trim()
          : 'unknown';
      _cachedDevice = dev;
      _cachedSoc = soc;
      return (device: dev, soc: soc);
    } catch (_) {
      _cachedDevice = Platform.operatingSystem;
      _cachedSoc = 'unknown';
      return (device: _cachedDevice!, soc: _cachedSoc!);
    }
  }

  static String? _toLangPair(String language) => switch (language) {
        'ja' => 'ja2ko',
        'en' => 'en2ko',
        'zh' => 'zh2ko',
        _ => null,
      };

  static bool _shouldSkipEngine(String engine) {
    final lower = engine.toLowerCase();
    return lower.contains('fast-path') ||
        lower.contains('dict') ||
        lower.contains('사전') ||
        lower.contains('cache') ||
        lower.contains('미설치') ||
        lower.isEmpty;
  }

  /// 로컬 대기 버퍼를 즉시 삭제 (옵트인 해제 시 호출)
  Future<void> clearBuffer() async {
    await ensureLoaded();
    try {
      final bf = await _bufferFile();
      if (await bf.exists()) {
        await bf.delete();
      }
    } catch (_) {}
    _pendingCount = 0;
    _recentHashes.clear();
  }

  /// 포그라운드 번역 완료 후 말풍선 원문/번역결과/기기/모델만 로컬 버퍼에 적재
  Future<int> recordPageBubbles({
    required String language,
    required List<LabBubbleResult> bubbles,
    String? activeBackend,
    int recoveredCount = 0,
  }) async {
    await ensureLoaded();
    if (!_enabled || bubbles.isEmpty) return 0;
    final langPair = _toLangPair(language);
    if (langPair == null) return 0;

    final devInfo = await _resolveDeviceInfo();
    final backend = (activeBackend ?? '').trim().toLowerCase();
    final newLines = <String>[];

    for (final b in bubbles) {
      final src = b.originalText.trim();
      final tgt = b.translatedText.trim();
      final model = b.translatorEngine.trim();
      if (src.length < 2 || tgt.isEmpty || src == tgt) continue;
      if (_shouldSkipEngine(model)) continue;

      final dedupeKey = '$langPair|$model|$src';
      if (!_recentHashes.add(dedupeKey)) continue;
      if (_recentHashes.length > 2000) {
        _recentHashes.clear();
        _recentHashes.add(dedupeKey);
      }

      newLines.add(
        jsonEncode({
          'lang': langPair,
          'src': src,
          'tgt': tgt,
          'model': model,
          'backend': backend,
          'device': devInfo.device,
          'soc': devInfo.soc,
          'recovered': recoveredCount > 0,
        }),
      );
    }

    if (newLines.isEmpty) return 0;

    final bf = await _bufferFile();
    if (await bf.exists() && await bf.length() > maxBufferBytes) {
      // 상한 초과 시 최신 절반만 유지
      final existing = await bf.readAsLines();
      final keep = existing.length > 100
          ? existing.sublist(existing.length ~/ 2)
          : <String>[];
      await bf.writeAsString('${keep.join('\n')}\n', flush: true);
    }
    await bf.writeAsString(
      '${newLines.join('\n')}\n',
      mode: FileMode.append,
      flush: true,
    );
    await _refreshPendingCount();

    if (_pendingCount >= autoFlushThreshold && _endpointUrl.isNotEmpty) {
      unawaited(flushNow());
    }
    return newLines.length;
  }

  /// 로컬 버퍼를 gzip 압축해 서버로 1회 배치 전송
  Future<TelemetryFlushResult> flushNow() async {
    await ensureLoaded();
    if (_flushing) {
      return const TelemetryFlushResult(
        ok: false,
        sentCount: 0,
        error: '이미 전송 중입니다',
      );
    }
    if (_endpointUrl.isEmpty) {
      return const TelemetryFlushResult(
        ok: false,
        sentCount: 0,
        error: '수신 서버 URL이 설정되지 않았습니다',
      );
    }

    final bf = await _bufferFile();
    if (!await bf.exists()) {
      _pendingCount = 0;
      return const TelemetryFlushResult(ok: true, sentCount: 0, statusCode: 204);
    }
    final raw = (await bf.readAsString()).trim();
    if (raw.isEmpty) {
      _pendingCount = 0;
      return const TelemetryFlushResult(ok: true, sentCount: 0, statusCode: 204);
    }
    final lineCount = raw.split('\n').where((l) => l.trim().isNotEmpty).length;

    _flushing = true;
    final client = _httpClientFactory?.call() ?? http.Client();
    try {
      final gzBytes = GZipCodec().encode(utf8.encode('$raw\n'));
      final headers = <String, String>{
        'Content-Type': 'application/x-ndjson; charset=utf-8',
        'Content-Encoding': 'gzip',
      };
      if (_ingestKey.isNotEmpty) {
        headers['X-Violet-Telemetry-Key'] = _ingestKey;
      }

      final resp = await client
          .post(Uri.parse(_endpointUrl), headers: headers, body: gzBytes)
          .timeout(const Duration(seconds: 15));

      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        String? r2Key;
        var accepted = lineCount;
        try {
          final body = jsonDecode(resp.body);
          if (body is Map<String, dynamic>) {
            r2Key = body['key']?.toString();
            if (body['accepted'] is int) accepted = body['accepted'] as int;
          }
        } catch (_) {}
        await bf.delete();
        _pendingCount = 0;
        _lastSentCount = accepted;
        _lastR2Key = r2Key;
        _lastSentAt = DateTime.now();
        return TelemetryFlushResult(
          ok: true,
          sentCount: accepted,
          statusCode: resp.statusCode,
          r2Key: r2Key,
        );
      }

      return TelemetryFlushResult(
        ok: false,
        sentCount: 0,
        statusCode: resp.statusCode,
        error: 'HTTP ${resp.statusCode}: ${resp.body}',
      );
    } catch (e) {
      return TelemetryFlushResult(
        ok: false,
        sentCount: 0,
        error: '$e',
      );
    } finally {
      _flushing = false;
      client.close();
    }
  }
}

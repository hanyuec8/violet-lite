// This source code is a part of Project Violet.
// Copyright (C) 2020-2026. violet-team. Licensed under the Apache-2.0 License.

import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:open_file/open_file.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:violet/component/translation/llama_jako_engine.dart';
import 'package:violet/log/log.dart';
import 'package:violet/pages/common/toast.dart';
import 'package:violet/pages/settings/groups/translation_group.dart';
import 'package:violet/pages/settings/translation_model_manager_sheet.dart';
import 'package:violet/settings/settings.dart';
import 'package:violet/style/palette.dart';
import 'package:violet/version/update_sync.dart';

class UpdateManager {
  /// 앱 내부 임시 캐시 디렉터리에 보관된 모든 APK 잔여물 완전 삭제 (무흔적 유지)
  static Future<void> clearUpdateCache() async {
    try {
      final tempDir = await getTemporaryDirectory();
      if (!tempDir.existsSync()) return;

      final files = tempDir.listSync().whereType<File>();
      for (final file in files) {
        final path = file.path.toLowerCase();
        if (path.endsWith('.apk')) {
          try {
            await file.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      Logger.info('[UpdateManager] Clear cache error: $e');
    }
  }

  static Future<void> updateCheck(BuildContext context) async {
    if (!Settings.autoUpdateCheck.value) return;

    final connectivityResult = await (Connectivity().checkConnectivity());
    if (connectivityResult.contains(ConnectivityResult.none)) return;

    await UpdateSyncManager.checkUpdateSync();

    if (UpdateSyncManager.updateRequire && context.mounted) {
      await showUpdateDialog(context);
    }
  }

  static Future<void> manualUpdateCheck(BuildContext context) async {
    final connectivityResult = await (Connectivity().checkConnectivity());
    if (connectivityResult.contains(ConnectivityResult.none)) {
      showToast(level: ToastLevel.warning, message: '네트워크 연결을 확인해주세요.');
      return;
    }

    await UpdateSyncManager.checkUpdateSync();

    if (!context.mounted) return;
    if (!UpdateSyncManager.updateRequire) {
      showToast(
        level: ToastLevel.check,
        message: '현재 최신 버전(${UpdateSyncManager.currentVersion})입니다.',
      );
      return;
    }

    await downloadAndInstallApk(context);
  }

  static Future<void> checkTranslationModelUpdate(BuildContext context) async {
    if (!Settings.autoTranslate.value) return;
    final connectivityResult = await (Connectivity().checkConnectivity());
    if (connectivityResult.contains(ConnectivityResult.none)) return;

    final llama = LlamaJaKoEngine.instance;
    final info = await llama.checkModelUpdate(tier: LlamaTier.tier2);
    if (info == null || !llama.shouldPromptModelUpdate(info)) return;
    if (!context.mounted) return;

    final action = await showTranslationModelUpdateDialog(context, info);
    if (action == false) {
      await llama.markModelUpdateDismissed(info.remoteManifest.sha256);
      return;
    }
    if (action != true || !context.mounted) return;

    await showTranslationModelManagerSheet(
      context: context,
      pendingUpdateInfo: info,
      autoStartUpdate: true,
    );
  }

  static Future<void> showUpdateDialog(BuildContext context) async {
    final newVersion = UpdateSyncManager.version;
    final title = UpdateSyncManager.updateMessage.isNotEmpty
        ? UpdateSyncManager.updateMessage
        : '새로운 업데이트 ($newVersion)';
    final pendingReleases = UpdateSyncManager.pendingReleases;
    final majorColor = Settings.majorColor.value;
    final isDark = Settings.themeWhat.value;
    final isBlackTheme = Settings.themeBlack.value;

    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (BuildContext context) {
        return UpdateAvailableDialog(
          title: title,
          currentVersion: UpdateSyncManager.currentVersion,
          newVersion: newVersion,
          pendingReleases: pendingReleases,
          majorColor: majorColor,
          isDark: isDark,
          isBlackTheme: isBlackTheme,
        );
      },
    );

    if (result == false) {
      await Settings.autoUpdateCheck.setValue(false);
      showToast(
        level: ToastLevel.warning,
        message: '자동 업데이트 알림이 꺼졌습니다. 설정에서 다시 켤 수 있습니다.',
      );
      return;
    }
    if (result != true || !context.mounted) return;

    // 업데이트 다운로드 및 설치 진행 (실시간 프로그레스 바 다이얼로그)
    await downloadAndInstallApk(context);
  }

  static Future<void> downloadAndInstallApk(BuildContext context) async {
    final updateUrl = UpdateSyncManager.updateUrl;
    if (updateUrl.isEmpty || !updateUrl.toLowerCase().endsWith('.apk')) {
      _openBrowserReleasePage();
      return;
    }

    // 안드로이드 환경일 경우 설치 권한을 먼저 점검
    if (Platform.isAndroid) {
      final hasPermission = await _ensureInstallPermission(context);
      if (!hasPermission || !context.mounted) return;
    }

    // 다운로드 시작 전 이전 시도 잔여 APK 먼저 청소
    await clearUpdateCache();

    if (!context.mounted) return;

    // 실시간 다운로드 다이얼로그 표시 (완료 시 다운로드된 APK 경로 반환)
    final downloadedPath = await showDialog<String?>(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext dialogContext) {
        return _UpdateDownloadDialog(updateUrl: updateUrl);
      },
    );

    if (downloadedPath == null || !context.mounted) {
      return;
    }

    // 다운로드 완료 후 패키지 설치 창 열기
    await _installApk(downloadedPath, context);
  }

  static Future<bool> _ensureInstallPermission(BuildContext context) async {
    if (!Platform.isAndroid) return true;

    final status = await Permission.requestInstallPackages.status;
    if (status.isGranted) return true;

    if (!context.mounted) return false;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (BuildContext ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16.0),
          ),
          title: Row(
            children: [
              Icon(Icons.security, color: Settings.majorColor.value),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  '설치 권한 필요',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: const Text(
            '다운로드된 업데이트 파일을 설치하려면 \'이 출처의 앱 설치 허용\' 권한이 필요합니다.\n설정 화면으로 이동하시겠습니까?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('취소'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: Settings.majorColor.value,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8.0),
                ),
              ),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('설정으로 이동'),
            ),
          ],
        );
      },
    );

    if (proceed != true) return false;

    await Permission.requestInstallPackages.request();
    return await Permission.requestInstallPackages.isGranted;
  }

  static Future<void> _installApk(String filePath, BuildContext context) async {
    var openResult = await OpenFile.open(filePath);
    if (openResult.type == ResultType.permissionDenied && Platform.isAndroid) {
      if (context.mounted) {
        final granted = await _ensureInstallPermission(context);
        if (granted) {
          openResult = await OpenFile.open(filePath);
        }
      }
    }

    if (openResult.type != ResultType.done) {
      Logger.error('[UpdateManager] Install failed:  - ');
      showToast(level: ToastLevel.error, message: '패키지 설치 창을 열지 못했습니다: ');
    }
  }

  static Future<void> _openBrowserReleasePage() async {
    final releaseUri = Uri.parse(UpdateSyncManager.releasePageUrl);
    if (await canLaunchUrl(releaseUri)) {
      await launchUrl(releaseUri, mode: LaunchMode.externalApplication);
    }
  }
}

/// 새 버전 업데이트 안내 및 적용 예정 패치 노트 다이얼로그
class UpdateAvailableDialog extends StatelessWidget {
  final String title;
  final String currentVersion;
  final String newVersion;
  final List<UpdateReleaseNote> pendingReleases;
  final Color majorColor;
  final bool isDark;
  final bool isBlackTheme;

  const UpdateAvailableDialog({
    super.key,
    required this.title,
    required this.currentVersion,
    required this.newVersion,
    required this.pendingReleases,
    required this.majorColor,
    required this.isDark,
    required this.isBlackTheme,
  });

  @override
  Widget build(BuildContext context) {
    final releasesWithNotes = pendingReleases
        .where((release) => release.changes.isNotEmpty)
        .toList();

    final dialogBg = isDark
        ? (isBlackTheme
              ? Palette.blackThemeBackground
              : const Color(0xFF282828))
        : Colors.white;
    final cardBg = isDark
        ? (isBlackTheme ? const Color(0xFF1E1E1E) : const Color(0xFF333333))
        : const Color(0xFFF3F4F6);
    final borderColor = isDark ? Colors.white24 : Colors.black12;
    final textColor = isDark ? Colors.white : Colors.black87;
    final subtitleColor = isDark ? Colors.grey.shade300 : Colors.black54;
    final dateColor = isDark ? Colors.grey.shade400 : Colors.grey.shade600;
    final bodyColor = isDark
        ? Colors.white.withValues(alpha: 0.9)
        : Colors.black87;
    final onMajorColor =
        ThemeData.estimateBrightnessForColor(majorColor) == Brightness.dark
        ? Colors.white
        : Colors.black87;

    return AlertDialog(
      backgroundColor: dialogBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
      title: Row(
        children: [
          Icon(Icons.system_update, color: majorColor),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: textColor,
              ),
            ),
          ),
        ],
      ),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              releasesWithNotes.isNotEmpty
                  ? '최신 버전 ($newVersion)이 출시되었습니다. (현재 $currentVersion)\n적용될 패치 내역을 확인한 뒤 업데이트하세요.'
                  : '최신 버전 ($newVersion)이 출시되었습니다. (현재 $currentVersion)\n지금 업데이트하시겠습니까?',
              style: TextStyle(fontSize: 14, color: subtitleColor, height: 1.4),
            ),
            if (releasesWithNotes.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                decoration: BoxDecoration(
                  color: cardBg,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderColor),
                ),
                padding: const EdgeInsets.all(12),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '적용 예정 패치 내역',
                          style: TextStyle(
                            color: dateColor,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 8),
                        for (int i = 0; i < releasesWithNotes.length; i++) ...[
                          if (i > 0)
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Divider(height: 1, color: borderColor),
                            ),
                          _ReleaseNoteSection(
                            release: releasesWithNotes[i],
                            majorColor: majorColor,
                            titleColor: textColor,
                            dateColor: dateColor,
                            bodyColor: bodyColor,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          child: const Text('나중에'),
          onPressed: () => Navigator.pop(context, false),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: majorColor,
            foregroundColor: onMajorColor,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8.0),
            ),
          ),
          child: const Text('지금 업데이트'),
          onPressed: () => Navigator.pop(context, true),
        ),
      ],
    );
  }
}

class _ReleaseNoteSection extends StatelessWidget {
  final UpdateReleaseNote release;
  final Color majorColor;
  final Color titleColor;
  final Color dateColor;
  final Color bodyColor;

  const _ReleaseNoteSection({
    required this.release,
    required this.majorColor,
    required this.titleColor,
    required this.dateColor,
    required this.bodyColor,
  });

  @override
  Widget build(BuildContext context) {
    final publishedAt = release.publishedAt?.toLocal();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.new_releases, color: majorColor, size: 16),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'v${release.version}',
                style: TextStyle(
                  color: titleColor,
                  fontWeight: FontWeight.bold,
                  fontSize: 13.5,
                ),
              ),
            ),
            if (publishedAt != null)
              Text(
                '${publishedAt.year}.${publishedAt.month}.${publishedAt.day}',
                style: TextStyle(color: dateColor, fontSize: 11.5),
              ),
          ],
        ),
        const SizedBox(height: 6),
        ...release.changes.map(
          (change) => Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '• ',
                  style: TextStyle(
                    color: majorColor,
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                  ),
                ),
                Expanded(
                  child: Text(
                    change,
                    style: TextStyle(
                      color: bodyColor,
                      fontSize: 13,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// 실시간 다운로드 프로그레스 바 다이얼로그 위젯
class _UpdateDownloadDialog extends StatefulWidget {
  final String updateUrl;

  const _UpdateDownloadDialog({required this.updateUrl});

  @override
  State<_UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<_UpdateDownloadDialog> {
  final CancelToken _cancelToken = CancelToken();
  double _progress = 0.0;
  String _currentMb = '0.0';
  String _totalMb = '0.0';
  String _percent = '0%';
  bool _isError = false;
  File? _downloadedFile;

  @override
  void initState() {
    super.initState();
    _startDownload();
  }

  @override
  void dispose() {
    if (!_cancelToken.isCancelled) {
      _cancelToken.cancel();
    }
    super.dispose();
  }

  Future<void> _startDownload() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final finalName = 'violet_update_${UpdateSyncManager.version}.apk';
      _downloadedFile = File('${tempDir.path}/$finalName');

      if (await _downloadedFile!.exists()) {
        await _downloadedFile!.delete();
      }

      final dio = Dio();
      await dio.download(
        widget.updateUrl,
        _downloadedFile!.path,
        cancelToken: _cancelToken,
        onReceiveProgress: (received, total) {
          if (!mounted) return;
          if (total > 0) {
            setState(() {
              _progress = received / total;
              _currentMb = (received / (1024 * 1024)).toStringAsFixed(1);
              _totalMb = (total / (1024 * 1024)).toStringAsFixed(1);
              _percent = '${(_progress * 100).toInt()}%';
            });
          }
        },
      );

      if (!mounted) return;

      // 100% 완료 즉시 다이얼로그 닫고 파일 경로 반환
      Navigator.pop(context, _downloadedFile!.path);
    } catch (e) {
      if (_cancelToken.isCancelled) {
        // 사용자 취소 시 파일 삭제
        if (_downloadedFile != null && await _downloadedFile!.exists()) {
          try {
            await _downloadedFile!.delete();
          } catch (_) {}
        }
        return;
      }

      Logger.error('[UpdateManager] Download error: $e');
      if (mounted) {
        setState(() {
          _isError = true;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16.0)),
      title: Row(
        children: [
          Icon(
            _isError ? Icons.error_outline : Icons.downloading,
            color: _isError ? Colors.redAccent : Settings.majorColor.value,
          ),
          const SizedBox(width: 8),
          Text(
            _isError ? '다운로드 실패' : '최신 버전 다운로드 중...',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
          ),
        ],
      ),
      content: _isError
          ? const Text(
              '업데이트 파일을 다운로드하는 도중 오류가 발생했습니다.\n브라우저에서 직접 다운로드하시겠습니까?',
              style: TextStyle(fontSize: 14),
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(6.0),
                  child: LinearProgressIndicator(
                    value: _progress > 0 ? _progress : null,
                    backgroundColor: Colors.grey.shade300,
                    valueColor: AlwaysStoppedAnimation<Color>(
                      Settings.majorColor.value,
                    ),
                    minHeight: 8.0,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      _progress > 0
                          ? '$_currentMb MB / $_totalMb MB'
                          : '다운로드를 준비하고 있습니다...',
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade600,
                      ),
                    ),
                    if (_progress > 0)
                      Text(
                        _percent,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Settings.majorColor.value,
                        ),
                      ),
                  ],
                ),
              ],
            ),
      actions: <Widget>[
        if (_isError) ...[
          TextButton(
            child: const Text('닫기'),
            onPressed: () => Navigator.pop(context, false),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Settings.majorColor.value,
              foregroundColor: Colors.white,
            ),
            child: const Text('브라우저에서 열기'),
            onPressed: () {
              Navigator.pop(context, false);
              UpdateManager._openBrowserReleasePage();
            },
          ),
        ] else ...[
          TextButton(
            child: const Text('취소'),
            onPressed: () {
              _cancelToken.cancel('사용자 취소');
              Navigator.pop(context, false);
            },
          ),
        ],
      ],
    );
  }
}

// This source code is a part of Project Violet.
// Copyright (C) 2020-2024. violet-team. Licensed under the Apache-2.0 License.

import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:violet/log/log.dart';
import 'package:violet/network/wrapper.dart' as http;

class UpdateReleaseNote {
  final String version;
  final String title;
  final List<String> changes;
  final DateTime? publishedAt;

  const UpdateReleaseNote({
    required this.version,
    required this.title,
    required this.changes,
    this.publishedAt,
  });
}

class UpdateSyncManager {
  static const String updateApiUrl =
      'https://api.github.com/repos/hanyuec8/violet-lite/releases?per_page=10';
  static const String releasePageUrl =
      'https://github.com/hanyuec8/violet-lite/releases/latest';

  static bool enableSensitiveUpdate = true;

  // Current app version (v2.2.13-lite)
  static const int majorVersion = 2;
  static const int minorVersion = 2;
  static const int patchVersion = 13;

  static String get currentVersion =>
      '$majorVersion.$minorVersion.$patchVersion';

  static bool updateRequire = false;
  static String latestVersion = '';
  static String version = '';
  static String updateMessage = '';
  static String updateBody = '';
  static String updateUrl = '';
  static List<UpdateReleaseNote> pendingReleases = const [];

  static void _resetState() {
    updateRequire = false;
    latestVersion = '';
    version = '';
    updateMessage = '';
    updateBody = '';
    updateUrl = '';
    pendingReleases = const [];
  }

  static bool _checkIsNewVersion(
    List<int> ver, {
    int currentMajor = majorVersion,
    int currentMinor = minorVersion,
    int currentPatch = patchVersion,
  }) {
    if (ver.isEmpty) return false;
    if (ver[0] > currentMajor) return true;
    if (ver[0] < currentMajor) return false;

    if (ver.length > 1) {
      if (ver[1] > currentMinor) return true;
      if (ver[1] < currentMinor) return false;
    }

    if (ver.length > 2 && enableSensitiveUpdate) {
      if (ver[2] > currentPatch) return true;
    }
    return false;
  }

  /// GitHub Release 본문 문자열을 UI 표시용 패치 항목 목록으로 정규화
  static List<String> parseReleaseBody(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return const [];

    final items = <String>[];
    for (final rawLine in trimmed.split(RegExp(r'\r?\n'))) {
      var line = rawLine.trim();
      if (line.isEmpty) continue;
      if (RegExp(r'^[-*_]{3,}$').hasMatch(line)) continue;

      line = line.replaceFirst(RegExp(r'^#+\s+'), '');
      line = line.replaceFirst(RegExp(r'^[-*•]\s+'), '');
      line = line.replaceAll('**', '').replaceAll('__', '').trim();
      if (line.isNotEmpty) {
        items.add(line);
      }
    }
    return items;
  }

  @visibleForTesting
  static void applyReleasesPayload(
    dynamic decoded, {
    int currentMajor = majorVersion,
    int currentMinor = minorVersion,
    int currentPatch = patchVersion,
  }) {
    _resetState();

    final List<dynamic> rawList;
    if (decoded is List<dynamic>) {
      rawList = decoded;
    } else if (decoded is Map<String, dynamic>) {
      rawList = [decoded];
    } else {
      return;
    }

    final collected = <UpdateReleaseNote>[];

    for (final entry in rawList) {
      if (entry is! Map<String, dynamic>) continue;
      if (entry['draft'] == true || entry['prerelease'] == true) continue;

      final tagName = (entry['tag_name'] as String?) ?? '';
      final match = RegExp(r'(\d+)\.(\d+)(?:\.(\d+))?').firstMatch(tagName);
      if (match == null) continue;

      final verNumbers = <int>[
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        if (match.group(3) != null) int.parse(match.group(3)!),
      ];

      if (!_checkIsNewVersion(
        verNumbers,
        currentMajor: currentMajor,
        currentMinor: currentMinor,
        currentPatch: currentPatch,
      )) {
        continue;
      }

      final parsedVersion = tagName.replaceAll(RegExp(r'[^0-9.]'), '');
      final releaseName = ((entry['name'] as String?) ?? '').trim();
      final rawBody = (entry['body'] as String?) ?? '';
      final publishedAt = DateTime.tryParse(
        (entry['published_at'] as String?) ?? '',
      );

      collected.add(
        UpdateReleaseNote(
          version: parsedVersion,
          title: releaseName.isNotEmpty ? releaseName : tagName,
          changes: parseReleaseBody(rawBody),
          publishedAt: publishedAt,
        ),
      );

      if (!updateRequire) {
        updateRequire = true;
        latestVersion = parsedVersion;
        version = parsedVersion;
        updateMessage = releaseName.isNotEmpty ? releaseName : tagName;
        updateBody = rawBody.trim();

        final assets = entry['assets'] as List<dynamic>?;
        if (assets != null && assets.isNotEmpty) {
          for (final asset in assets) {
            if (asset is! Map<String, dynamic>) continue;
            final name = (asset['name'] as String? ?? '').toLowerCase();
            if (name.endsWith('.apk')) {
              updateUrl = (asset['browser_download_url'] as String?) ?? '';
              break;
            }
          }
        }
        if (updateUrl.isEmpty) {
          updateUrl = releasePageUrl;
        }
      }
    }

    pendingReleases = List<UpdateReleaseNote>.unmodifiable(collected);
  }

  static Future<void> checkUpdateSync() async {
    _resetState();
    try {
      final response = await http
          .get(
            updateApiUrl,
            headers: {'Accept': 'application/vnd.github.v3+json'},
          )
          .timeout(const Duration(seconds: 4));

      if (response.statusCode != 200) {
        Logger.warning(
          '[Update-check] GitHub API returned status ${response.statusCode}',
        );
        return;
      }

      final bodyText = utf8.decode(response.bodyBytes, allowMalformed: true);
      final decoded = jsonDecode(bodyText);
      applyReleasesPayload(decoded);
    } catch (e, st) {
      Logger.error('[Update-check] E: $e\n$st');
    }
  }
}

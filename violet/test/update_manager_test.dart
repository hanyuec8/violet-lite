import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:violet/update/update_manager.dart';
import 'package:violet/version/update_sync.dart';

void main() {
  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (MethodCall methodCall) async {
            return Directory.current.path;
          },
        );
  });

  test(
    'UpdateManager.clearUpdateCache removes only .apk files in temporary directory',
    () async {
      final tempDir = await getTemporaryDirectory();
      final apkFile1 = File('${tempDir.path}/violet_update_1.34.4.apk');
      final apkFile2 = File('${tempDir.path}/test_download.APK');
      final otherFile = File('${tempDir.path}/keep_this_file.txt');

      await apkFile1.writeAsString('fake apk binary content 1');
      await apkFile2.writeAsString('fake apk binary content 2');
      await otherFile.writeAsString('this text file must be preserved');

      expect(await apkFile1.exists(), true);
      expect(await apkFile2.exists(), true);
      expect(await otherFile.exists(), true);

      // clearUpdateCache 실행
      await UpdateManager.clearUpdateCache();

      // APK 파일들은 전량 삭제되어야 함
      expect(
        await apkFile1.exists(),
        false,
        reason: 'apkFile1 must be deleted',
      );
      expect(
        await apkFile2.exists(),
        false,
        reason: 'apkFile2 must be deleted (case-insensitive)',
      );

      // 비 APK 파일은 보존되어야 함
      expect(
        await otherFile.exists(),
        true,
        reason: 'otherFile must be preserved',
      );

      // 테스트 후 정리
      if (await otherFile.exists()) {
        await otherFile.delete();
      }
    },
  );

  group('UpdateSyncManager', () {
    test(
      'parseReleaseBody normalizes markdown bullets, headings, and empty lines',
      () {
        const body = '''
## 주요 변경 사항
- 성능 및 안정성: **Rust** 네이티브 이관
* 다운로드: 여러 작품 번호 일괄 추가
• UI: 카드 썸네일 체크 표시 추가

---
검색: 기본 태그 설정 지원
''';

        expect(UpdateSyncManager.parseReleaseBody(body), [
          '주요 변경 사항',
          '성능 및 안정성: Rust 네이티브 이관',
          '다운로드: 여러 작품 번호 일괄 추가',
          'UI: 카드 썸네일 체크 표시 추가',
          '검색: 기본 태그 설정 지원',
        ]);
        expect(UpdateSyncManager.parseReleaseBody('   \n  '), isEmpty);
      },
    );

    test(
      'applyReleasesPayload collects all newer releases and skips older/prerelease entries',
      () {
        final payload = [
          {
            'tag_name': 'v2.2.12-beta',
            'name': 'Beta Release',
            'body': '- beta change',
            'draft': false,
            'prerelease': true,
            'assets': [],
          },
          {
            'tag_name': 'v2.2.11-lite',
            'name': 'Violet Lite v2.2.11',
            'body': '검색: 다운로드 완료 체크 표시 추가',
            'draft': false,
            'prerelease': false,
            'published_at': '2026-11-28T06:33:40Z',
            'assets': [
              {
                'name': 'violet-lite-v2.2.11.apk',
                'browser_download_url': 'https://example.com/v2.2.11.apk',
              },
            ],
          },
          {
            'tag_name': 'v2.2.10-lite',
            'name': 'Violet Lite v2.2.10',
            'body': '- 검색: 기본 태그 설정 추가\n- 검색: OR 불리언 검색 지원',
            'draft': false,
            'prerelease': false,
            'published_at': '2026-11-28T05:14:16Z',
            'assets': [],
          },
          {
            'tag_name': 'v2.2.9-lite',
            'name': 'v2.2.9-lite',
            'body': '이전 버전 변경 사항',
            'draft': false,
            'prerelease': false,
            'assets': [],
          },
        ];

        UpdateSyncManager.applyReleasesPayload(
          payload,
          currentMajor: 2,
          currentMinor: 2,
          currentPatch: 9,
        );

        expect(UpdateSyncManager.updateRequire, isTrue);
        expect(UpdateSyncManager.version, '2.2.11');
        expect(UpdateSyncManager.updateMessage, 'Violet Lite v2.2.11');
        expect(UpdateSyncManager.updateUrl, 'https://example.com/v2.2.11.apk');
        expect(UpdateSyncManager.pendingReleases.length, 2);
        expect(UpdateSyncManager.pendingReleases[0].version, '2.2.11');
        expect(UpdateSyncManager.pendingReleases[0].changes, [
          '검색: 다운로드 완료 체크 표시 추가',
        ]);
        expect(UpdateSyncManager.pendingReleases[1].version, '2.2.10');
        expect(UpdateSyncManager.pendingReleases[1].changes, [
          '검색: 기본 태그 설정 추가',
          '검색: OR 불리언 검색 지원',
        ]);
      },
    );

    test(
      'applyReleasesPayload handles single release map with fallback releasePageUrl',
      () {
        final payload = {
          'tag_name': 'v2.3.0-lite',
          'name': 'Violet Lite v2.3.0',
          'body': 'UI: 새 기능 추가',
          'assets': [],
        };

        UpdateSyncManager.applyReleasesPayload(
          payload,
          currentMajor: 2,
          currentMinor: 2,
          currentPatch: 11,
        );

        expect(UpdateSyncManager.updateRequire, isTrue);
        expect(UpdateSyncManager.version, '2.3.0');
        expect(UpdateSyncManager.updateUrl, UpdateSyncManager.releasePageUrl);
        expect(UpdateSyncManager.pendingReleases.length, 1);
        expect(UpdateSyncManager.pendingReleases.first.changes, [
          'UI: 새 기능 추가',
        ]);
      },
    );
  });

  group('UpdateAvailableDialog', () {
    testWidgets('displays pending patch notes and returns user decision', (
      tester,
    ) async {
      bool? dialogResult;
      final releases = [
        UpdateReleaseNote(
          version: '2.2.11',
          title: 'Violet Lite v2.2.11',
          changes: const ['검색: 다운로드 완료 체크 표시 추가'],
          publishedAt: DateTime(2026, 11, 28),
        ),
        UpdateReleaseNote(
          version: '2.2.10',
          title: 'Violet Lite v2.2.10',
          changes: const ['검색: 기본 태그 설정 추가', '검색: OR 불리언 검색 지원'],
          publishedAt: DateTime(2026, 11, 28),
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await showDialog<bool>(
                    context: context,
                    builder: (_) => UpdateAvailableDialog(
                      title: 'Violet Lite v2.2.11',
                      currentVersion: '2.2.9',
                      newVersion: '2.2.11',
                      pendingReleases: releases,
                      majorColor: Colors.purple,
                      isDark: false,
                      isBlackTheme: false,
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('Violet Lite v2.2.11'), findsOneWidget);
      expect(find.text('적용 예정 패치 내역'), findsOneWidget);
      expect(find.text('v2.2.11'), findsOneWidget);
      expect(find.text('검색: 다운로드 완료 체크 표시 추가'), findsOneWidget);
      expect(find.text('v2.2.10'), findsOneWidget);
      expect(find.text('검색: 기본 태그 설정 추가'), findsOneWidget);
      expect(find.text('검색: OR 불리언 검색 지원'), findsOneWidget);

      await tester.tap(find.text('지금 업데이트'));
      await tester.pumpAndSettle();

      expect(dialogResult, isTrue);
    });

    testWidgets('hides patch note card when no changes are provided', (
      tester,
    ) async {
      bool? dialogResult;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  dialogResult = await showDialog<bool>(
                    context: context,
                    builder: (_) => const UpdateAvailableDialog(
                      title: '새로운 업데이트 (2.2.12)',
                      currentVersion: '2.2.11',
                      newVersion: '2.2.12',
                      pendingReleases: [],
                      majorColor: Colors.purple,
                      isDark: true,
                      isBlackTheme: true,
                    ),
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(find.text('적용 예정 패치 내역'), findsNothing);
      expect(find.textContaining('지금 업데이트하시겠습니까?'), findsOneWidget);

      await tester.tap(find.text('나중에'));
      await tester.pumpAndSettle();

      expect(dialogResult, isFalse);
    });
  });
}

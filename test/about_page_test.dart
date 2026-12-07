import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:shiori/core/platform/app_platform_service.dart';
import 'package:shiori/core/updater/update_checker.dart';
import 'package:shiori/features/settings/about_page.dart';
import 'package:shiori/features/settings/widgets/release_notes_view.dart';
import 'package:shiori/shared/theme/app_theme.dart';

class _FakeUpdateChecker extends UpdateChecker {
  _FakeUpdateChecker(this._result) : super(dio: Dio());

  final UpdateInfo _result;

  @override
  Future<UpdateInfo> check() async => _result;
}

class _SpyPlatformService extends AppPlatformService {
  _SpyPlatformService({
    this.packageInfo = const AppPackageInfo.fallback(),
    this.openResult = true,
  });

  final AppPackageInfo packageInfo;
  final bool openResult;
  final List<String> openedUrls = <String>[];

  @override
  Future<AppPackageInfo> getPackageInfo() async => packageInfo;

  @override
  Future<bool> openExternalUrl(String url) async {
    openedUrls.add(url);
    return openResult;
  }
}

void main() {
  Future<void> pumpAboutPage(
    WidgetTester tester, {
    Size surfaceSize = const Size(360, 780),
    Brightness brightness = Brightness.light,
    bool oledDark = false,
    double textScale = 1.0,
    AppPlatformService? platformService,
    UpdateChecker? updateChecker,
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          if (platformService != null)
            appPlatformServiceProvider.overrideWithValue(platformService),
          if (updateChecker != null)
            updateCheckerProvider.overrideWithValue(updateChecker),
        ],
        child: MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          darkTheme: buildAppTheme(
            brightness: Brightness.dark,
            oledDark: oledDark,
          ),
          themeMode: brightness == Brightness.dark
              ? ThemeMode.dark
              : ThemeMode.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child ?? const SizedBox.shrink(),
          ),
          home: const AboutPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('AppPlatformService 原生桥接测试', () {
    test('插件通道缺失时安全回退默认版本并拒绝非 HTTP(S) 链接', () async {
      final service = AppPlatformService(
        channel: const MethodChannel('test.missing.app_info'),
      );

      final info = await service.getPackageInfo();
      expect(info, const AppPackageInfo.fallback());
      expect(info.fullVersion, 'v1.0.0+1');

      expect(await service.openExternalUrl('javascript:alert(1)'), isFalse);
      expect(await service.openExternalUrl('https://github.com'), isFalse);
    });

    test('正确解析原生 getAppInfo 与 openUrl 返回结果', () async {
      const channel = MethodChannel('test.mock.app_info');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            if (call.method == 'getAppInfo') {
              return <String, dynamic>{
                'appName': 'Shiori 栞',
                'packageName': 'dev.shiori.shiori',
                'version': '1.2.3',
                'buildNumber': '42',
              };
            }
            if (call.method == 'openUrl') {
              final args = call.arguments as Map<dynamic, dynamic>;
              return args['url'] == ShioriMetadata.repoUrl;
            }
            return null;
          });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });

      final service = AppPlatformService(channel: channel);
      final info = await service.getPackageInfo();
      expect(info.version, '1.2.3');
      expect(info.buildNumber, '42');
      expect(info.fullVersion, 'v1.2.3+42');

      expect(await service.openExternalUrl(ShioriMetadata.repoUrl), isTrue);
    });
  });

  group('AboutPage 交互与无障碍测试', () {
    testWidgets('完整展示应用名片、新仓库地址、致谢项目与更新弹窗跳转', (tester) async {
      final spyPlatform = _SpyPlatformService();
      final fakeUpdater = _FakeUpdateChecker(
        const UpdateInfo(
          hasUpdate: true,
          currentVersion: '1.0.0',
          latestVersion: '1.1.0',
          releaseNotes: '优化课表展示与 CI 自动构建',
          downloadUrl: 'https://github.com/Kuchiki-Touko-Sama/Shiori/releases/download/v1.1.0/Shiori-v1.1.0-arm64-v8a.apk',
          publishedAt: '2026-12-07T05:00:00Z',
          status: UpdateCheckStatus.updateAvailable,
        ),
      );

      await pumpAboutPage(
        tester,
        platformService: spyPlatform,
        updateChecker: fakeUpdater,
      );

      expect(find.text('Shiori 栞'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('核心特性'), findsNothing);
      expect(find.text('v1.0.0+1'), findsWidgets);
      expect(find.text('纯客户端 · 本地直连'), findsOneWidget);

      // 触发检查更新 -> 弹出新版本框 -> 点击前往更新打开 APK 下载链接
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.text('发现新版本 v1.1.0'), findsOneWidget);
      expect(find.text('优化课表展示与 CI 自动构建'), findsOneWidget);

      await tester.tap(find.text('前往更新'));
      await tester.pumpAndSettle();
      expect(
        spyPlatform.openedUrls,
        contains(
          'https://github.com/Kuchiki-Touko-Sama/Shiori/releases/download/v1.1.0/Shiori-v1.1.0-arm64-v8a.apk',
        ),
      );

      // 滚动验证开源仓库与致谢项目
      await tester.scrollUntilVisible(find.text('GitHub 仓库'), 250);
      await tester.pumpAndSettle();
      expect(find.text(ShioriMetadata.repoUrl), findsOneWidget);
      await tester.tap(find.text('GitHub 仓库'));
      await tester.pumpAndSettle();
      expect(spyPlatform.openedUrls, contains(ShioriMetadata.repoUrl));

      await tester.scrollUntilVisible(find.text('隐私与免责声明'), 250);
      await tester.pumpAndSettle();
      expect(find.textContaining('Kazumi'), findsOneWidget);
      expect(find.textContaining('webvpn-dlut'), findsOneWidget);
      expect(find.textContaining('JLU_schedule'), findsOneWidget);
      expect(find.textContaining('sachet'), findsOneWidget);

      await tester.tap(find.text('隐私与免责声明'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Kuchiki-Touko-Sama/Shiori'), findsOneWidget);
      await tester.tap(find.text('我知道了'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('第三方开源许可'));
      await tester.pumpAndSettle();
      expect(find.byType(LicensePage), findsOneWidget);
    });

    testWidgets('检查更新遇 404 或异常且无浏览器时回退复制链接', (tester) async {
      String? copiedText;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (methodCall) async {
          if (methodCall.method == 'Clipboard.setData') {
            final args = methodCall.arguments as Map<dynamic, dynamic>;
            copiedText = args['text'] as String?;
          }
          return null;
        },
      );
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });

      final spyPlatform = _SpyPlatformService(
        openResult: false,
        packageInfo: const AppPackageInfo(
          appName: 'Shiori 栞',
          packageName: 'dev.shiori.shiori',
          version: '1.2.0',
          buildNumber: '8',
        ),
      );
      final noReleaseUpdater = _FakeUpdateChecker(
        const UpdateInfo(
          hasUpdate: false,
          currentVersion: '1.2.0',
          latestVersion: '1.2.0',
          releaseNotes: 'GitHub 仓库暂未发布正式版本',
          releaseUrl: ShioriMetadata.releasesUrl,
          status: UpdateCheckStatus.noReleases,
        ),
      );

      await pumpAboutPage(
        tester,
        platformService: spyPlatform,
        updateChecker: noReleaseUpdater,
      );

      expect(find.text('v1.2.0+8'), findsWidgets);
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();
      expect(find.textContaining('暂未发布正式版本'), findsOneWidget);
      expect(find.text('查看仓库'), findsOneWidget);

      await tester.tap(find.text('查看仓库'));
      await tester.pumpAndSettle();
      expect(copiedText, ShioriMetadata.releasesUrl);
    });

    testWidgets('窄屏 2.0x 字体缩放与浅色/OLED 深色无障碍准则通过', (tester) async {
      await pumpAboutPage(
        tester,
        surfaceSize: const Size(320, 640),
        brightness: Brightness.dark,
        oledDark: true,
        textScale: 2,
      );
      await tester.scrollUntilVisible(find.text('隐私与免责声明'), 250);
      await tester.pumpAndSettle();

      final handle = tester.ensureSemantics();
      try {
        for (final scenario in [
          (Brightness.light, false),
          (Brightness.dark, true),
        ]) {
          await pumpAboutPage(
            tester,
            brightness: scenario.$1,
            oledDark: scenario.$2,
          );
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));

          await tester.scrollUntilVisible(find.text('隐私与免责声明'), 250);
          await tester.pumpAndSettle();
          await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
          await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
          await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
          await expectLater(tester, meetsGuideline(textContrastGuideline));
        }
      } finally {
        handle.dispose();
      }
    });

    testWidgets('更新弹窗将 Markdown 日志整理为分段排版并过滤冗余对比链接', (tester) async {
      const publishedAtIso = '2026-12-08T04:00:00Z';
      final expectedPublishedLabel =
          '发布于 ${DateFormat('yyyy-MM-dd HH:mm').format(DateTime.parse(publishedAtIso).toLocal())}';
      final fakeUpdater = _FakeUpdateChecker(
        const UpdateInfo(
          hasUpdate: true,
          currentVersion: '1.0.3',
          latestVersion: '1.0.4',
          releaseNotes: '''
## [v1.0.4] - 2026-12-08

### 新增功能
- **课表**：支持 [快速导入](https://example.com/guide) 与 `ics` 导出

### 问题修复
- **更新**：修正安装包签名一致性

> 提示：首次迁移请先卸载旧测试版

**变更对比**：[v1.0.3...v1.0.4](https://github.com/Kuchiki-Touko-Sama/Shiori/compare/v1.0.3...v1.0.4)
''',
          downloadUrl: 'https://github.com/Kuchiki-Touko-Sama/Shiori/releases/download/v1.0.4/Shiori-v1.0.4-arm64-v8a.apk',
          publishedAt: publishedAtIso,
          status: UpdateCheckStatus.updateAvailable,
        ),
      );

      await pumpAboutPage(
        tester,
        surfaceSize: const Size(320, 640),
        brightness: Brightness.dark,
        oledDark: true,
        textScale: 2,
        updateChecker: fakeUpdater,
      );

      await tester.scrollUntilVisible(find.text('检查更新'), 200);
      await tester.pumpAndSettle();
      await tester.tap(find.text('检查更新'));
      await tester.pumpAndSettle();

      expect(find.text('发现新版本 v1.0.4'), findsOneWidget);
      expect(find.text('v1.0.3 → v1.0.4'), findsOneWidget);
      expect(find.text('新增功能'), findsOneWidget);
      expect(find.text('问题修复'), findsOneWidget);
      expect(find.text('课表：支持 快速导入 与 ics 导出'), findsOneWidget);
      expect(find.text('更新：修正安装包签名一致性'), findsOneWidget);
      expect(find.text('提示：首次迁移请先卸载旧测试版'), findsOneWidget);
      // 冗余顶部版本标题与对比链接不应直接暴露在弹窗正文中
      expect(find.text(expectedPublishedLabel), findsOneWidget);
      expect(
        find.descendant(
          of: find.byType(ReleaseNotesView),
          matching: find.textContaining('2026-12-08'),
        ),
        findsNothing,
      );
      expect(find.textContaining('compare/v1.0.3...v1.0.4'), findsNothing);
      expect(find.textContaining('https://example.com/guide'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });

  group('parseReleaseNotesBlocks 解析测试', () {
    test('能区分标题、无序/有序列表、引用块与普通段落', () {
      final blocks = parseReleaseNotesBlocks('''
<!-- hidden comment -->
## [v1.0.4] - 2026-12-08

### 新增功能
- 第一项变更
  * 二级缩进变更
1. 步骤说明

> 重要提醒

常规总结段落
**Full Changelog**: https://github.com/Kuchiki-Touko-Sama/Shiori/compare/v1.0.3...v1.0.4
''', latestVersion: '1.0.4');

      expect(blocks, hasLength(6));
      expect(blocks[0], isA<ReleaseNoteHeadingBlock>());
      expect((blocks[0] as ReleaseNoteHeadingBlock).text, '新增功能');
      expect(blocks[1], isA<ReleaseNoteListItemBlock>());
      expect((blocks[1] as ReleaseNoteListItemBlock).indentLevel, 0);
      expect(blocks[2], isA<ReleaseNoteListItemBlock>());
      expect((blocks[2] as ReleaseNoteListItemBlock).indentLevel, 1);
      expect((blocks[3] as ReleaseNoteListItemBlock).marker, '1.');
      expect(blocks[4], isA<ReleaseNoteQuoteBlock>());
      expect(blocks[5], isA<ReleaseNoteParagraphBlock>());
    });
  });
}

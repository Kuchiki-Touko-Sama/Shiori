import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/platform/app_platform_service.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/features/settings/settings_page.dart';
import 'package:shiori/features/settings/widgets/settings_components.dart';
import 'package:shiori/shared/theme/app_theme.dart';
import 'package:shiori/shared/theme/theme_controller.dart';

class _FakeSessionVerifier implements SessionVerifier {
  const _FakeSessionVerifier(this.result);

  final SessionProbeResult result;

  @override
  Future<SessionProbeResult> verifyAndRefresh({
    required NetworkMode networkMode,
  }) async => result;
}

class _FixedSessionController extends SessionController {
  _FixedSessionController(this.initialState);

  final SessionState initialState;

  @override
  SessionState build() => initialState;
}

void main() {
  Future<void> pumpSettingsPage(
    WidgetTester tester, {
    Size surfaceSize = const Size(360, 780),
    Brightness brightness = Brightness.light,
    bool oledDark = false,
    bool withSavedCredentials = true,
    double textScale = 1.0,
    SessionProbeResult probeResult = const SessionProbeResult(
      outcome: SessionProbeOutcome.valid,
      displayName: '赵睿哲',
      studentId: '20231806007',
    ),
    SessionState? overrideSessionState,
    Map<String, Object>? initialPrefs,
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(
      initialPrefs ??
          <String, Object>{
            'session.had_session': true,
            'session.student_id': '20231806007',
            'session.display_name': '赵睿哲',
          },
    );
    final prefs = await SharedPreferences.getInstance();
    final secretStore = InMemorySecretStore();
    if (withSavedCredentials) {
      await secretStore.saveCredentials(
        username: '20231806007',
        password: 'password123',
      );
    }

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          secretStoreProvider.overrideWithValue(secretStore),
          sessionVerifierProvider.overrideWithValue(
            _FakeSessionVerifier(probeResult),
          ),
          if (overrideSessionState != null)
            sessionControllerProvider.overrideWith(
              () => _FixedSessionController(overrideSessionState),
            ),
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
          home: const SettingsPage(),
        ),
      ),
    );

    await tester.pumpAndSettle();
    await tester.pump();
    await tester.pumpAndSettle();
  }

  testWidgets('板块绿色标题位于卡片上方外侧且标题与正文字号层次分明', (tester) async {
    await pumpSettingsPage(tester);

    const sectionTitles = <String>['账号与安全', '教务功能', '网络访问链路', '外观', '关于'];

    final primaryColor = Theme.of(tester.element(find.byType(SettingsPage)))
        .colorScheme
        .primary;

    for (final title in sectionTitles) {
      await tester.scrollUntilVisible(find.text(title), 250);
      await tester.pumpAndSettle();

      final titleFinder = find.text(title);
      final textWidget = tester.widget<Text>(titleFinder);
      expect(textWidget.style?.color, primaryColor);
      expect(textWidget.style?.fontWeight, FontWeight.w600);
      expect(textWidget.style?.fontSize, 14);

      // 验证标题位于其所在 SettingsSectionCard 内部 SettingsCard 的上方（卡片外）
      final sectionFinder = find.ancestor(
        of: titleFinder,
        matching: find.byType(SettingsSectionCard),
      );
      final cardFinder = find.descendant(
        of: sectionFinder,
        matching: find.byType(SettingsCard),
      );
      final titleRect = tester.getRect(titleFinder);
      final cardRect = tester.getRect(cardFinder);
      expect(titleRect.bottom, lessThanOrEqualTo(cardRect.top));
    }

    // 滚动回顶部并检查标题与正文样式差异（例如「本地凭据与设备信任」）
    await tester.scrollUntilVisible(find.text('本地凭据与设备信任'), -300);
    await tester.pumpAndSettle();

    final credTitle = tester.widget<Text>(find.text('本地凭据与设备信任'));
    final credBody = tester.widget<Text>(
      find.textContaining('已加密保存学号 20231806007 与 CAS 密码'),
    );
    expect(credTitle.style?.fontSize, 15.5);
    expect(credTitle.style?.fontWeight, FontWeight.w600);
    expect(credBody.style?.fontSize, 12.5);
    expect(credTitle.style!.fontSize! > credBody.style!.fontSize!, isTrue);

    // 对比「教务功能」下的标题与正文是否一致
    final evalTitle = tester.widget<Text>(find.text('教学质量评价'));
    final evalBody = tester.widget<Text>(find.text('期末一键好评与问卷提交'));
    expect(evalTitle.style?.fontSize, credTitle.style?.fontSize);
    expect(evalTitle.style?.fontWeight, credTitle.style?.fontWeight);
    expect(evalBody.style?.fontSize, credBody.style?.fontSize);
  });

  testWidgets('网络与外观使用 M3E Connected Button Group，窄屏单行且主题色横向排版', (
    tester,
  ) async {
    await pumpSettingsPage(tester);

    expect(find.byType(SegmentedButton<NetworkMode>), findsNothing);
    expect(find.byType(M3EConnectedButtonGroup<NetworkMode>), findsOneWidget);

    // 验证网络链路连接式按钮组切换
    await tester.scrollUntilVisible(find.text('校园网直连'), 250);
    await tester.pumpAndSettle();
    expect(tester.getSize(find.text('校园网直连')).height, lessThan(26));
    await tester.tap(find.text('校园网直连'));
    await tester.pumpAndSettle();

    // 验证「跟随系统」单行显示、使用 M3E Button Group 并可切换主题模式
    await tester.scrollUntilVisible(find.text('跟随系统'), 250);
    await tester.pumpAndSettle();
    expect(find.byType(SegmentedButton<AppThemeMode>), findsNothing);
    expect(find.byType(M3EConnectedButtonGroup<AppThemeMode>), findsOneWidget);
    expect(tester.getSize(find.text('跟随系统')).height, lessThan(26));
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();

    // 「主题色」和「默认为绿色」必须横向展示，不应被挤成多行竖排
    await tester.scrollUntilVisible(find.text('主题色'), 250);
    await tester.pumpAndSettle();
    final colorTitleSize = tester.getSize(find.text('主题色'));
    final colorSubtitleSize = tester.getSize(find.text('默认为绿色'));
    expect(colorTitleSize.width, greaterThan(40));
    expect(colorTitleSize.height, lessThan(28));
    expect(colorSubtitleSize.width, greaterThan(55));
    expect(colorSubtitleSize.height, lessThan(26));

    // 滚动到页面最底部，确认无溢出且「关于」板块所有项完整展示
    await tester.scrollUntilVisible(find.text('隐私与免责声明'), 250);
    await tester.pumpAndSettle();
    expect(find.text('关于'), findsOneWidget);
    expect(find.text('关于 Shiori 栞'), findsOneWidget);
    expect(find.text('版本'), findsOneWidget);
    expect(find.text('v1.0.0+1'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('开源地址'), findsOneWidget);
    expect(find.text('问题反馈'), findsOneWidget);
    expect(find.text('第三方开源许可'), findsOneWidget);
    expect(find.text('隐私与免责声明'), findsOneWidget);

    // 验证 Material You 动态取色使用取色器图标
    await tester.scrollUntilVisible(find.text('Material You 动态取色'), -250);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.colorize_outlined), findsOneWidget);
  });

  test('DioSessionVerifier.extractDisplayName 支持解析含 HTML 标签包裹的 URP 欢迎姓名', () {
    const aceHtml = '''
      <span class="user-info">
        <small>欢迎您，</small>
        赵睿哲
      </span>
    ''';
    expect(DioSessionVerifier.extractDisplayName(aceHtml), '赵睿哲');
    expect(
      DioSessionVerifier.extractDisplayName('欢迎您：&nbsp;<span>张三</span>'),
      '张三',
    );
  });

  testWidgets('缺少真实姓名或姓名误存为学号时，账号标题不重复显示学号', (tester) async {
    await pumpSettingsPage(
      tester,
      overrideSessionState: const SessionState(
        status: AuthStatus.authenticated,
        studentId: '20231806007',
        displayName: '20231806007',
      ),
    );

    expect(find.text('河大学子'), findsOneWidget);
    expect(find.text('学号 20231806007'), findsOneWidget);
    expect(find.text('20231806007'), findsNothing);
  });

  testWidgets('会话休眠状态下姓名不换行、详情字号统一、重连与重登按钮样式协调', (tester) async {
    const riskMessage = '检测到当前网络变化触发学校安全风控（TWOVERIFY），请重登完成短信或微信二次验证';

    await pumpSettingsPage(
      tester,
      overrideSessionState: const SessionState(
        status: AuthStatus.expired,
        studentId: '20231806007',
        displayName: '赵睿哲',
        errorMessage: riskMessage,
      ),
    );

    // 姓名单独一行展示，「会话休眠」作为独立标签徽章展示
    final nameFinder = find.text('赵睿哲');
    expect(nameFinder, findsOneWidget);
    expect(find.text('会话休眠'), findsOneWidget);
    expect(tester.getSize(nameFinder).height, lessThan(28));

    // 问题详细信息字号与全页正文统一（12.5sp）
    final detailWidget = tester.widget<Text>(find.text(riskMessage));
    expect(detailWidget.style?.fontSize, 12.5);
    expect(detailWidget.style?.fontWeight, FontWeight.w400);

    // 重连使用 OutlinedButton（与退出统一），重登使用 FilledButton.tonal
    expect(
      find.ancestor(of: find.text('重连'), matching: find.byType(OutlinedButton)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: find.text('重登'), matching: find.byType(FilledButton)),
      findsOneWidget,
    );
  });

  testWidgets('清除密码、复制开源地址与自定义主题色弹窗校验正常', (tester) async {
    String? copiedText;
    String? openedUrl;
    var allowOpenUrl = false;
    const appInfoChannel = MethodChannel(AppPlatformService.channelName);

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
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      appInfoChannel,
      (methodCall) async {
        if (methodCall.method == 'getAppInfo') {
          return <String, dynamic>{
            'appName': 'Shiori 栞',
            'packageName': 'dev.shiori.shiori',
            'version': '1.0.0',
            'buildNumber': '1',
          };
        }
        if (methodCall.method == 'openUrl') {
          final args = methodCall.arguments as Map<dynamic, dynamic>;
          openedUrl = args['url'] as String?;
          return allowOpenUrl;
        }
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        appInfoChannel,
        null,
      );
    });

    await pumpSettingsPage(tester);

    // 点击清除密码
    await tester.tap(find.text('清除密码'));
    await tester.pumpAndSettle();
    expect(find.text('清除密码'), findsNothing);
    expect(find.textContaining('未保存密码'), findsOneWidget);

    // 自定义主题色弹窗支持内联错误提示和合法 Hex 提交
    await tester.scrollUntilVisible(find.bySemanticsLabel('自定义主题色'), 250);
    await tester.pumpAndSettle();
    await tester.tap(find.bySemanticsLabel('自定义主题色'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '123');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('请输入 6 位十六进制颜色值'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '1E88E5');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();
    expect(find.text('#1E88E5'), findsOneWidget);

    // 点击开源地址（无浏览器时回退复制）或复制图标均可复制新仓库链接
    await tester.scrollUntilVisible(find.text('开源地址'), 300);
    await tester.ensureVisible(find.text('开源地址'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('开源地址'));
    await tester.pumpAndSettle();
    expect(openedUrl, 'https://github.com/Kuchiki-Touko-Sama/Shiori');
    expect(copiedText, 'https://github.com/Kuchiki-Touko-Sama/Shiori');
    expect(find.text('已复制 GitHub 仓库地址'), findsOneWidget);

    // 浏览器可用时直接通过原生通道打开 GitHub 仓库
    openedUrl = null;
    copiedText = null;
    allowOpenUrl = true;
    await tester.tap(find.text('开源地址'));
    await tester.pumpAndSettle();
    expect(openedUrl, 'https://github.com/Kuchiki-Touko-Sama/Shiori');
    expect(copiedText, isNull);

    await tester.tap(find.byTooltip('复制 GitHub 仓库地址'));
    await tester.pumpAndSettle();
    expect(copiedText, 'https://github.com/Kuchiki-Touko-Sama/Shiori');

    // 点击「关于 Shiori 栞」进入独立关于详情页
    await tester.scrollUntilVisible(find.text('关于 Shiori 栞'), -250);
    await tester.ensureVisible(find.text('关于 Shiori 栞'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关于 Shiori 栞'));
    await tester.pumpAndSettle();
    expect(find.text('版本与更新'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('致谢与开源许可'), 250);
    await tester.pumpAndSettle();
    expect(find.text('致谢与开源许可'), findsOneWidget);
  });

  testWidgets('深色 OLED 模式、会话休眠与 2.0x 大字体缩放无溢出', (tester) async {
    await pumpSettingsPage(
      tester,
      surfaceSize: const Size(320, 640),
      brightness: Brightness.dark,
      oledDark: true,
      withSavedCredentials: false,
      textScale: 2,
      probeResult: const SessionProbeResult(
        outcome: SessionProbeOutcome.expired,
        message: '会话已过期，请重新验证',
      ),
    );

    expect(find.text('会话休眠'), findsOneWidget);
    expect(find.text('重连'), findsOneWidget);
    expect(find.text('重登'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('隐私与免责声明'), 250);
    await tester.pumpAndSettle();
    expect(find.text('关于'), findsOneWidget);
  });

  testWidgets('「我的」页在浅色、深色与会话休眠状态下均符合 Flutter 无障碍准则', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      for (final scenario in [
        (Brightness.light, false, SessionProbeOutcome.valid),
        (Brightness.dark, true, SessionProbeOutcome.expired),
      ]) {
        await pumpSettingsPage(
          tester,
          // 使用 860dp 高度保证滚到底部时「关于」板块整体留足顶部安全边距，
          // 避免标题恰好落在 ListView 顶部裁切边导致像素对比度采样失真。
          surfaceSize: const Size(360, 860),
          brightness: scenario.$1,
          oledDark: scenario.$2,
          overrideSessionState: scenario.$3 == SessionProbeOutcome.expired
              ? const SessionState(
                  status: AuthStatus.expired,
                  studentId: '20231806007',
                  displayName: '赵睿哲',
                  errorMessage: '检测到当前网络变化触发学校安全风控（TWOVERIFY），请重登完成短信或微信二次验证',
                )
              : null,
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
}

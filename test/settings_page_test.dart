import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/features/settings/settings_page.dart';
import 'package:shiori/shared/theme/app_theme.dart';

class _FakeSessionVerifier implements SessionVerifier {
  const _FakeSessionVerifier(this.result);

  final SessionProbeResult result;

  @override
  Future<SessionProbeResult> verifyAndRefresh({
    required NetworkMode networkMode,
  }) async => result;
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
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          secretStoreProvider.overrideWithValue(secretStore),
          sessionVerifierProvider.overrideWithValue(
            _FakeSessionVerifier(probeResult),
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

  testWidgets('所有设置板块均有统一绿色子标题且标题与正文字号层次分明', (tester) async {
    await pumpSettingsPage(tester);

    const sectionTitles = <String>['账号与安全', '教务功能', '网络访问链路', '外观', '关于'];

    final primaryColor = Theme.of(tester.element(find.byType(SettingsPage)))
        .colorScheme
        .primary;

    for (final title in sectionTitles) {
      await tester.scrollUntilVisible(find.text(title), 250);
      await tester.pumpAndSettle();
      final textWidget = tester.widget<Text>(find.text(title));
      expect(textWidget.style?.color, primaryColor);
      expect(textWidget.style?.fontWeight, FontWeight.w600);
      expect(textWidget.style?.fontSize, 14);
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

  testWidgets('窄屏下「跟随系统」单行显示且「主题色」横向排版不竖排', (tester) async {
    await pumpSettingsPage(tester);

    // 「跟随系统」在 SegmentedButton 中必须单行展示（高度不超过 26dp）
    await tester.scrollUntilVisible(find.text('跟随系统'), 250);
    await tester.pumpAndSettle();
    final systemModeSize = tester.getSize(find.text('跟随系统'));
    expect(systemModeSize.height, lessThan(26));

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
    expect(find.text('版本'), findsOneWidget);
    expect(find.text('v1.0.0+1'), findsOneWidget);
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('开源地址'), findsOneWidget);
    expect(find.text('隐私与免责声明'), findsOneWidget);
  });

  testWidgets('清除密码、复制开源地址与自定义主题色弹窗校验正常', (tester) async {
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

    // 点击开源地址复制仓库链接
    await tester.scrollUntilVisible(find.text('开源地址'), 300);
    await tester.pumpAndSettle();
    await tester.tap(find.text('开源地址'));
    await tester.pumpAndSettle();
    expect(copiedText, 'https://github.com/Predidit/Shiori');
    expect(find.text('已复制 GitHub 仓库地址'), findsOneWidget);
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

    expect(find.textContaining('会话休眠'), findsOneWidget);
    expect(find.text('重连'), findsOneWidget);
    expect(find.text('重登'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('隐私与免责声明'), 250);
    await tester.pumpAndSettle();
    expect(find.text('关于'), findsOneWidget);
  });

  testWidgets('「我的」页在浅色与深色模式下均符合 Flutter 无障碍准则', (tester) async {
    final handle = tester.ensureSemantics();
    try {
      for (final mode in [(Brightness.light, false), (Brightness.dark, true)]) {
        await pumpSettingsPage(tester, brightness: mode.$1, oledDark: mode.$2);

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

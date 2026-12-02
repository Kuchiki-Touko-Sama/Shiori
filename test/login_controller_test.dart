import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/network/cookie_jar_provider.dart';
import 'package:shiori/core/network/webview_cookie_bridge.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/core/transport/webvpn_url.dart';
import 'package:shiori/features/auth/auth_flow_state.dart';
import 'package:shiori/features/auth/login_controller.dart';

class _MockVerifier implements SessionVerifier {
  _MockVerifier(this.result);

  SessionProbeResult result;
  NetworkMode? capturedMode;

  @override
  Future<SessionProbeResult> verifyAndRefresh({
    required NetworkMode networkMode,
  }) async {
    capturedMode = networkMode;
    return result;
  }
}

class _MockCookieTransport implements WebViewCookieTransport {
  _MockCookieTransport(this.data);

  final Map<String, String> data;
  bool flushed = false;
  bool setCookieCalled = false;

  @override
  Future<bool> clearAllCookies() async => true;

  @override
  Future<bool> clearSessionCookies() async => true;

  @override
  Future<void> flush() async {
    flushed = true;
  }

  @override
  Future<String?> getCookies(Uri url) async => data[url.toString()];

  @override
  Future<void> setCookie(Uri url, String cookieHeader) async {
    setCookieCalled = true;
  }
}

void main() {
  group('LoginController 完整登录收口与凭据保存测试', () {
    late SharedPreferences prefs;
    late CookieJar cookieJar;
    late InMemorySecretStore secretStore;
    late _MockVerifier verifier;
    late _MockCookieTransport transport;
    late ProviderContainer container;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      prefs = await SharedPreferences.getInstance();
      WebVpnUrlRewriter.clearValidatedSegments();
      WebVpnUrlRewriter.bindPreferences(prefs);

      cookieJar = CookieJar();
      secretStore = InMemorySecretStore();
      verifier = _MockVerifier(
        const SessionProbeResult(
          outcome: SessionProbeOutcome.valid,
          displayName: '赵睿哲',
        ),
      );
      transport = _MockCookieTransport({
        'https://v.hbu.cn/': 'wengine_vpn_ticketv_hbu_cn=tok_123==',
      });

      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          cookieJarProvider.overrideWithValue(cookieJar),
          secretStoreProvider.overrideWithValue(secretStore),
          sessionVerifierProvider.overrideWithValue(verifier),
          webViewCookieBridgeProvider.overrideWithValue(
            WebViewCookieBridge(transport: transport),
          ),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    test('finalizeLogin 校验成功时保存加密凭据、持久化 WebVPN 段并更新会话', () async {
      final controller = container.read(loginControllerProvider.notifier)
        ..updateDraftCredentials(
          studentId: '20231806007',
          password: 'demoPassword',
          rememberPassword: true,
        );

      final ok = await controller.finalizeLogin(
        activePageUri: Uri.parse(
          'https://v.hbu.cn/https/77726476706e69737468656265737421eaff4b8b69386a45300b87/index',
        ),
      );

      expect(ok, isTrue);
      expect(transport.flushed, isTrue);
      expect(verifier.capturedMode, NetworkMode.webVpn);

      final loginState = container.read(loginControllerProvider);
      expect(loginState.isCompleted, isTrue);
      expect(loginState.stage, AuthFlowStage.completed);

      final session = container.read(sessionControllerProvider);
      expect(session.status, AuthStatus.authenticated);
      expect(session.studentId, '20231806007');
      expect(session.displayName, '赵睿哲');
      expect(session.networkMode, NetworkMode.webVpn);

      final saved = await secretStore.readCredentials();
      expect(saved.hasCredentials, isTrue);
      expect(saved.username, '20231806007');
      expect(saved.password, 'demoPassword');

      final target = WebVpnUrlRewriter.getValidatedTarget('zhjw.hbu.cn');
      expect(target?.schemeOverride, 'https');
      expect(transport.setCookieCalled, isTrue);
    });

    test('方案一：校外 WebVPN 模式默认入口为公网 CAS 并指向 v.hbu.cn 回调', () {
      final uri = container.read(loginControllerProvider).initialUri;
      expect(uri.host, 'cas.hbu.edu.cn');
      expect(uri.path, '/lyuapServer/login');
      expect(uri.queryParameters['service'], 'https://v.hbu.cn/login?cas_login=true');
    });

    test('finalizeLogin 探活失败时不标记已登录且不完成退出', () async {
      verifier.result = const SessionProbeResult(
        outcome: SessionProbeOutcome.expired,
      );
      final controller = container.read(loginControllerProvider.notifier)
        ..updateDraftCredentials(
          studentId: '20231806007',
          password: 'demoPassword',
          rememberPassword: true,
        );

      final ok = await controller.finalizeLogin(
        activePageUri: Uri.parse('https://v.hbu.cn/login'),
      );

      expect(ok, isFalse);
      expect(container.read(loginControllerProvider).isCompleted, isFalse);
      expect(container.read(loginControllerProvider).errorMessage, isNotNull);
      expect(
        container.read(sessionControllerProvider).status,
        isNot(AuthStatus.authenticated),
      );
    });

    test('异步读取本地空凭据完成时不会覆盖用户已输入的草稿学号与密码', () async {
      final sub = container.listen(loginControllerProvider, (_, _) {});
      addTearDown(sub.close);

      container.read(loginControllerProvider.notifier).updateDraftCredentials(
            studentId: '20231806007',
            password: 'typedPassword',
            rememberPassword: false,
          );

      await Future<void>.delayed(Duration.zero);

      final state = container.read(loginControllerProvider);
      expect(state.studentId, '20231806007');
      expect(state.password, 'typedPassword');
      expect(state.rememberPassword, isFalse);
    });
  });
}

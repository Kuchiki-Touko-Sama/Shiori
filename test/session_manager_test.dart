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

class _FakeSessionVerifier implements SessionVerifier {
  _FakeSessionVerifier(this.nextResult);

  SessionProbeResult nextResult;
  int callCount = 0;

  @override
  Future<SessionProbeResult> verifyAndRefresh({
    required NetworkMode networkMode,
  }) async {
    callCount++;
    return nextResult;
  }
}

class _FakeTransport implements WebViewCookieTransport {
  bool clearedSession = false;
  bool clearedAll = false;

  @override
  Future<bool> clearAllCookies() async {
    clearedAll = true;
    return true;
  }

  @override
  Future<bool> clearSessionCookies() async {
    clearedSession = true;
    return true;
  }

  @override
  Future<void> flush() async {}

  @override
  Future<String?> getCookies(Uri url) async => null;

  @override
  Future<void> setCookie(Uri url, String cookieHeader) async {}
}

void main() {
  group('SessionController 真实探活与状态流转测试', () {
    late SharedPreferences prefs;
    late CookieJar cookieJar;
    late InMemorySecretStore secretStore;
    late _FakeSessionVerifier verifier;
    late _FakeTransport fakeTransport;
    late ProviderContainer container;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      prefs = await SharedPreferences.getInstance();
      cookieJar = CookieJar();
      secretStore = InMemorySecretStore();
      verifier = _FakeSessionVerifier(
        const SessionProbeResult(outcome: SessionProbeOutcome.expired),
      );
      fakeTransport = _FakeTransport();
      WebVpnUrlRewriter.clearValidatedSegments();

      container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          cookieJarProvider.overrideWithValue(cookieJar),
          secretStoreProvider.overrideWithValue(secretStore),
          sessionVerifierProvider.overrideWithValue(verifier),
          webViewCookieBridgeProvider.overrideWithValue(
            WebViewCookieBridge(transport: fakeTransport),
          ),
        ],
      );
    });

    tearDown(() {
      container.dispose();
    });

    test('初始无 Cookie 且无历史会话时为 unauthenticated，且不发网络探活', () async {
      final controller = container.read(sessionControllerProvider.notifier);
      await controller.checkInitialSession();

      final state = container.read(sessionControllerProvider);
      expect(state.status, AuthStatus.unauthenticated);
      expect(state.isAuthenticated, isFalse);
      expect(verifier.callCount, 0);
    });

    test('即使旧版遗留 is_authenticated=true 但无有效 Cookie 时判定为 expired（绝不假登录）', () async {
      await prefs.setBool('session.is_authenticated', true);
      await prefs.setString('session.student_id', '20231806007');

      final controller = container.read(sessionControllerProvider.notifier);
      await controller.checkInitialSession();

      final state = container.read(sessionControllerProvider);
      expect(state.status, AuthStatus.expired);
      expect(state.isAuthenticated, isFalse);
    });

    test('存在 Cookie 且真实探活返回 valid 时进入 authenticated 并同步姓名', () async {
      final vpnUri = Uri.parse('https://v.hbu.cn/');
      await cookieJar.saveFromResponse(vpnUri, [
        Cookie('wengine_vpn_ticketv_hbu_cn', 'mock_ticket_12345'),
      ]);
      await prefs.setString('session.student_id', '20231806007');
      verifier.nextResult = const SessionProbeResult(
        outcome: SessionProbeOutcome.valid,
        displayName: '赵睿哲',
      );

      final controller = container.read(sessionControllerProvider.notifier);
      await controller.checkInitialSession();

      final state = container.read(sessionControllerProvider);
      expect(state.status, AuthStatus.authenticated);
      expect(state.isAuthenticated, isTrue);
      expect(state.studentId, '20231806007');
      expect(state.displayName, '赵睿哲');
      expect(state.username, '赵睿哲');
    });

    test('存在 Cookie 但服务端已失效（探活返回 expired）时判定为 expired', () async {
      final vpnUri = Uri.parse('https://v.hbu.cn/');
      await cookieJar.saveFromResponse(vpnUri, [
        Cookie('wengine_vpn_ticketv_hbu_cn', 'stale_ticket'),
      ]);
      await prefs.setBool('session.had_session', true);
      verifier.nextResult = const SessionProbeResult(
        outcome: SessionProbeOutcome.expired,
      );

      final controller = container.read(sessionControllerProvider.notifier);
      await controller.checkInitialSession();

      final state = container.read(sessionControllerProvider);
      expect(state.status, AuthStatus.expired);
      expect(state.isAuthenticated, isFalse);
    });

    test('存在 Cookie 且探活遇网络离线时进入 offlineCached 保留缓存', () async {
      final vpnUri = Uri.parse('https://v.hbu.cn/');
      await cookieJar.saveFromResponse(vpnUri, [
        Cookie('wengine_vpn_ticketv_hbu_cn', 'valid_ticket'),
      ]);
      verifier.nextResult = const SessionProbeResult(
        outcome: SessionProbeOutcome.offline,
        message: '无网络连接',
      );

      final controller = container.read(sessionControllerProvider.notifier);
      await controller.checkInitialSession();

      final state = container.read(sessionControllerProvider);
      expect(state.status, AuthStatus.offlineCached);
      expect(state.isOfflineCached, isTrue);
      expect(state.isAuthenticated, isFalse);
    });

    test('登录成功 markAuthenticated 分别持久化学号与姓名', () async {
      final controller = container.read(sessionControllerProvider.notifier);
      await controller.markAuthenticated(
        studentId: '20231806007',
        displayName: '赵睿哲',
      );

      final state = container.read(sessionControllerProvider);
      expect(state.status, AuthStatus.authenticated);
      expect(state.studentId, '20231806007');
      expect(state.displayName, '赵睿哲');
      expect(state.username, '赵睿哲');
      expect(prefs.getString('session.student_id'), '20231806007');
      expect(prefs.getString('session.display_name'), '赵睿哲');
    });

    test('会话过期 markExpired 正常流转', () async {
      final controller = container.read(sessionControllerProvider.notifier);
      await controller.markAuthenticated(
        studentId: '20231806007',
        displayName: '赵睿哲',
      );
      controller.markExpired();

      final state = container.read(sessionControllerProvider);
      expect(state.status, AuthStatus.expired);
      expect(state.isAuthenticated, isFalse);
    });

    test('普通退出 logout(switchAccount: false) 仅清会话 Cookie，保留记住的凭据与设备信任',
        () async {
      final vpnUri = Uri.parse('https://v.hbu.cn/');
      await cookieJar.saveFromResponse(vpnUri, [
        Cookie('wengine_vpn_ticketv_hbu_cn', 'test_session_id'),
      ]);
      await secretStore.saveCredentials(
        username: '20231806007',
        password: 'pwd',
      );

      final controller = container.read(sessionControllerProvider.notifier);
      await controller.markAuthenticated(
        studentId: '20231806007',
        displayName: '赵睿哲',
      );

      await controller.logout();

      final state = container.read(sessionControllerProvider);
      expect(state.status, AuthStatus.unauthenticated);
      expect(state.displayName, isNull);
      expect(state.studentId, '20231806007');
      expect(fakeTransport.clearedSession, isTrue);
      expect(fakeTransport.clearedAll, isFalse);
      expect((await secretStore.readCredentials()).hasCredentials, isTrue);
      expect(await cookieJar.loadForRequest(vpnUri), isEmpty);
    });

    test('切换账号 logout(switchAccount: true) 彻底清空 WebView Cookie、凭据与段缓存',
        () async {
      final vpnUri = Uri.parse('https://v.hbu.cn/');
      await cookieJar.saveFromResponse(vpnUri, [
        Cookie('wengine_vpn_ticketv_hbu_cn', 'test_session_id'),
      ]);
      await secretStore.saveCredentials(
        username: '20231806007',
        password: 'pwd',
      );
      WebVpnUrlRewriter.registerValidatedTarget(
        'zhjw.hbu.cn',
        segment: '77726476706e69737468656265737421eaff4b8b69386a45300b87',
        scheme: 'https',
      );

      final controller = container.read(sessionControllerProvider.notifier);
      await controller.markAuthenticated(
        studentId: '20231806007',
        displayName: '赵睿哲',
      );

      await controller.logout(switchAccount: true);

      final state = container.read(sessionControllerProvider);
      expect(state.status, AuthStatus.unauthenticated);
      expect(state.studentId, isNull);
      expect(state.displayName, isNull);
      expect(fakeTransport.clearedAll, isTrue);
      expect((await secretStore.readCredentials()).hasCredentials, isFalse);
      expect(WebVpnUrlRewriter.getValidatedTarget('zhjw.hbu.cn'), isNull);
      expect(await cookieJar.loadForRequest(vpnUri), isEmpty);
    });
  });
}

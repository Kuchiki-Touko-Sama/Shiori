import 'dart:async';
import 'dart:typed_data';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/network/cookie_jar_provider.dart';
import 'package:shiori/core/network/webview_cookie_bridge.dart';
import 'package:shiori/core/session/session_keep_alive.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/session/silent_session_refresher.dart';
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

class _FakeSilentSessionRefresher implements SilentSessionRefresher {
  _FakeSilentSessionRefresher(this.result);

  SilentRenewResult result;
  Duration delay = Duration.zero;
  int callCount = 0;

  @override
  Future<SilentRenewResult> trySilentRenew({
    required NetworkMode networkMode,
  }) async {
    callCount++;
    if (delay > Duration.zero) {
      await Future<void>.delayed(delay);
    }
    return result;
  }
}

class _FakeHeadlessRunner implements HeadlessSsoRunner {
  _FakeHeadlessRunner(this.outcome);

  SilentRenewOutcome outcome;
  int callCount = 0;

  @override
  Future<SilentRenewOutcome> run({
    required NetworkMode networkMode,
    required Duration timeout,
  }) async {
    callCount++;
    return outcome;
  }
}

class _StubCasDioAdapter implements HttpClientAdapter {
  _StubCasDioAdapter(this.handler);

  final Future<ResponseBody> Function(RequestOptions options) handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      handler(options);

  @override
  void close({bool force = false}) {}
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

    test('冷启动探活 expired 时自动走静默续期，续期成功恢复 authenticated', () async {
      final vpnUri = Uri.parse('https://v.hbu.cn/');
      await cookieJar.saveFromResponse(vpnUri, [
        Cookie('wengine_vpn_ticketv_hbu_cn', 'stale_ticket'),
      ]);
      await prefs.setBool('session.had_session', true);

      final fakeRefresher = _FakeSilentSessionRefresher(
        const SilentRenewResult(
          outcome: SilentRenewOutcome.renewed,
          displayName: '赵睿哲',
          studentId: '20231806007',
        ),
      );
      final customContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          cookieJarProvider.overrideWithValue(cookieJar),
          secretStoreProvider.overrideWithValue(secretStore),
          sessionVerifierProvider.overrideWithValue(verifier),
          silentSessionRefresherProvider.overrideWithValue(fakeRefresher),
          webViewCookieBridgeProvider.overrideWithValue(
            WebViewCookieBridge(transport: fakeTransport),
          ),
        ],
      );
      addTearDown(customContainer.dispose);

      verifier.nextResult = const SessionProbeResult(
        outcome: SessionProbeOutcome.expired,
      );

      final controller =
          customContainer.read(sessionControllerProvider.notifier);
      await controller.checkInitialSession();

      final state = customContainer.read(sessionControllerProvider);
      expect(fakeRefresher.callCount, 1);
      expect(state.status, AuthStatus.authenticated);
      expect(state.displayName, '赵睿哲');
      expect(state.lastVerifiedTime, isNotNull);
    });

    test('单飞并发合并：多次并发 trySilentRenew 仅调用一次底层续期引擎', () async {
      final fakeRefresher = _FakeSilentSessionRefresher(
        const SilentRenewResult(
          outcome: SilentRenewOutcome.renewed,
          displayName: '赵睿哲',
        ),
      )..delay = const Duration(milliseconds: 20);

      final customContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          cookieJarProvider.overrideWithValue(cookieJar),
          secretStoreProvider.overrideWithValue(secretStore),
          sessionVerifierProvider.overrideWithValue(verifier),
          silentSessionRefresherProvider.overrideWithValue(fakeRefresher),
          webViewCookieBridgeProvider.overrideWithValue(
            WebViewCookieBridge(transport: fakeTransport),
          ),
        ],
      );
      addTearDown(customContainer.dispose);

      final controller =
          customContainer.read(sessionControllerProvider.notifier);
      final results = await Future.wait([
        controller.trySilentRenew(),
        controller.trySilentRenew(),
        controller.trySilentRenew(),
      ]);

      expect(results, [true, true, true]);
      expect(fakeRefresher.callCount, 1);
      expect(
        customContainer.read(sessionControllerProvider).status,
        AuthStatus.authenticated,
      );
    });

    test('ensureFreshSession 在节流窗口内不重复发包，超时或唤醒后正常核验', () async {
      final controller = container.read(sessionControllerProvider.notifier);
      verifier.nextResult = const SessionProbeResult(
        outcome: SessionProbeOutcome.valid,
        displayName: '赵睿哲',
      );
      await controller.markAuthenticated(studentId: '20231806007');
      final initialCalls = verifier.callCount;

      // 3 分钟节流期内调用应跳过探活
      await controller.ensureFreshSession();
      expect(verifier.callCount, initialCalls);

      // 强制保活应发送一次探活
      await controller.keepAlivePing();
      expect(verifier.callCount, initialCalls + 1);
    });

    test('SessionKeepAliveService 前后台切换正确启停保活并触发唤醒检查', () async {
      var resumeCount = 0;
      var pingCount = 0;
      final service = SessionKeepAliveService(
        keepAliveInterval: const Duration(milliseconds: 40),
        onKeepAlivePing: () async => pingCount++,
        onResumeCheck: (_) async => resumeCount++,
      )..start();
      addTearDown(service.dispose);

      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(pingCount, greaterThanOrEqualTo(1));

      // 进入后台暂停后不再触发前台保活
      service.handleLifecycleChanged(AppLifecycleState.paused);
      final pausedCount = pingCount;
      await Future<void>.delayed(const Duration(milliseconds: 65));
      expect(pingCount, pausedCount);

      // 切回前台触发一次唤醒检查
      service.handleLifecycleChanged(AppLifecycleState.resumed);
      expect(resumeCount, 1);
    });

    test('HbuSilentSessionRefresher Tier A 使用公网 CASTGC 免密换票且跳过 WebVPN 改写',
        () async {
      await cookieJar.saveFromResponse(
        Uri.parse('https://cas.hbu.edu.cn/lyuapServer/'),
        [
          Cookie('CASTGC', 'TGT-valid-72h')
            ..domain = 'cas.hbu.edu.cn'
            ..path = '/lyuapServer',
        ],
      );

      final visitedPaths = <String>[];
      var urpReady = false;
      final dio = Dio()
        ..httpClientAdapter = _StubCasDioAdapter((options) async {
          visitedPaths.add(options.path);
          if (options.path.contains('/lyuapServer/v1/tickets/TGT-valid-72h')) {
            return ResponseBody.fromString('ST-987654-CAS', 200);
          }
          if (options.path.contains('ticket=ST-987654-CAS')) {
            urpReady = true;
          }
          return ResponseBody.fromString('<html>ok</html>', 200);
        });

      final localVerifier = _FakeSessionVerifier(
        const SessionProbeResult(outcome: SessionProbeOutcome.expired),
      );
      final runner = _FakeHeadlessRunner(SilentRenewOutcome.renewed);

      // 使用拦截器验证 skipWebVpnRewriteKey 生效
      dio.interceptors.add(
        InterceptorsWrapper(
          onRequest: (options, handler) {
            if (options.path.contains('cas.hbu.edu.cn')) {
              expect(
                options.extra['shiori_skip_webvpn_rewrite'],
                isTrue,
              );
            }
            if (urpReady && options.path.contains('/login')) {
              localVerifier.nextResult = const SessionProbeResult(
                outcome: SessionProbeOutcome.valid,
                displayName: '赵睿哲',
              );
            }
            handler.next(options);
          },
        ),
      );

      final refresher = HbuSilentSessionRefresher(
        dio: dio,
        cookieJar: cookieJar,
        cookieBridge: WebViewCookieBridge(transport: fakeTransport),
        verifier: localVerifier,
        headlessRunner: runner,
      );

      final res = await refresher.trySilentRenew(networkMode: NetworkMode.webVpn);
      expect(res.outcome, SilentRenewOutcome.renewed);
      expect(res.displayName, '赵睿哲');
      expect(
        visitedPaths.any((p) => p.contains('/v1/tickets/TGT-valid-72h')),
        isTrue,
      );
      // Tier A 已经成功，不应浪费资源启动 Tier B 隐式 WebView
      expect(runner.callCount, 0);
    });

    test('HbuSilentSessionRefresher Tier A 无法直接恢复时无缝降级至 Tier B 隐式 WebView',
        () async {
      await cookieJar.saveFromResponse(
        Uri.parse('https://v.hbu.cn/'),
        [Cookie('wengine_vpn_ticketv_hbu_cn', 'old_tok')],
      );

      final dio = Dio()
        ..httpClientAdapter = _StubCasDioAdapter((_) async {
          return ResponseBody.fromString('<html>login</html>', 200);
        });

      var renewCompleted = false;
      final localVerifier = _FakeSessionVerifier(
        const SessionProbeResult(outcome: SessionProbeOutcome.expired),
      );

      final runner = _FakeHeadlessRunner(SilentRenewOutcome.renewed);
      final refresher = HbuSilentSessionRefresher(
        dio: dio,
        cookieJar: cookieJar,
        cookieBridge: WebViewCookieBridge(transport: fakeTransport),
        verifier: _CallbackVerifier(() {
          if (runner.callCount > 0 && !renewCompleted) {
            renewCompleted = true;
            return const SessionProbeResult(
              outcome: SessionProbeOutcome.valid,
              displayName: '赵睿哲',
            );
          }
          return localVerifier.nextResult;
        }),
        headlessRunner: runner,
      );

      final res = await refresher.trySilentRenew(networkMode: NetworkMode.webVpn);
      expect(runner.callCount, 1);
      expect(res.outcome, SilentRenewOutcome.renewed);
      expect(res.viaTier, 'TierB');
      expect(res.displayName, '赵睿哲');
    });

    test('Tier A 双票直签：ST-1 打通 WebVPN 后提取 URP 302 service 签发 ST-2 免 WebView 恢复',
        () async {
      await cookieJar.saveFromResponse(
        Uri.parse('https://cas.hbu.edu.cn/'),
        [
          Cookie('CASTGC', 'TGT-two-ticket-72h')
            ..domain = 'cas.hbu.edu.cn'
            ..path = '/',
        ],
      );

      final ticketServices = <String>[];
      var vpnAuthed = false;
      var urpAuthed = false;

      final dio = Dio()
        ..httpClientAdapter = _StubCasDioAdapter((options) async {
          if (options.path.contains('/lyuapServer/v1/tickets/TGT-two-ticket-72h')) {
            final data = options.data;
            final svc = data is Map ? (data['service']?.toString() ?? '') : '';
            ticketServices.add(svc);
            if (svc.contains('v.hbu.cn')) {
              return ResponseBody.fromString('ST-111111-VPN', 200);
            }
            if (svc.contains('zhjw.hbu.cn')) {
              return ResponseBody.fromString('ST-222222-URP', 200);
            }
          }
          if (options.path.contains('ticket=ST-111111-VPN')) {
            vpnAuthed = true;
            return ResponseBody.fromString('<html>vpn portal</html>', 200);
          }
          if (options.path.contains('ticket=ST-222222-URP')) {
            urpAuthed = true;
            return ResponseBody.fromString('<html>urp home</html>', 200);
          }
          if (options.path.contains('zhjw.hbu.cn/login') &&
              vpnAuthed &&
              !urpAuthed) {
            // 模拟 URP 返回 302 指向 WebVPN 代理下的 CAS SPA 登录入口
            return ResponseBody.fromString(
              '',
              302,
              headers: const <String, List<String>>{
                'location': <String>[
                  'https://v.hbu.cn/https/77726476706e69737468656265737421f3f652d22f327d1e7b0c9ce29b5b/lyuapServer/login?service=http%3A%2F%2Fzhjw.hbu.cn%2Fj_spring_cas_security_check',
                ],
              },
            );
          }
          return ResponseBody.fromString('<html>fallback</html>', 200);
        });

      final runner = _FakeHeadlessRunner(SilentRenewOutcome.renewed);
      final refresher = HbuSilentSessionRefresher(
        dio: dio,
        cookieJar: cookieJar,
        cookieBridge: WebViewCookieBridge(transport: fakeTransport),
        verifier: _CallbackVerifier(
          () => urpAuthed
              ? const SessionProbeResult(
                  outcome: SessionProbeOutcome.valid,
                  displayName: '赵睿哲',
                )
              : const SessionProbeResult(outcome: SessionProbeOutcome.expired),
        ),
        headlessRunner: runner,
      );

      final res = await refresher.trySilentRenew(networkMode: NetworkMode.webVpn);
      expect(res.outcome, SilentRenewOutcome.renewed);
      expect(res.viaTier, 'TierA');
      expect(res.displayName, '赵睿哲');
      expect(runner.callCount, 0);
      expect(ticketServices, [
        'https://v.hbu.cn/login?cas_login=true',
        'http://zhjw.hbu.cn/j_spring_cas_security_check',
      ]);
    });

    test('CAS 返回 TWOVERIFY 风控时立即终止且透传 serverDemandedTwoVerify，不空转 Tier B',
        () async {
      await cookieJar.saveFromResponse(
        Uri.parse('https://cas.hbu.edu.cn/'),
        [
          Cookie('CASTGC', 'TGT-ip-drift')
            ..domain = 'cas.hbu.edu.cn'
            ..path = '/',
        ],
      );

      final dio = Dio()
        ..httpClientAdapter = _StubCasDioAdapter((options) async {
          if (options.path.contains('/lyuapServer/v1/tickets/TGT-ip-drift')) {
            return ResponseBody.fromString(
              '{"meta":{"success":true},"data":{"code":"TWOVERIFY","twoVerifyWay":"1,2"}}',
              200,
            );
          }
          return ResponseBody.fromString('<html>login</html>', 200);
        });

      final runner = _FakeHeadlessRunner(SilentRenewOutcome.renewed);
      final refresher = HbuSilentSessionRefresher(
        dio: dio,
        cookieJar: cookieJar,
        cookieBridge: WebViewCookieBridge(transport: fakeTransport),
        verifier: _FakeSessionVerifier(
          const SessionProbeResult(outcome: SessionProbeOutcome.expired),
        ),
        headlessRunner: runner,
      );

      final res = await refresher.trySilentRenew(networkMode: NetworkMode.webVpn);
      expect(res.outcome, SilentRenewOutcome.requiresInteractiveAuth);
      expect(res.failureReason, SilentRenewFailureReason.serverDemandedTwoVerify);
      expect(res.message, contains('TWOVERIFY'));
      expect(runner.callCount, 0);
    });

    test('WebVPN 网关返回 IP 变更踢出时精准识别 webVpnIpChanged', () async {
      await cookieJar.saveFromResponse(
        Uri.parse('https://cas.hbu.edu.cn/'),
        [
          Cookie('CASTGC', 'TGT-vpn-ip')
            ..domain = 'cas.hbu.edu.cn'
            ..path = '/',
        ],
      );

      final dio = Dio()
        ..httpClientAdapter = _StubCasDioAdapter((options) async {
          if (options.path.contains('/lyuapServer/v1/tickets/TGT-vpn-ip')) {
            return ResponseBody.fromString('ST-555555-VPN', 200);
          }
          if (options.path.contains('ticket=ST-555555-VPN')) {
            return ResponseBody.fromString(
              '<html>您的账号IP发生变化，请重新登录 logoutByIpChange</html>',
              200,
            );
          }
          return ResponseBody.fromString('<html>login</html>', 200);
        });

      final runner = _FakeHeadlessRunner(SilentRenewOutcome.renewed);
      final refresher = HbuSilentSessionRefresher(
        dio: dio,
        cookieJar: cookieJar,
        cookieBridge: WebViewCookieBridge(transport: fakeTransport),
        verifier: _FakeSessionVerifier(
          const SessionProbeResult(outcome: SessionProbeOutcome.expired),
        ),
        headlessRunner: runner,
      );

      final res = await refresher.trySilentRenew(networkMode: NetworkMode.webVpn);
      expect(res.outcome, SilentRenewOutcome.requiresInteractiveAuth);
      expect(res.failureReason, SilentRenewFailureReason.webVpnIpChanged);
      expect(runner.callCount, 0);
    });

    test('ensureFreshSession 重连失败时把诊断 reason 与 message 写入 SessionState',
        () async {
      final vpnUri = Uri.parse('https://v.hbu.cn/');
      await cookieJar.saveFromResponse(vpnUri, [
        Cookie('wengine_vpn_ticketv_hbu_cn', 'stale_tok'),
      ]);
      await prefs.setBool('session.had_session', true);

      final diagMessage = HbuSilentSessionRefresher.failureMessageFor(
        SilentRenewFailureReason.serverDemandedTwoVerify,
      );
      final fakeRefresher = _FakeSilentSessionRefresher(
        SilentRenewResult(
          outcome: SilentRenewOutcome.requiresInteractiveAuth,
          failureReason: SilentRenewFailureReason.serverDemandedTwoVerify,
          message: diagMessage,
        ),
      );

      final customContainer = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          cookieJarProvider.overrideWithValue(cookieJar),
          secretStoreProvider.overrideWithValue(secretStore),
          sessionVerifierProvider.overrideWithValue(verifier),
          silentSessionRefresherProvider.overrideWithValue(fakeRefresher),
          webViewCookieBridgeProvider.overrideWithValue(
            WebViewCookieBridge(transport: fakeTransport),
          ),
        ],
      );
      addTearDown(customContainer.dispose);

      final controller =
          customContainer.read(sessionControllerProvider.notifier);
      await controller.markAuthenticated(studentId: '20231806007');
      verifier.nextResult = const SessionProbeResult(
        outcome: SessionProbeOutcome.expired,
      );

      await controller.ensureFreshSession(forceProbe: true);

      final state = customContainer.read(sessionControllerProvider);
      expect(state.status, AuthStatus.expired);
      expect(
        state.lastRenewFailureReason,
        SilentRenewFailureReason.serverDemandedTwoVerify,
      );
      expect(state.errorMessage, diagMessage);
    });

    test('CAS 服务端拒绝过期 CASTGC（HTTP 404）时透传 castgcExpiredOnServer',
        () async {
      await cookieJar.saveFromResponse(
        Uri.parse('https://cas.hbu.edu.cn/'),
        [
          Cookie('CASTGC', 'TGT-expired-old')
            ..domain = 'cas.hbu.edu.cn'
            ..path = '/',
        ],
      );

      final dio = Dio()
        ..httpClientAdapter = _StubCasDioAdapter((options) async {
          if (options.path.contains('/lyuapServer/v1/tickets/TGT-expired-old')) {
            return ResponseBody.fromString('TGT expired', 404);
          }
          return ResponseBody.fromString('<html>login</html>', 200);
        });

      final runner = _FakeHeadlessRunner(SilentRenewOutcome.requiresInteractiveAuth);
      final refresher = HbuSilentSessionRefresher(
        dio: dio,
        cookieJar: cookieJar,
        cookieBridge: WebViewCookieBridge(transport: fakeTransport),
        verifier: _FakeSessionVerifier(
          const SessionProbeResult(outcome: SessionProbeOutcome.expired),
        ),
        headlessRunner: runner,
      );

      final res = await refresher.trySilentRenew(networkMode: NetworkMode.webVpn);
      expect(res.outcome, SilentRenewOutcome.requiresInteractiveAuth);
      expect(res.failureReason, SilentRenewFailureReason.castgcExpiredOnServer);
      expect(res.message, contains('CASTGC'));
    });
  });
}

class _CallbackVerifier implements SessionVerifier {
  _CallbackVerifier(this.fn);

  final SessionProbeResult Function() fn;

  @override
  Future<SessionProbeResult> verifyAndRefresh({
    required NetworkMode networkMode,
  }) async =>
      fn();
}

import 'dart:convert';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/network/cookie_jar_provider.dart';
import 'package:shiori/core/network/dio_client.dart';
import 'package:shiori/core/network/webvpn_interceptor.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/core/transport/webvpn_url.dart';

void main() {
  group('WebVpnInterceptor URL 改写与会话监控测试', () {
    late WebVpnUrlRewriter rewriter;

    setUp(() {
      rewriter = WebVpnUrlRewriter.hbu();
      WebVpnInterceptor.lastAuthenticatedAt = null;
      WebVpnUrlRewriter.clearValidatedSegments();
    });

    test('WebVPN 模式下自动改写内网教务 URL', () {
      const isVpn = true;
      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => isVpn,
      );

      final options = RequestOptions(
        path: 'http://jwxt.hbu.edu.cn/xkAction.do?actionType=6',
      );

      final handler = RequestInterceptorHandler();
      interceptor.onRequest(options, handler);

      expect(options.path.startsWith('https://v.hbu.cn/http/'), isTrue);
      expect(options.queryParameters, isEmpty);
    });

    test('校园网直连模式下不改写 URL', () {
      const isVpn = false;
      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => isVpn,
      );

      const rawUrl = 'http://jwxt.hbu.edu.cn/xkAction.do?actionType=6';
      final options = RequestOptions(path: rawUrl);

      final handler = RequestInterceptorHandler();
      interceptor.onRequest(options, handler);

      expect(options.path, rawUrl);
    });

    test('已经是 v.hbu.cn 的请求不重复改写', () {
      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => true,
      );

      const vpnUrl = 'https://v.hbu.cn/login';
      final options = RequestOptions(path: vpnUrl);

      final handler = RequestInterceptorHandler();
      interceptor.onRequest(options, handler);

      expect(options.path, vpnUrl);
    });

    test('重定向到 /login 触发 onSessionExpired 回调', () async {
      var expiredTriggered = false;
      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => true,
        onSessionExpired: () {
          expiredTriggered = true;
        },
      );

      final response = Response<dynamic>(
        requestOptions: RequestOptions(path: 'https://v.hbu.cn/login'),
        data: '<html>登录页</html>',
      );

      await interceptor.onResponse(response, ResponseInterceptorHandler());

      expect(expiredTriggered, isTrue);
    });

    test('响应内容包含未登录关键字触发 onSessionExpired', () async {
      var expiredTriggered = false;
      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => true,
        onSessionExpired: () {
          expiredTriggered = true;
        },
      );

      final response = Response<dynamic>(
        requestOptions:
            RequestOptions(path: 'https://v.hbu.cn/http/test/score'),
        data: '<div>错误：您尚未登录，请重新认证</div>',
      );

      await interceptor.onResponse(response, ResponseInterceptorHandler());

      expect(expiredTriggered, isTrue);
    });

    test('在认证成功过渡保护期内不触发 onSessionExpired', () async {
      var expiredTriggered = false;
      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => true,
        onSessionExpired: () {
          expiredTriggered = true;
        },
      );

      // 模拟刚刚认证成功
      WebVpnInterceptor.markAuthenticatedNow();

      final response = Response<dynamic>(
        requestOptions: RequestOptions(path: 'https://v.hbu.cn/login'),
        data: '<html>登录页</html>',
      );

      await interceptor.onResponse(response, ResponseInterceptorHandler());

      expect(expiredTriggered, isFalse);
    });

    test('动态注册权威 Host Segment 后优先使用权威密文', () {
      const customSeg = '77726476706e69737468656265737421abcdef1234567890';
      WebVpnUrlRewriter.registerValidatedSegment('zhjw.hbu.cn', customSeg);

      final options = RequestOptions(
        path: 'http://zhjw.hbu.cn/student/courseSelect',
      );

      WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => true,
      ).onRequest(options, RequestInterceptorHandler());

      expect(
        options.path,
        'https://v.hbu.cn/http/$customSeg/student/courseSelect',
      );
    });

    test('重定向至 cas.hbu.edu.cn/lyuapServer/login 触发 onSessionExpired',
        () async {
      var expiredTriggered = false;
      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => false,
        onSessionExpired: () => expiredTriggered = true,
      );

      final response = Response<dynamic>(
        requestOptions: RequestOptions(
          path: 'https://cas.hbu.edu.cn/lyuapServer/login?service=https://eportal.hbu.edu.cn/shiro-cas',
        ),
        data: '<html>统一身份认证</html>',
      );

      await interceptor.onResponse(response, ResponseInterceptorHandler());
      expect(expiredTriggered, isTrue);
    });

    test('WebVPN 代理下的 CAS 响应与字节流(List<int>) CAS 表单均触发过期检测',
        () async {
      var count = 0;
      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => true,
        onSessionExpired: () => count++,
      );

      final proxiedCasResp = Response<dynamic>(
        requestOptions: RequestOptions(
          path:
              'https://v.hbu.cn/https/77726476706e69737468656265737421f3f652d22f327d1e7b0c9ce29b5b/lyuapServer/login',
        ),
        data: utf8.encode('<html>统一身份认证 请输入算术答案</html>'),
      );

      await interceptor.onResponse(proxiedCasResp, ResponseInterceptorHandler());
      expect(count, 1);

      // 探活请求携带 skipExpiredCallbackKey 时不重复触发全局回调
      final probeResp = Response<dynamic>(
        requestOptions: RequestOptions(
          path: 'https://v.hbu.cn/login',
          extra: const {WebVpnInterceptor.skipExpiredCallbackKey: true},
        ),
        data: utf8.encode('<html>WEBVPN资源访问系统</html>'),
      );
      await interceptor.onResponse(probeResp, ResponseInterceptorHandler());
      expect(count, 1);
    });

    test('skipWebVpnRewriteKey 在 WebVPN 模式下保持公网 CAS URL 不被代理改写', () {
      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => true,
      );
      const casUrl = 'https://cas.hbu.edu.cn/lyuapServer/v1/tickets/TGT-1';
      final options = RequestOptions(
        path: casUrl,
        extra: const {WebVpnInterceptor.skipWebVpnRewriteKey: true},
      );

      interceptor.onRequest(options, RequestInterceptorHandler());
      expect(options.path, casUrl);
    });

    test('Dio Client User-Agent 与 WebView UA 严格一致且移除 Shiori/1.0 尾标', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          cookieJarProvider.overrideWithValue(CookieJar()),
        ],
      );
      addTearDown(container.dispose);

      final dio = container.read(dioClientProvider);
      final ua = dio.options.headers['User-Agent'] as String?;
      expect(ua, kAppBrowserUserAgent);
      expect(ua, isNot(contains('Shiori/1.0')));
    });

    test('遇到登录跳转时先尝试静默续期并成功重放原请求而不误报过期', () async {
      var expiredCount = 0;
      var renewCount = 0;
      var retryCount = 0;

      final interceptor = WebVpnInterceptor(
        rewriter: rewriter,
        isWebVpnMode: () => true,
        onSessionExpired: () => expiredCount++,
        onTrySilentRenew: () async {
          renewCount++;
          return true;
        },
        retryRequest: (options) async {
          retryCount++;
          // 验证已剥离旧 cookie header 并标记不死循环
          expect(options.headers.containsKey('cookie'), isFalse);
          expect(options.extra['shiori_retried_after_renew'], isTrue);
          return Response<dynamic>(
            requestOptions: options,
            data: '<html>URP课程表正文</html>',
            statusCode: 200,
          );
        },
      );

      final expiredResp = Response<dynamic>(
        requestOptions: RequestOptions(
          path: 'https://v.hbu.cn/https/test/index',
          headers: <String, dynamic>{'cookie': 'JSESSIONID=expired'},
        ),
        data: utf8.encode('<html>WEBVPN资源访问系统</html>'),
      );

      final handler = _RecordingResponseHandler();
      await interceptor.onResponse(expiredResp, handler);

      expect(renewCount, 1);
      expect(retryCount, 1);
      expect(expiredCount, 0);
      expect(handler.resolvedResponse?.data, '<html>URP课程表正文</html>');
    });
  });
}

class _RecordingResponseHandler extends ResponseInterceptorHandler {
  Response<dynamic>? resolvedResponse;

  @override
  void resolve(
    Response<dynamic> response, [
    bool callFollowingResponseInterceptor = false,
  ]) {
    resolvedResponse = response;
  }
}

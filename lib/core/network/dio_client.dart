import 'package:dio/dio.dart';
import 'package:dio_cookie_manager/dio_cookie_manager.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/core/network/cookie_jar_provider.dart';
import 'package:shiori/core/network/webvpn_interceptor.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/transport/webvpn_url.dart';

/// 全局统一的移动端浏览器 User-Agent（Dio 与 WebView 严格保持一致，避免指纹不一致触发 CAS/网关踢出）。
const String kAppBrowserUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36';

/// 全局 Dio 客户端 Provider。
///
/// 具备能力：
/// 1. 自动挂载持久化 Cookie 管理器（[CookieManager]）；
/// 2. 自动挂载 WebVPN 改写与会话过期检测拦截器（[WebVpnInterceptor]）；
/// 3. 统一移动端浏览器 User-Agent，保障教务系统与 CAS 兼容；
/// 4. 通过按需读取 `networkMode` 避免认证状态切换时反复销毁重建 [Dio]。
final dioClientProvider = Provider<Dio>((ref) {
  final cookieJar = ref.watch(cookieJarProvider);

  final dio = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 15),
      receiveTimeout: const Duration(seconds: 15),
      sendTimeout: const Duration(seconds: 15),
      headers: <String, dynamic>{
        'User-Agent': kAppBrowserUserAgent,
        'Accept':
            'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'zh-CN,zh;q=0.9,en;q=0.8',
      },
    ),
  );

  dio.interceptors.addAll([
    // 1. WebVpnInterceptor 必须先于 CookieManager 执行：
    // 校外模式下先将目标 URL（如 https://zhjw.hbu.cn/...）改写为网关代理 URL（https://v.hbu.cn/https/...）；
    // 使得后置的 CookieManager 能够精准以目标域名 v.hbu.cn 提取并注入网瑞达网关鉴权 Cookie。
    WebVpnInterceptor(
      rewriter: WebVpnUrlRewriter.hbu(),
      isWebVpnMode: () =>
          ref.read(sessionControllerProvider).networkMode == NetworkMode.webVpn,
      onTrySilentRenew: () =>
          ref.read(sessionControllerProvider.notifier).trySilentRenew(),
      retryRequest: (options) => dio.fetch<dynamic>(options),
      onSessionExpired: () {
        ref.read(sessionControllerProvider.notifier).markExpired();
      },
    ),
    // 2. CookieManager 根据最终请求的目标 URI 加载并回写 Cookie
    CookieManager(cookieJar),
  ]);

  return dio;
});

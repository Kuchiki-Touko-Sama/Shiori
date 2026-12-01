import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:shiori/core/transport/webvpn_url.dart';

/// 会话失效回调。
typedef SessionExpiredCallback = void Function();

/// 网瑞达（WebVPN）请求与会话拦截器。
///
/// 1. 在校外 WebVPN 模式下，自动把教务内网地址转换为 WebVPN 加密访问地址；
/// 2. 监听响应（含字节流与文本流），若被重定向至 CAS/WebVPN 登录页或返回未登录页面，触发 [onSessionExpired]。
class WebVpnInterceptor extends Interceptor {
  WebVpnInterceptor({
    required this.rewriter,
    required this.isWebVpnMode,
    this.onSessionExpired,
    this.gracePeriod = const Duration(seconds: 5),
  });

  /// 请求扩展参数标记：为 true 时仅检测响应状态而不触发全局 [onSessionExpired] 回调（用于探活/登录验证）。
  static const String skipExpiredCallbackKey = 'shiori_skip_expired_callback';

  /// WebVPN URL 改写工具
  final WebVpnUrlRewriter rewriter;

  /// 是否处于 WebVPN 访问模式（校外）
  final bool Function() isWebVpnMode;

  /// 会话过期通知回调
  final SessionExpiredCallback? onSessionExpired;

  /// 刚完成登录认证后的免扰过渡期（防止并发拉取请求瞬断误判）
  final Duration gracePeriod;

  /// 最近一次认证成功的时刻
  static DateTime? lastAuthenticatedAt;

  /// 标记当前完成认证，启动过渡保护期
  static void markAuthenticatedNow() {
    lastAuthenticatedAt = DateTime.now();
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (isWebVpnMode()) {
      final uri = options.uri;
      if (uri.hasScheme &&
          uri.host.isNotEmpty &&
          uri.host.toLowerCase() != rewriter.webvpnHost.toLowerCase()) {
        final webvpnUri = rewriter.toWebVpn(uri);
        options
          ..path = webvpnUri.toString()
          ..queryParameters = <String, dynamic>{};
      }
    }
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final skipCallback =
        response.requestOptions.extra[skipExpiredCallbackKey] == true;
    if (!skipCallback && isExpiredResponse(response.data, response.realUri)) {
      final lastAuth = lastAuthenticatedAt;
      final inGracePeriod = lastAuth != null &&
          DateTime.now().difference(lastAuth) < gracePeriod;
      if (!inGracePeriod) {
        onSessionExpired?.call();
      }
    }
    handler.next(response);
  }

  /// 判断单次响应是否实际落回了登录页/CAS 认证页/未登录提示页。
  bool isExpiredResponse(dynamic data, Uri realUri) {
    if (isAuthRedirectUri(realUri)) {
      return true;
    }

    final text = _extractInspectableText(data);
    if (text != null && text.isNotEmpty) {
      if (text.contains('WEBVPN资源访问系统') ||
          text.contains('cas_login=true') ||
          (text.contains('统一身份认证') &&
              (text.contains('password') ||
                  text.contains('userName') ||
                  text.contains('算术答案') ||
                  text.contains('短信登录') ||
                  text.contains('lyuapServer')))) {
        return true;
      }
      if (text.contains('您尚未登录') ||
          text.contains('用户未登录') ||
          text.contains('请重新登录') ||
          text.contains('会话已过期') ||
          text.contains('登录超时') ||
          text.contains('有人登陆了您的账号')) {
        return true;
      }
    }
    return false;
  }

  /// 检查最终落地 URI 是否为 WebVPN 登录页、CAS 认证页、融合门户或 URP 登录页。
  bool isAuthRedirectUri(Uri realUri) {
    var effectiveUri = realUri;
    if (realUri.host.toLowerCase() == rewriter.webvpnHost.toLowerCase()) {
      final path = realUri.path.toLowerCase();
      if (path == '/login' ||
          path.startsWith('/cas/') ||
          path.contains('/auth/')) {
        return true;
      }
      try {
        effectiveUri = rewriter.toOrdinary(realUri);
      } on FormatException {
        return false;
      }
    }

    final host = effectiveUri.host.toLowerCase();
    final path = effectiveUri.path.toLowerCase();

    if (host.contains('cas.hbu.edu.cn') ||
        host.contains('sso.hbu.cn') ||
        path.contains('/lyuapserver/')) {
      return true;
    }
    if (host.contains('eportal.hbu.edu.cn') && path.contains('shiro-cas')) {
      return true;
    }
    if ((host.contains('zhjw.hbu.cn') || host.contains('jwxt.hbu.edu.cn')) &&
        (path == '/login' ||
            path.endsWith('/login.jsp') ||
            path.endsWith('/loginaction.do'))) {
      return true;
    }
    return false;
  }

  static String? _extractInspectableText(dynamic data) {
    if (data is String) {
      return data.length > 16384 ? data.substring(0, 16384) : data;
    }
    if (data is List<int> && data.isNotEmpty) {
      final sample = data.length > 16384 ? data.sublist(0, 16384) : data;
      return utf8.decode(sample, allowMalformed: true);
    }
    return null;
  }
}

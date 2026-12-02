import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cookie_jar/cookie_jar.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/core/network/cookie_jar_provider.dart';
import 'package:shiori/core/network/dio_client.dart';
import 'package:shiori/core/network/webview_cookie_bridge.dart';
import 'package:shiori/core/network/webvpn_interceptor.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/transport/webvpn_url.dart';
import 'package:shiori/data/gateway/hbu_urp_gateway.dart';
import 'package:shiori/features/auth/auth_flow_state.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 后台静默续期结果分类。
enum SilentRenewOutcome {
  /// 续期成功，且已重新通过 URP `/index` 核验
  renewed,

  /// 需要用户交互完成验证（图形算术码 / 短信验证码 / 无可用票据）
  requiresInteractiveAuth,

  /// 网络离线或请求超时（保持本地离线缓存可读）
  offline,
}

/// 后台静默续期详情。
class SilentRenewResult {
  const SilentRenewResult({
    required this.outcome,
    this.displayName,
    this.studentId,
    this.currentWeek,
    this.message,
  });

  final SilentRenewOutcome outcome;
  final String? displayName;
  final String? studentId;
  final int? currentWeek;
  final String? message;
}

/// 后台无感续期服务接口（支持单元测试替换）。
abstract interface class SilentSessionRefresher {
  Future<SilentRenewResult> trySilentRenew({
    required NetworkMode networkMode,
  });
}

/// 无操作实现（用于非真机环境或已替换探活器时的单测隔离）。
class NoopSilentSessionRefresher implements SilentSessionRefresher {
  const NoopSilentSessionRefresher();

  @override
  Future<SilentRenewResult> trySilentRenew({
    required NetworkMode networkMode,
  }) async {
    return const SilentRenewResult(
      outcome: SilentRenewOutcome.requiresInteractiveAuth,
    );
  }
}

/// 后台隐式 WebView SSO 执行器抽象（便于在无真机平台测试 Tier A/B 协同）。
abstract interface class HeadlessSsoRunner {
  Future<SilentRenewOutcome> run({
    required NetworkMode networkMode,
    required Duration timeout,
  });
}

/// 供根节点挂载 1×1 像素隐式续期 WebView 的全局控制器状态。
class OffstageSsoHostNotifier extends Notifier<WebViewController?> {
  @override
  WebViewController? build() => null;

  WebViewController? get controller => state;

  set controller(WebViewController? value) {
    state = value;
  }

  void clear(WebViewController current) {
    if (identical(state, current)) {
      state = null;
    }
  }
}

final offstageSsoHostProvider =
    NotifierProvider<OffstageSsoHostNotifier, WebViewController?>(
  OffstageSsoHostNotifier.new,
);

/// 基于 Android 1×1 隐式 `WebViewWidget` 的免密 SSO 续期执行器。
///
/// 仅依靠持久化 Cookie、`CASTGC` 与 `localStorage` 设备信任完成自动重定向；
/// 一旦命中需要用户人工输入的算术验证码或短信 MFA 页即立即终止，绝不自动提交或触发短信轰炸。
class AndroidHeadlessSsoRunner implements HeadlessSsoRunner {
  AndroidHeadlessSsoRunner({
    required this.dio,
    required this.cookieJar,
    required this.cookieBridge,
    required this.hostNotifier,
  });

  final Dio dio;
  final CookieJar cookieJar;
  final WebViewCookieBridge cookieBridge;
  final OffstageSsoHostNotifier hostNotifier;

  @override
  Future<SilentRenewOutcome> run({
    required NetworkMode networkMode,
    required Duration timeout,
  }) async {
    if (kIsWeb ||
        defaultTargetPlatform != TargetPlatform.android ||
        WebViewPlatform.instance == null) {
      return SilentRenewOutcome.requiresInteractiveAuth;
    }

    if (networkMode == NetworkMode.webVpn) {
      await HbuSilentSessionRefresher.ensureWebVpnPreWarmed(
        dio: dio,
        cookieJar: cookieJar,
        cookieBridge: cookieBridge,
        forceRefresh: true,
      );
    }
    await cookieBridge.syncFromCookieJar(cookieJar: cookieJar);

    final completer = Completer<SilentRenewOutcome>();
    final controller = WebViewController();
    Timer? inspectTimer;
    Timer? timeoutTimer;
    Timer? casGraceTimer;

    var webVpnClickCount = 0;
    var portalClickCount = 0;
    var sawCasInteractiveOnce = false;
    var finished = false;

    void finish(SilentRenewOutcome outcome) {
      if (finished) return;
      finished = true;
      inspectTimer?.cancel();
      timeoutTimer?.cancel();
      casGraceTimer?.cancel();
      if (!completer.isCompleted) {
        completer.complete(outcome);
      }
    }

    Future<void> inspect(String url) async {
      if (finished) return;
      final uri = Uri.tryParse(url);
      if (uri == null) return;

      try {
        await controller.runJavaScript(
          '''
          (function() {
            window.open = function(u) { if (u) window.location.href = u; return window; };
          })();
          ''',
        );
        final rawDom = await controller.runJavaScriptReturningResult(
          HbuAuthDomScripts.inspectDomJs,
        );
        final domInfo = HbuAuthDomScripts.parseDomProbeResult(rawDom);
        final effectiveHref = (domInfo['href'] as String?) ?? url;
        final effectiveUri = Uri.tryParse(effectiveHref) ?? uri;

        final analysis = HbuAuthClassifier.classify(
          currentUri: effectiveUri,
          pageTitle: domInfo['title'] as String? ?? '',
          bodyText: domInfo['bodyText'] as String? ?? '',
          hasPasswordInput: domInfo['hasPasswordInput'] == true,
          hasVisibleSmsInput: domInfo['hasVisibleSmsInput'] == true,
          hasPortalAppItem: domInfo['hasPortalAppItem'] == true,
          hasWebVpnCasButton: domInfo['hasWebVpnCasButton'] == true,
        );

        if (analysis.capturedHost != null && analysis.capturedSegment != null) {
          WebVpnUrlRewriter.registerValidatedTarget(
            analysis.capturedHost!,
            segment: analysis.capturedSegment!,
            scheme: analysis.capturedScheme,
          );
        }

        switch (analysis.stage) {
          case AuthFlowStage.urpReady:
            if (effectiveUri.host.toLowerCase() ==
                WebVpnUrlRewriter.hbuWebVpnHost) {
              WebVpnUrlRewriter.registerFromWebVpnUri(effectiveUri);
            }
            await cookieBridge.syncToCookieJar(
              cookieJar: cookieJar,
              activePageUri: effectiveUri,
            );
            finish(SilentRenewOutcome.renewed);

          case AuthFlowStage.webVpnGate:
            if (webVpnClickCount == 0 &&
                domInfo['hasWebVpnCasButton'] == true) {
              webVpnClickCount++;
              await controller
                  .runJavaScript(HbuAuthDomScripts.clickWebVpnCasJs);
            } else if (webVpnClickCount > 0 &&
                domInfo['hasPasswordInput'] == true) {
              finish(SilentRenewOutcome.requiresInteractiveAuth);
            }

          case AuthFlowStage.eportal:
            if (portalClickCount >= 2) {
              finish(SilentRenewOutcome.requiresInteractiveAuth);
              return;
            }
            final clicked = await controller.runJavaScriptReturningResult(
              HbuAuthDomScripts.clickPortalUrpJs,
            );
            if (clicked.toString().contains('clicked')) {
              portalClickCount++;
            } else {
              inspectTimer?.cancel();
              inspectTimer = Timer(const Duration(milliseconds: 800), () {
                unawaited(inspect(effectiveHref));
              });
            }

          case AuthFlowStage.casPrimary:
            // 给 CAS React SPA 短暂窗口执行本地 CASTGC 免密自动跳转
            if (!sawCasInteractiveOnce) {
              sawCasInteractiveOnce = true;
              casGraceTimer?.cancel();
              casGraceTimer = Timer(const Duration(milliseconds: 1400), () async {
                if (finished) return;
                final latestUrl = await controller.currentUrl();
                if (latestUrl == null ||
                    latestUrl.contains('/lyuapServer/')) {
                  finish(SilentRenewOutcome.requiresInteractiveAuth);
                } else {
                  unawaited(inspect(latestUrl));
                }
              });
            } else if (domInfo['hasPasswordInput'] == true) {
              finish(SilentRenewOutcome.requiresInteractiveAuth);
            }

          case AuthFlowStage.casMfaSms:
            finish(SilentRenewOutcome.requiresInteractiveAuth);

          case AuthFlowStage.initial:
          case AuthFlowStage.verifying:
          case AuthFlowStage.completed:
            break;
        }
      } on Exception {
        // 忽略页面跳转过程中的瞬态 JS 报错
      }
    }

    void scheduleInspect(String url, {int delayMs = 280}) {
      if (finished) return;
      inspectTimer?.cancel();
      inspectTimer = Timer(Duration(milliseconds: delayMs), () {
        unawaited(inspect(url));
      });
    }

    try {
      await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await controller.setUserAgent(kAppBrowserUserAgent);
      await controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            if (uri != null) {
              final rewritten = HbuAuthDomScripts.rewriteUrpForWebVpnIfNeeded(
                uri,
                isWebVpnMode: networkMode == NetworkMode.webVpn,
              );
              if (rewritten != null) {
                unawaited(controller.loadRequest(rewritten));
                return NavigationDecision.prevent;
              }
            }
            return NavigationDecision.navigate;
          },
          onUrlChange: (change) {
            final url = change.url;
            if (url != null && url.isNotEmpty) {
              scheduleInspect(url, delayMs: 250);
            }
          },
          onPageFinished: (url) {
            scheduleInspect(url, delayMs: 220);
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true && !finished) {
              // 主框架网络不可达（如无网环境）尽快结束隐式等待
              finish(SilentRenewOutcome.offline);
            }
          },
        ),
      );

      hostNotifier.controller = controller;
      timeoutTimer = Timer(timeout, () {
        finish(SilentRenewOutcome.requiresInteractiveAuth);
      });

      final targetUri = networkMode == NetworkMode.webVpn
          ? HbuAuthDomScripts.buildPublicCasForWebVpnUri()
          : HbuAuthDomScripts.eportalEntryUri;
      await controller.loadRequest(targetUri);

      return await completer.future;
    } on Exception {
      return SilentRenewOutcome.requiresInteractiveAuth;
    } finally {
      inspectTimer?.cancel();
      timeoutTimer?.cancel();
      casGraceTimer?.cancel();
      hostNotifier.clear(controller);
    }
  }
}

/// 河北大学双层（纯 Dio SSO + 隐式 WebView）无感会话续期实现。
class HbuSilentSessionRefresher implements SilentSessionRefresher {
  HbuSilentSessionRefresher({
    required this.dio,
    required this.cookieJar,
    required this.cookieBridge,
    required this.verifier,
    this.headlessRunner,
    this.enableHeadlessWebView = true,
    this.headlessTimeout = const Duration(seconds: 8),
  });

  final Dio dio;
  final CookieJar cookieJar;
  final WebViewCookieBridge cookieBridge;
  final SessionVerifier verifier;
  final HeadlessSsoRunner? headlessRunner;
  final bool enableHeadlessWebView;
  final Duration headlessTimeout;

  static const Map<String, dynamic> _probeExtra = <String, dynamic>{
    WebVpnInterceptor.skipExpiredCallbackKey: true,
  };

  static const Map<String, dynamic> _publicDirectExtra = <String, dynamic>{
    WebVpnInterceptor.skipExpiredCallbackKey: true,
    WebVpnInterceptor.skipWebVpnRewriteKey: true,
  };

  /// 在走公网 CAS -> `https://v.hbu.cn/login?cas_login=true` 回调前预热 WebVPN 网关票据。
  ///
  /// 实测若未预先持有 `wengine_vpn_ticketv_hbu_cn`，`v.hbu.cn` 收到回调 `ticket=` 时会先
  /// `302 -> /login` 并丢弃 query 参数导致验证失败。
  static Future<void> ensureWebVpnPreWarmed({
    required Dio dio,
    required CookieJar cookieJar,
    required WebViewCookieBridge cookieBridge,
    bool forceRefresh = false,
  }) async {
    try {
      if (!forceRefresh) {
        final existing =
            await cookieJar.loadForRequest(HbuAuthDomScripts.webVpnGateUri);
        final hasTicket = existing.any(
          (c) =>
              c.name.toLowerCase().contains('wengine_vpn_ticket') &&
              c.value.isNotEmpty,
        );
        if (hasTicket) {
          await cookieBridge.syncFromCookieJar(
            cookieJar: cookieJar,
            targets: <Uri>[HbuAuthDomScripts.webVpnGateUri],
          );
          return;
        }
      }

      await dio.get<List<int>>(
        HbuAuthDomScripts.webVpnGateUri.toString(),
        options: Options(
          responseType: ResponseType.bytes,
          sendTimeout: const Duration(seconds: 4),
          receiveTimeout: const Duration(seconds: 4),
          extra: _publicDirectExtra,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      await cookieBridge.syncFromCookieJar(
        cookieJar: cookieJar,
        targets: <Uri>[HbuAuthDomScripts.webVpnGateUri],
      );
    } on Exception {
      // 网络异常时忽略预热错误，保留后续逻辑处理
    }
  }

  @override
  Future<SilentRenewResult> trySilentRenew({
    required NetworkMode networkMode,
  }) async {
    if (!await _hasAnyCredentialCookie()) {
      return const SilentRenewResult(
        outcome: SilentRenewOutcome.requiresInteractiveAuth,
      );
    }

    // Tier A: 纯 Dio 尝试 URP 站内 SSO 重定向与公网 CASTGC ST 换票
    final tierAResult = await _tryTierADioSso(networkMode);
    if (tierAResult.outcome != SilentRenewOutcome.requiresInteractiveAuth) {
      return tierAResult;
    }

    // Tier B: 隐式后台 1x1 WebView（兼容 React/Vue SPA 及 WebView localStorage 设备信任）
    final runner = headlessRunner;
    if (enableHeadlessWebView && runner != null) {
      final outcome = await runner.run(
        networkMode: networkMode,
        timeout: headlessTimeout,
      );
      if (outcome == SilentRenewOutcome.renewed) {
        final probe =
            await verifier.verifyAndRefresh(networkMode: networkMode);
        if (probe.outcome == SessionProbeOutcome.valid) {
          await cookieBridge.syncFromCookieJar(cookieJar: cookieJar);
          return _fromProbe(probe);
        }
        if (probe.outcome == SessionProbeOutcome.offline) {
          return SilentRenewResult(
            outcome: SilentRenewOutcome.offline,
            message: probe.message,
          );
        }
      } else if (outcome == SilentRenewOutcome.offline) {
        return const SilentRenewResult(
          outcome: SilentRenewOutcome.offline,
          message: '网络连接超时，已进入离线查看模式',
        );
      }
    }

    return const SilentRenewResult(
      outcome: SilentRenewOutcome.requiresInteractiveAuth,
    );
  }

  Future<SilentRenewResult> _tryTierADioSso(NetworkMode networkMode) async {
    // A1: 直接访问 URP /login 尝试走既有网关/SSO 会话续签 JSESSIONID
    try {
      await dio.get<List<int>>(
        '${HbuUrpGateway.hbuJwxtBase}/login',
        options: Options(
          responseType: ResponseType.bytes,
          followRedirects: true,
          maxRedirects: 5,
          extra: _probeExtra,
          validateStatus: (status) => status != null && status < 400,
        ),
      );
      final quickProbe =
          await verifier.verifyAndRefresh(networkMode: networkMode);
      if (quickProbe.outcome == SessionProbeOutcome.valid) {
        await cookieBridge.syncFromCookieJar(cookieJar: cookieJar);
        return _fromProbe(quickProbe);
      }
      if (quickProbe.outcome == SessionProbeOutcome.offline) {
        return SilentRenewResult(
          outcome: SilentRenewOutcome.offline,
          message: quickProbe.message,
        );
      }
    } on DioException catch (e) {
      if (_isNetworkOfflineError(e)) {
        return const SilentRenewResult(
          outcome: SilentRenewOutcome.offline,
          message: '网络连接超时，已进入离线查看模式',
        );
      }
    } on Exception {
      // 继续尝试公网 CASTGC 换票
    }

    // A2: 尝试以公网域名下保存的 CASTGC 直接向 CAS 换取新 ST 票据
    final tgt = await _findCasTgc();
    if (tgt != null && tgt.isNotEmpty) {
      if (networkMode == NetworkMode.webVpn) {
        await ensureWebVpnPreWarmed(
          dio: dio,
          cookieJar: cookieJar,
          cookieBridge: cookieBridge,
          forceRefresh: true,
        );
      }

      final serviceUrl = networkMode == NetworkMode.webVpn
          ? HbuAuthDomScripts.webVpnLoginCallbackUri.toString()
          : 'https://eportal.hbu.edu.cn/shiro-cas';
      final ticket = await _mintServiceTicket(tgt: tgt, serviceUrl: serviceUrl);
      if (ticket != null) {
        final serviceUri = Uri.parse(serviceUrl);
        final callbackUri = serviceUri.replace(
          queryParameters: <String, String>{
            ...serviceUri.queryParameters,
            'ticket': ticket,
          },
        );
        try {
          await dio.get<List<int>>(
            callbackUri.toString(),
            options: Options(
              responseType: ResponseType.bytes,
              followRedirects: true,
              maxRedirects: 6,
              extra: _publicDirectExtra,
              validateStatus: (status) => status != null && status < 400,
            ),
          );
          await dio.get<List<int>>(
            '${HbuUrpGateway.hbuJwxtBase}/login',
            options: Options(
              responseType: ResponseType.bytes,
              followRedirects: true,
              maxRedirects: 6,
              extra: _probeExtra,
              validateStatus: (status) => status != null && status < 400,
            ),
          );
        } on DioException catch (e) {
          if (_isNetworkOfflineError(e)) {
            return const SilentRenewResult(
              outcome: SilentRenewOutcome.offline,
              message: '网络连接超时，已进入离线查看模式',
            );
          }
        } on Exception {
          // 忽略并交由后续探活/Tier B 判断
        }

        final afterTicketProbe =
            await verifier.verifyAndRefresh(networkMode: networkMode);
        if (afterTicketProbe.outcome == SessionProbeOutcome.valid) {
          await cookieBridge.syncFromCookieJar(cookieJar: cookieJar);
          return _fromProbe(afterTicketProbe);
        }
        if (afterTicketProbe.outcome == SessionProbeOutcome.offline) {
          return SilentRenewResult(
            outcome: SilentRenewOutcome.offline,
            message: afterTicketProbe.message,
          );
        }
      }
    }

    return const SilentRenewResult(
      outcome: SilentRenewOutcome.requiresInteractiveAuth,
    );
  }

  Future<String?> _findCasTgc() async {
    final casOrigins = <Uri>[
      Uri.parse('https://cas.hbu.edu.cn/lyuapServer/'),
      Uri.parse('https://cas.hbu.edu.cn/'),
    ];
    for (final origin in casOrigins) {
      final cookies = await cookieJar.loadForRequest(origin);
      for (final c in cookies) {
        if (c.name == 'CASTGC' && c.value.trim().isNotEmpty) {
          return c.value.trim();
        }
      }
    }
    return null;
  }

  Future<String?> _mintServiceTicket({
    required String tgt,
    required String serviceUrl,
  }) async {
    try {
      final resp = await dio.post<dynamic>(
        'https://cas.hbu.edu.cn/lyuapServer/v1/tickets/${Uri.encodeComponent(tgt)}',
        data: <String, String>{
          'service': serviceUrl,
          'loginToken': 'loginToken',
        },
        options: Options(
          contentType: Headers.formUrlEncodedContentType,
          responseType: ResponseType.plain,
          headers: const <String, dynamic>{
            'loginToken': 'loginToken',
          },
          extra: _publicDirectExtra,
          validateStatus: (status) => status != null && status < 500,
        ),
      );
      if (resp.statusCode != 200) return null;
      final body = _extractPlainText(resp.data).trim();
      if (body.isEmpty ||
          body.startsWith('{') ||
          body.startsWith('<') ||
          body.startsWith('NOREGISTER') ||
          body.startsWith('NOAUTHORIZATION')) {
        return null;
      }
      final ticket = body.split(';').first.trim();
      if (ticket.startsWith('ST-') && !ticket.contains(RegExp(r'\s'))) {
        return ticket;
      }
      return null;
    } on Exception {
      return null;
    }
  }

  Future<bool> _hasAnyCredentialCookie() async {
    final origins = <Uri>[
      Uri.parse('https://v.hbu.cn/'),
      Uri.parse('https://cas.hbu.edu.cn/'),
      Uri.parse('https://cas.hbu.edu.cn/lyuapServer/'),
      Uri.parse('https://eportal.hbu.edu.cn/'),
      Uri.parse('https://zhjw.hbu.cn/'),
      Uri.parse('http://zhjw.hbu.cn/'),
    ];
    for (final origin in origins) {
      final cookies = await cookieJar.loadForRequest(origin);
      if (cookies.isNotEmpty) return true;
    }
    return false;
  }

  static SilentRenewResult _fromProbe(SessionProbeResult probe) {
    return SilentRenewResult(
      outcome: SilentRenewOutcome.renewed,
      displayName: probe.displayName,
      studentId: probe.studentId,
      currentWeek: probe.currentWeek,
      message: probe.message,
    );
  }

  static String _extractPlainText(dynamic data) {
    if (data is String) return data;
    if (data is List<int>) return utf8.decode(data, allowMalformed: true);
    return data?.toString() ?? '';
  }

  static bool _isNetworkOfflineError(DioException e) {
    return e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.connectionError ||
        e.error is SocketException;
  }
}

/// 静默续期服务 Provider。
final silentSessionRefresherProvider = Provider<SilentSessionRefresher>((ref) {
  final verifier = ref.watch(sessionVerifierProvider);
  if (verifier is! DioSessionVerifier) {
    return const NoopSilentSessionRefresher();
  }
  final dio = ref.read(dioClientProvider);
  final cookieJar = ref.read(cookieJarProvider);
  final cookieBridge = ref.read(webViewCookieBridgeProvider);
  return HbuSilentSessionRefresher(
    dio: dio,
    cookieJar: cookieJar,
    cookieBridge: cookieBridge,
    verifier: verifier,
    headlessRunner: AndroidHeadlessSsoRunner(
      dio: dio,
      cookieJar: cookieJar,
      cookieBridge: cookieBridge,
      hostNotifier: ref.read(offstageSsoHostProvider.notifier),
    ),
  );
});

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

/// 后台静默续期失败的精细诊断原因（便于在 UI 层透明展示及真机排障）。
enum SilentRenewFailureReason {
  /// 本地 CookieJar 与 WebView 均未找到有效的公网 CASTGC
  castgcMissing,

  /// CAS 服务端拒绝了当前 CASTGC（票据已过期或失效）
  castgcExpiredOnServer,

  /// CAS 服务端触发风控（TWOVERIFY / 异地登录），强制要求短信或微信二次验证
  serverDemandedTwoVerify,

  /// WebVPN 网关因网络 IP 变化（logoutByIpChange）或他处登录（logoutByOther）失效
  webVpnIpChanged,

  /// WebVPN 网关已通，但 URP 教务系统 CAS 换票或探活未完成
  urpCasFailed,
}

/// 签发单个 CAS Service Ticket（`ST-...`）的状态分类。
enum CasTicketMintStatus {
  /// 签发成功
  success,

  /// CAS 返回 `TWOVERIFY`（异地/不常用 IP 二次验证风控）
  twoVerifyRequired,

  /// `CASTGC` 无效或已过期（HTTP != 200 或拒绝）
  invalidOrExpired,

  /// 网络离线/超时
  networkOffline,

  /// 其他服务错误或未授权
  error,
}

/// 单次 `/v1/tickets/{CASTGC}` 签票结果。
class CasTicketMintResult {
  const CasTicketMintResult({
    required this.status,
    this.ticket,
    this.rawCode,
  });

  final CasTicketMintStatus status;
  final String? ticket;
  final String? rawCode;
}

/// 后台静默续期详情。
class SilentRenewResult {
  const SilentRenewResult({
    required this.outcome,
    this.displayName,
    this.studentId,
    this.currentWeek,
    this.message,
    this.failureReason,
    this.viaTier,
  });

  final SilentRenewOutcome outcome;
  final String? displayName;
  final String? studentId;
  final int? currentWeek;
  final String? message;
  final SilentRenewFailureReason? failureReason;
  final String? viaTier;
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

/// 可选诊断扩展接口，供 [AndroidHeadlessSsoRunner] 汇报精细阻断原因。
abstract interface class DiagnosticHeadlessSsoRunner {
  SilentRenewFailureReason? get lastFailureReason;
  String? get lastFailureMessage;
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
class AndroidHeadlessSsoRunner
    implements HeadlessSsoRunner, DiagnosticHeadlessSsoRunner {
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

  SilentRenewFailureReason? _lastFailureReason;
  String? _lastFailureMessage;

  @override
  SilentRenewFailureReason? get lastFailureReason => _lastFailureReason;

  @override
  String? get lastFailureMessage => _lastFailureMessage;

  @override
  Future<SilentRenewOutcome> run({
    required NetworkMode networkMode,
    required Duration timeout,
  }) async {
    _lastFailureReason = null;
    _lastFailureMessage = null;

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
    var portalHomeNavCount = 0;
    var portalClickCount = 0;
    var proxiedCasMintAttempts = 0;
    var sawCasInteractiveOnce = false;
    var finished = false;

    void finish(
      SilentRenewOutcome outcome, [
      SilentRenewFailureReason? reason,
    ]) {
      if (finished) return;
      finished = true;
      inspectTimer?.cancel();
      timeoutTimer?.cancel();
      casGraceTimer?.cancel();
      if (outcome == SilentRenewOutcome.requiresInteractiveAuth &&
          reason != null) {
        _lastFailureReason = reason;
        _lastFailureMessage = HbuSilentSessionRefresher.failureMessageFor(reason);
      }
      if (!completer.isCompleted) {
        completer.complete(outcome);
      }
    }

    Future<void> tryBridgeCasWithStoredTgc({
      required Uri effectiveUri,
      required AuthPageAnalysis analysis,
    }) async {
      final serviceParam = HbuAuthDomScripts.extractCasServiceParam(
        ordinaryUri: analysis.ordinaryUri,
        currentUri: effectiveUri,
      );
      if (serviceParam == null || proxiedCasMintAttempts > 0) {
        finish(
          SilentRenewOutcome.requiresInteractiveAuth,
          SilentRenewFailureReason.urpCasFailed,
        );
        return;
      }
      proxiedCasMintAttempts++;

      final tgt = await HbuSilentSessionRefresher.findCasTgcInJar(cookieJar);
      if (tgt == null || tgt.isEmpty) {
        finish(
          SilentRenewOutcome.requiresInteractiveAuth,
          SilentRenewFailureReason.castgcMissing,
        );
        return;
      }

      final mint = await HbuSilentSessionRefresher.mintServiceTicketDiagnostic(
        dio: dio,
        tgt: tgt,
        serviceUrl: serviceParam,
      );
      if (finished) return;

      switch (mint.status) {
        case CasTicketMintStatus.success:
          var nextUri = HbuSilentSessionRefresher.buildServiceCallbackUri(
            serviceParam,
            mint.ticket!,
          );
          nextUri = HbuAuthDomScripts.rewriteUrpForWebVpnIfNeeded(
                nextUri,
                isWebVpnMode: networkMode == NetworkMode.webVpn,
              ) ??
              nextUri;
          await controller.loadRequest(nextUri);
        case CasTicketMintStatus.twoVerifyRequired:
          finish(
            SilentRenewOutcome.requiresInteractiveAuth,
            SilentRenewFailureReason.serverDemandedTwoVerify,
          );
        case CasTicketMintStatus.invalidOrExpired:
          finish(
            SilentRenewOutcome.requiresInteractiveAuth,
            SilentRenewFailureReason.castgcExpiredOnServer,
          );
        case CasTicketMintStatus.networkOffline:
          finish(SilentRenewOutcome.offline);
        case CasTicketMintStatus.error:
          finish(
            SilentRenewOutcome.requiresInteractiveAuth,
            SilentRenewFailureReason.urpCasFailed,
          );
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
        final bodyText = domInfo['bodyText'] as String? ?? '';

        final analysis = HbuAuthClassifier.classify(
          currentUri: effectiveUri,
          pageTitle: domInfo['title'] as String? ?? '',
          bodyText: bodyText,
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
            if (HbuAuthDomScripts.hasWebVpnIpOrKickNotice(bodyText)) {
              finish(
                SilentRenewOutcome.requiresInteractiveAuth,
                SilentRenewFailureReason.webVpnIpChanged,
              );
              return;
            }
            if (webVpnClickCount == 0 &&
                domInfo['hasWebVpnCasButton'] == true) {
              webVpnClickCount++;
              await controller
                  .runJavaScript(HbuAuthDomScripts.clickWebVpnCasJs);
            } else if (webVpnClickCount > 0 &&
                domInfo['hasPasswordInput'] == true) {
              finish(
                SilentRenewOutcome.requiresInteractiveAuth,
                SilentRenewFailureReason.castgcExpiredOnServer,
              );
            }

          case AuthFlowStage.webVpnPortalHome:
            if (portalHomeNavCount >= 2) {
              finish(
                SilentRenewOutcome.requiresInteractiveAuth,
                SilentRenewFailureReason.urpCasFailed,
              );
              return;
            }
            portalHomeNavCount++;
            await cookieBridge.syncToCookieJar(
              cookieJar: cookieJar,
              activePageUri: effectiveUri,
            );
            await controller.loadRequest(
              HbuAuthDomScripts.buildWebVpnUrpHomeUri(),
            );

          case AuthFlowStage.eportal:
            if (portalClickCount >= 2) {
              finish(
                SilentRenewOutcome.requiresInteractiveAuth,
                SilentRenewFailureReason.urpCasFailed,
              );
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
            if (HbuAuthDomScripts.hasCasTwoVerifyNotice(bodyText)) {
              finish(
                SilentRenewOutcome.requiresInteractiveAuth,
                SilentRenewFailureReason.serverDemandedTwoVerify,
              );
              return;
            }
            // WebVPN 代理下的 CAS 无法读取公网 CASTGC：直接用后台 CASTGC 签票跳转
            if (analysis.isWebVpnProxied && proxiedCasMintAttempts == 0) {
              await tryBridgeCasWithStoredTgc(
                effectiveUri: effectiveUri,
                analysis: analysis,
              );
              return;
            }
            // 直连公网 CAS 时给予短暂窗口供 gohome.js 执行 autoLoginIn/CASTGC 免密跳转
            if (!sawCasInteractiveOnce) {
              sawCasInteractiveOnce = true;
              casGraceTimer?.cancel();
              casGraceTimer = Timer(const Duration(milliseconds: 1400), () async {
                if (finished) return;
                final latestUrl = await controller.currentUrl();
                if (latestUrl == null ||
                    latestUrl.contains('/lyuapServer/') ||
                    latestUrl.toLowerCase().contains('loginagain')) {
                  await tryBridgeCasWithStoredTgc(
                    effectiveUri: effectiveUri,
                    analysis: analysis,
                  );
                } else {
                  unawaited(inspect(latestUrl));
                }
              });
            } else if (domInfo['hasPasswordInput'] == true) {
              finish(
                SilentRenewOutcome.requiresInteractiveAuth,
                SilentRenewFailureReason.castgcExpiredOnServer,
              );
            }

          case AuthFlowStage.casMfaSms:
            finish(
              SilentRenewOutcome.requiresInteractiveAuth,
              SilentRenewFailureReason.serverDemandedTwoVerify,
            );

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
              finish(SilentRenewOutcome.offline);
            }
          },
        ),
      );

      hostNotifier.controller = controller;
      timeoutTimer = Timer(timeout, () {
        finish(
          SilentRenewOutcome.requiresInteractiveAuth,
          _lastFailureReason ?? SilentRenewFailureReason.urpCasFailed,
        );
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

/// URP 探测中捕捉到的重连阶段信号。
enum _ProbeRedirectStatus {
  foundCasService,
  twoVerifyRequired,
  webVpnIpChanged,
  webVpnGateRedirect,
  completedHttp200,
  networkOffline,
}

class _ProbeRedirectResult {
  const _ProbeRedirectResult({
    required this.status,
    this.casServiceUrl,
    this.lastUri,
  });

  final _ProbeRedirectStatus status;
  final String? casServiceUrl;
  final Uri? lastUri;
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

  static final RegExp _casHtmlRedirectRegex = RegExp(
    r'''(?:location\.href|location\.replace|window\.location|url|href)\s*[=:(]\s*['"]?([^'"\s<>]*lyuapServer/login[^'"\s<>]*service=[^'"\s<>]+)''',
    caseSensitive: false,
  );

  /// 将细粒度失败原因映射为对用户可理解的中文诊断说明。
  static String failureMessageFor(SilentRenewFailureReason reason) {
    switch (reason) {
      case SilentRenewFailureReason.castgcMissing:
        return '本地未保留有效 CAS 免登录票据（CASTGC），需要重新登录';
      case SilentRenewFailureReason.castgcExpiredOnServer:
        return 'CAS 免登录票据（CASTGC）已在服务端失效，需要重新登录';
      case SilentRenewFailureReason.serverDemandedTwoVerify:
        return '检测到当前网络变化触发学校安全风控（TWOVERIFY），请重登完成短信或微信二次验证';
      case SilentRenewFailureReason.webVpnIpChanged:
        return 'WebVPN 会话因网络 IP 变化或异地登录失效，需要重新登录';
      case SilentRenewFailureReason.urpCasFailed:
        return '教务系统自动换票续期未完成，请点击重登恢复会话';
    }
  }

  /// 从 [cookieJar] 查找公网 CAS `CASTGC`。
  static Future<String?> findCasTgcInJar(CookieJar cookieJar) async {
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

  /// 使用公网 `CASTGC` 向 CAS 申请一次性 Service Ticket，并完整解析 `TWOVERIFY` 等风控/失效状态。
  static Future<CasTicketMintResult> mintServiceTicketDiagnostic({
    required Dio dio,
    required String tgt,
    required String serviceUrl,
  }) async {
    var casService = serviceUrl;
    if (casService.contains('shiro-cas?loginService')) {
      casService = casService.substring(0, casService.indexOf('?'));
    }

    try {
      final resp = await dio.post<dynamic>(
        'https://cas.hbu.edu.cn/lyuapServer/v1/tickets/${Uri.encodeComponent(tgt)}',
        data: <String, String>{
          'service': casService,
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

      final body = _extractPlainText(resp.data).trim();
      if (resp.statusCode != 200) {
        if (HbuAuthDomScripts.hasCasTwoVerifyNotice(body)) {
          return const CasTicketMintResult(
            status: CasTicketMintStatus.twoVerifyRequired,
            rawCode: 'TWOVERIFY',
          );
        }
        return const CasTicketMintResult(
          status: CasTicketMintStatus.invalidOrExpired,
        );
      }

      if (body.isEmpty) {
        return const CasTicketMintResult(
          status: CasTicketMintStatus.invalidOrExpired,
        );
      }

      if (body.startsWith('{')) {
        try {
          final dynamic decoded = jsonDecode(body);
          if (decoded is Map<String, dynamic>) {
            final data = decoded['data'];
            final code = (data is Map<String, dynamic>
                    ? data['code']
                    : decoded['code'])
                ?.toString()
                .trim();
            if (code == 'TWOVERIFY' ||
                HbuAuthDomScripts.hasCasTwoVerifyNotice(body)) {
              return CasTicketMintResult(
                status: CasTicketMintStatus.twoVerifyRequired,
                rawCode: code ?? 'TWOVERIFY',
              );
            }
            if (code == 'NOREGISTER' || code == 'NOAUTHORIZATION') {
              return CasTicketMintResult(
                status: CasTicketMintStatus.error,
                rawCode: code,
              );
            }
            return CasTicketMintResult(
              status: CasTicketMintStatus.invalidOrExpired,
              rawCode: code,
            );
          }
        } on FormatException {
          // 继续走文本分支
        }
      }

      if (HbuAuthDomScripts.hasCasTwoVerifyNotice(body)) {
        return const CasTicketMintResult(
          status: CasTicketMintStatus.twoVerifyRequired,
          rawCode: 'TWOVERIFY',
        );
      }
      if (body.startsWith('<') ||
          body.startsWith('NOREGISTER') ||
          body.startsWith('NOAUTHORIZATION')) {
        return const CasTicketMintResult(
          status: CasTicketMintStatus.error,
        );
      }

      final ticket = body.split(';').first.trim();
      if (ticket.startsWith('ST-') && !ticket.contains(RegExp(r'\s'))) {
        return CasTicketMintResult(
          status: CasTicketMintStatus.success,
          ticket: ticket,
        );
      }
      return const CasTicketMintResult(
        status: CasTicketMintStatus.invalidOrExpired,
      );
    } on DioException catch (e) {
      if (_isNetworkOfflineError(e)) {
        return const CasTicketMintResult(
          status: CasTicketMintStatus.networkOffline,
        );
      }
      return const CasTicketMintResult(
        status: CasTicketMintStatus.error,
      );
    } on Exception {
      return const CasTicketMintResult(
        status: CasTicketMintStatus.error,
      );
    }
  }

  /// 按 `gohome.js` `getService1` 语义拼装回跳 URI（兼容 `shiro-cas?loginService=` 形态）。
  static Uri buildServiceCallbackUri(String originalServiceUrl, String ticket) {
    final loginServiceIdx = originalServiceUrl.indexOf('shiro-cas?loginService=');
    if (loginServiceIdx > 0) {
      final base = originalServiceUrl.substring(0, originalServiceUrl.indexOf('?'));
      final tail = originalServiceUrl.substring(loginServiceIdx + 23);
      final baseUri = Uri.parse(base);
      return baseUri.replace(
        queryParameters: <String, String>{
          ...baseUri.queryParameters,
          'ticket': ticket,
          'service': tail,
        },
      );
    }

    final serviceUri = Uri.parse(originalServiceUrl);
    return serviceUri.replace(
      queryParameters: <String, String>{
        ...serviceUri.queryParameters,
        'ticket': ticket,
      },
    );
  }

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
      await cookieBridge.syncToCookieJar(cookieJar: cookieJar);
    }
    if (!await _hasAnyCredentialCookie()) {
      return SilentRenewResult(
        outcome: SilentRenewOutcome.requiresInteractiveAuth,
        failureReason: SilentRenewFailureReason.castgcMissing,
        message: failureMessageFor(SilentRenewFailureReason.castgcMissing),
      );
    }

    // Tier A: 纯 Dio 尝试 URP 站内 SSO 重定向与双票（WebVPN + URP）CASTGC ST 换票
    final tierAResult = await _tryTierADioSso(networkMode);
    if (tierAResult.outcome != SilentRenewOutcome.requiresInteractiveAuth) {
      return tierAResult;
    }

    // 若学校服务端已明确返回需二次风控（TWOVERIFY）或网关 IP 强断线，不再空转 8s 后台 WebView
    if (tierAResult.failureReason ==
            SilentRenewFailureReason.serverDemandedTwoVerify ||
        tierAResult.failureReason == SilentRenewFailureReason.webVpnIpChanged) {
      return tierAResult;
    }

    // Tier B: 隐式后台 1x1 WebView（兼容 React/Vue SPA 及 WebView localStorage.autoLoginIn）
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
          return _fromProbe(probe, viaTier: 'TierB');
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

      SilentRenewFailureReason? runnerReason;
      if (runner is DiagnosticHeadlessSsoRunner) {
        runnerReason = (runner as DiagnosticHeadlessSsoRunner).lastFailureReason;
      }
      final reason = runnerReason ??
          tierAResult.failureReason ??
          SilentRenewFailureReason.urpCasFailed;
      return SilentRenewResult(
        outcome: SilentRenewOutcome.requiresInteractiveAuth,
        failureReason: reason,
        message: failureMessageFor(reason),
      );
    }

    return tierAResult;
  }

  Future<SilentRenewResult> _tryTierADioSso(NetworkMode networkMode) async {
    // A1: 直接探测 URP /login，若既有网关或站内 SSO 仍存活即可免换票恢复
    try {
      await _redeemTicketThroughRedirects(
        Uri.parse('${HbuUrpGateway.hbuJwxtBase}/login'),
      );
      final quickProbe =
          await verifier.verifyAndRefresh(networkMode: networkMode);
      if (quickProbe.outcome == SessionProbeOutcome.valid) {
        await cookieBridge.syncFromCookieJar(cookieJar: cookieJar);
        return _fromProbe(quickProbe, viaTier: 'TierA');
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
      // 继续尝试公网 CASTGC 双票直签
    }

    // A2: 确保 CookieJar 已同步最新的公网 CASTGC，开始双票续期
    var tgt = await findCasTgcInJar(cookieJar);
    if (tgt == null || tgt.isEmpty) {
      await cookieBridge.syncToCookieJar(cookieJar: cookieJar);
      tgt = await findCasTgcInJar(cookieJar);
    }
    if (tgt == null || tgt.isEmpty) {
      return SilentRenewResult(
        outcome: SilentRenewOutcome.requiresInteractiveAuth,
        failureReason: SilentRenewFailureReason.castgcMissing,
        message: failureMessageFor(SilentRenewFailureReason.castgcMissing),
      );
    }

    // Step 1: 签发并兑换第一张门票（ST-1），激活 WebVPN 网关或融合门户会话
    if (networkMode == NetworkMode.webVpn) {
      await ensureWebVpnPreWarmed(
        dio: dio,
        cookieJar: cookieJar,
        cookieBridge: cookieBridge,
        forceRefresh: true,
      );
      final st1 = await mintServiceTicketDiagnostic(
        dio: dio,
        tgt: tgt,
        serviceUrl: HbuAuthDomScripts.webVpnLoginCallbackUri.toString(),
      );
      final st1Blocked = _mapMintFailure(st1);
      if (st1Blocked != null) return st1Blocked;

      final vpnCallback = buildServiceCallbackUri(
        HbuAuthDomScripts.webVpnLoginCallbackUri.toString(),
        st1.ticket!,
      );
      final vpnRedeem = await _redeemTicketThroughRedirects(
        vpnCallback,
        publicDirect: true,
      );
      if (vpnRedeem.status == _ProbeRedirectStatus.networkOffline) {
        return const SilentRenewResult(
          outcome: SilentRenewOutcome.offline,
          message: '网络连接超时，已进入离线查看模式',
        );
      }
      if (vpnRedeem.status == _ProbeRedirectStatus.webVpnIpChanged) {
        return SilentRenewResult(
          outcome: SilentRenewOutcome.requiresInteractiveAuth,
          failureReason: SilentRenewFailureReason.webVpnIpChanged,
          message: failureMessageFor(SilentRenewFailureReason.webVpnIpChanged),
        );
      }
    } else {
      final stPortal = await mintServiceTicketDiagnostic(
        dio: dio,
        tgt: tgt,
        serviceUrl: 'https://eportal.hbu.edu.cn/shiro-cas',
      );
      final blocked = _mapMintFailure(stPortal);
      if (blocked != null) return blocked;

      await _redeemTicketThroughRedirects(
        buildServiceCallbackUri(
          'https://eportal.hbu.edu.cn/shiro-cas',
          stPortal.ticket!,
        ),
        publicDirect: true,
      );
    }

    // Step 2: 探测 URP 是否因 ST-1 就已通畅，或抓取 URP 跳转的 CAS ?service=... 签发 ST-2
    final urpTargets = <Uri>[
      Uri.parse('${HbuUrpGateway.hbuJwxtBase}/login'),
      Uri.parse('${HbuUrpGateway.hbuJwxtBase}/index'),
      Uri.parse('${HbuUrpGateway.hbuJwxtHttpBase}/login'),
    ];

    var sawTwoVerify = false;
    var sawExpiredTgt = false;
    var sawVpnIpChanged = false;

    for (var i = 0; i < urpTargets.length; i++) {
      final probe = await _probeUrpForCasService(startUri: urpTargets[i]);
      if (probe.status == _ProbeRedirectStatus.networkOffline) {
        return const SilentRenewResult(
          outcome: SilentRenewOutcome.offline,
          message: '网络连接超时，已进入离线查看模式',
        );
      }
      if (probe.status == _ProbeRedirectStatus.twoVerifyRequired) {
        sawTwoVerify = true;
        break;
      }
      if (probe.status == _ProbeRedirectStatus.webVpnIpChanged) {
        sawVpnIpChanged = true;
        break;
      }

      if (probe.status == _ProbeRedirectStatus.foundCasService &&
          probe.casServiceUrl != null) {
        final st2 = await mintServiceTicketDiagnostic(
          dio: dio,
          tgt: tgt,
          serviceUrl: probe.casServiceUrl!,
        );
        if (st2.status == CasTicketMintStatus.networkOffline) {
          return const SilentRenewResult(
            outcome: SilentRenewOutcome.offline,
            message: '网络连接超时，已进入离线查看模式',
          );
        }
        if (st2.status == CasTicketMintStatus.twoVerifyRequired) {
          sawTwoVerify = true;
          break;
        }
        if (st2.status == CasTicketMintStatus.invalidOrExpired) {
          sawExpiredTgt = true;
          break;
        }
        if (st2.status == CasTicketMintStatus.success && st2.ticket != null) {
          final urpCallback = buildServiceCallbackUri(
            probe.casServiceUrl!,
            st2.ticket!,
          );
          final redeem = await _redeemTicketThroughRedirects(urpCallback);
          if (redeem.status == _ProbeRedirectStatus.networkOffline) {
            return const SilentRenewResult(
              outcome: SilentRenewOutcome.offline,
              message: '网络连接超时，已进入离线查看模式',
            );
          }
          if (redeem.status == _ProbeRedirectStatus.twoVerifyRequired) {
            sawTwoVerify = true;
            break;
          }
          if (redeem.status == _ProbeRedirectStatus.webVpnIpChanged) {
            sawVpnIpChanged = true;
            break;
          }
        }
      }

      final afterProbe =
          await verifier.verifyAndRefresh(networkMode: networkMode);
      if (afterProbe.outcome == SessionProbeOutcome.valid) {
        await cookieBridge.syncFromCookieJar(cookieJar: cookieJar);
        return _fromProbe(afterProbe, viaTier: 'TierA');
      }
      if (afterProbe.outcome == SessionProbeOutcome.offline) {
        return SilentRenewResult(
          outcome: SilentRenewOutcome.offline,
          message: afterProbe.message,
        );
      }

      // 首次访问 /login 已命中目标但未返回 302 时，继续尝试 /index 等备选入口或交由 Tier B
      if (i == 0 && probe.status == _ProbeRedirectStatus.foundCasService) {
        break;
      }
    }

    final failureReason = sawTwoVerify
        ? SilentRenewFailureReason.serverDemandedTwoVerify
        : sawVpnIpChanged
            ? SilentRenewFailureReason.webVpnIpChanged
            : sawExpiredTgt
                ? SilentRenewFailureReason.castgcExpiredOnServer
                : SilentRenewFailureReason.urpCasFailed;
    return SilentRenewResult(
      outcome: SilentRenewOutcome.requiresInteractiveAuth,
      failureReason: failureReason,
      message: failureMessageFor(failureReason),
    );
  }

  SilentRenewResult? _mapMintFailure(CasTicketMintResult mint) {
    switch (mint.status) {
      case CasTicketMintStatus.success:
        return null;
      case CasTicketMintStatus.networkOffline:
        return const SilentRenewResult(
          outcome: SilentRenewOutcome.offline,
          message: '网络连接超时，已进入离线查看模式',
        );
      case CasTicketMintStatus.twoVerifyRequired:
        return SilentRenewResult(
          outcome: SilentRenewOutcome.requiresInteractiveAuth,
          failureReason: SilentRenewFailureReason.serverDemandedTwoVerify,
          message: failureMessageFor(
            SilentRenewFailureReason.serverDemandedTwoVerify,
          ),
        );
      case CasTicketMintStatus.invalidOrExpired:
        return SilentRenewResult(
          outcome: SilentRenewOutcome.requiresInteractiveAuth,
          failureReason: SilentRenewFailureReason.castgcExpiredOnServer,
          message: failureMessageFor(
            SilentRenewFailureReason.castgcExpiredOnServer,
          ),
        );
      case CasTicketMintStatus.error:
        return SilentRenewResult(
          outcome: SilentRenewOutcome.requiresInteractiveAuth,
          failureReason: SilentRenewFailureReason.urpCasFailed,
          message: failureMessageFor(SilentRenewFailureReason.urpCasFailed),
        );
    }
  }

  /// 使用 `followRedirects: false` 逐跳探测 URP 登录重定向，精准抓取 CAS `service` 参数。
  Future<_ProbeRedirectResult> _probeUrpForCasService({
    required Uri startUri,
    int maxHops = 8,
  }) async {
    var currentUri = startUri;
    final visited = <String>{};

    for (var hop = 0; hop < maxHops; hop++) {
      final key = currentUri.toString();
      if (!visited.add(key)) break;

      final immediateService = _extractCasServiceFromUri(currentUri);
      if (immediateService != null) {
        return _ProbeRedirectResult(
          status: _ProbeRedirectStatus.foundCasService,
          casServiceUrl: immediateService,
          lastUri: currentUri,
        );
      }

      try {
        final resp = await dio.get<List<int>>(
          currentUri.toString(),
          options: Options(
            responseType: ResponseType.bytes,
            followRedirects: false,
            extra: _probeExtra,
            validateStatus: (status) => status != null && status < 400,
          ),
        );

        final effectiveBase = _effectiveHopBaseUri(currentUri, resp.realUri);
        if (effectiveBase.host.toLowerCase() == WebVpnUrlRewriter.hbuWebVpnHost) {
          WebVpnUrlRewriter.registerFromWebVpnUri(effectiveBase);
        }

        final status = resp.statusCode ?? 200;
        if (status >= 300 && status < 400) {
          final location = resp.headers.value('location');
          if (location == null || location.trim().isEmpty) break;
          final nextUri = effectiveBase.resolve(location.trim());
          if (nextUri.host.toLowerCase() == WebVpnUrlRewriter.hbuWebVpnHost) {
            WebVpnUrlRewriter.registerFromWebVpnUri(nextUri);
          }

          final casService = _extractCasServiceFromUri(nextUri);
          if (casService != null) {
            return _ProbeRedirectResult(
              status: _ProbeRedirectStatus.foundCasService,
              casServiceUrl: casService,
              lastUri: nextUri,
            );
          }
          if (_isCasTwoVerifyUri(nextUri)) {
            return _ProbeRedirectResult(
              status: _ProbeRedirectStatus.twoVerifyRequired,
              lastUri: nextUri,
            );
          }
          currentUri = nextUri;
          continue;
        }

        final body = _extractPlainText(resp.data);
        if (HbuAuthDomScripts.hasWebVpnIpOrKickNotice(body)) {
          return _ProbeRedirectResult(
            status: _ProbeRedirectStatus.webVpnIpChanged,
            lastUri: effectiveBase,
          );
        }
        if (HbuAuthDomScripts.hasCasTwoVerifyNotice(body)) {
          return _ProbeRedirectResult(
            status: _ProbeRedirectStatus.twoVerifyRequired,
            lastUri: effectiveBase,
          );
        }
        final htmlService = _extractCasServiceFromHtml(body, effectiveBase);
        if (htmlService != null) {
          return _ProbeRedirectResult(
            status: _ProbeRedirectStatus.foundCasService,
            casServiceUrl: htmlService,
            lastUri: effectiveBase,
          );
        }
        if (body.contains('WEBVPN资源访问系统') &&
            effectiveBase.host.toLowerCase() ==
                WebVpnUrlRewriter.hbuWebVpnHost &&
            effectiveBase.path.contains('/login')) {
          return _ProbeRedirectResult(
            status: _ProbeRedirectStatus.webVpnGateRedirect,
            lastUri: effectiveBase,
          );
        }

        return _ProbeRedirectResult(
          status: _ProbeRedirectStatus.completedHttp200,
          lastUri: effectiveBase,
        );
      } on DioException catch (e) {
        if (_isNetworkOfflineError(e)) {
          return _ProbeRedirectResult(
            status: _ProbeRedirectStatus.networkOffline,
            lastUri: currentUri,
          );
        }
        return _ProbeRedirectResult(
          status: _ProbeRedirectStatus.completedHttp200,
          lastUri: currentUri,
        );
      } on Exception {
        return _ProbeRedirectResult(
          status: _ProbeRedirectStatus.completedHttp200,
          lastUri: currentUri,
        );
      }
    }

    return _ProbeRedirectResult(
      status: _ProbeRedirectStatus.completedHttp200,
      lastUri: currentUri,
    );
  }

  /// 手动跟跳兑换门票，保证每一次 302 都经由 [WebVpnInterceptor] 完成必要改写。
  Future<_ProbeRedirectResult> _redeemTicketThroughRedirects(
    Uri startUri, {
    bool publicDirect = false,
    int maxHops = 8,
  }) async {
    var currentUri = startUri;
    final visited = <String>{};

    for (var hop = 0; hop < maxHops; hop++) {
      final key = currentUri.toString();
      if (!visited.add(key)) break;

      final usePublic = publicDirect &&
          (currentUri.host.toLowerCase() == WebVpnUrlRewriter.hbuWebVpnHost ||
              currentUri.host.toLowerCase().contains('cas.hbu.edu.cn') ||
              currentUri.host.toLowerCase().contains('eportal.hbu.edu.cn'));

      try {
        final resp = await dio.get<List<int>>(
          currentUri.toString(),
          options: Options(
            responseType: ResponseType.bytes,
            followRedirects: false,
            extra: usePublic ? _publicDirectExtra : _probeExtra,
            validateStatus: (status) => status != null && status < 400,
          ),
        );

        final effectiveBase = _effectiveHopBaseUri(currentUri, resp.realUri);
        if (effectiveBase.host.toLowerCase() == WebVpnUrlRewriter.hbuWebVpnHost) {
          WebVpnUrlRewriter.registerFromWebVpnUri(effectiveBase);
        }

        final status = resp.statusCode ?? 200;
        if (status >= 300 && status < 400) {
          final location = resp.headers.value('location');
          if (location == null || location.trim().isEmpty) break;
          final nextUri = effectiveBase.resolve(location.trim());
          if (_isCasTwoVerifyUri(nextUri)) {
            return _ProbeRedirectResult(
              status: _ProbeRedirectStatus.twoVerifyRequired,
              lastUri: nextUri,
            );
          }
          currentUri = nextUri;
          continue;
        }

        final body = _extractPlainText(resp.data);
        if (HbuAuthDomScripts.hasWebVpnIpOrKickNotice(body)) {
          return _ProbeRedirectResult(
            status: _ProbeRedirectStatus.webVpnIpChanged,
            lastUri: effectiveBase,
          );
        }
        if (HbuAuthDomScripts.hasCasTwoVerifyNotice(body)) {
          return _ProbeRedirectResult(
            status: _ProbeRedirectStatus.twoVerifyRequired,
            lastUri: effectiveBase,
          );
        }
        return _ProbeRedirectResult(
          status: _ProbeRedirectStatus.completedHttp200,
          lastUri: effectiveBase,
        );
      } on DioException catch (e) {
        if (_isNetworkOfflineError(e)) {
          return _ProbeRedirectResult(
            status: _ProbeRedirectStatus.networkOffline,
            lastUri: currentUri,
          );
        }
        rethrow;
      }
    }

    return _ProbeRedirectResult(
      status: _ProbeRedirectStatus.completedHttp200,
      lastUri: currentUri,
    );
  }

  static Uri _effectiveHopBaseUri(Uri requestUri, Uri realUri) {
    if (realUri.hasScheme && realUri.host.isNotEmpty) {
      return realUri;
    }
    return requestUri;
  }

  static Uri _unwrapWebVpnIfNeeded(Uri uri) {
    if (uri.host.toLowerCase() == WebVpnUrlRewriter.hbuWebVpnHost &&
        WebVpnUrlRewriter.extractSegment(uri) != null) {
      try {
        return WebVpnUrlRewriter.hbu().toOrdinary(uri);
      } on FormatException {
        return uri;
      }
    }
    return uri;
  }

  static String? _extractCasServiceFromUri(Uri uri) {
    final ordinary = _unwrapWebVpnIfNeeded(uri);
    final host = ordinary.host.toLowerCase();
    final path = ordinary.path.toLowerCase();
    final isCas = host.contains('cas.hbu.edu.cn') ||
        host.contains('sso.hbu.cn') ||
        path.contains('/lyuapserver/');
    if (!isCas) return null;
    final service = ordinary.queryParameters['service'];
    if (service != null && service.trim().isNotEmpty) {
      return service.trim();
    }
    return null;
  }

  static bool _isCasTwoVerifyUri(Uri uri) {
    final ordinary = _unwrapWebVpnIfNeeded(uri);
    final host = ordinary.host.toLowerCase();
    final path = ordinary.path.toLowerCase();
    return (host.contains('cas.hbu.edu.cn') || host.contains('sso.hbu.cn')) &&
        path.contains('loginagain');
  }

  static String? _extractCasServiceFromHtml(String body, Uri baseUri) {
    final match = _casHtmlRedirectRegex.firstMatch(body);
    if (match == null) return null;
    final raw = match.group(1);
    if (raw == null || raw.isEmpty) return null;
    try {
      return _extractCasServiceFromUri(baseUri.resolve(raw));
    } on FormatException {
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

  static SilentRenewResult _fromProbe(
    SessionProbeResult probe, {
    String? viaTier,
  }) {
    return SilentRenewResult(
      outcome: SilentRenewOutcome.renewed,
      displayName: probe.displayName,
      studentId: probe.studentId,
      currentWeek: probe.currentWeek,
      message: probe.message,
      viaTier: viaTier,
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

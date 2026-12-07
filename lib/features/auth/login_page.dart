import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/core/network/cookie_jar_provider.dart';
import 'package:shiori/core/network/dio_client.dart';
import 'package:shiori/core/network/webview_cookie_bridge.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/session/silent_session_refresher.dart';
import 'package:shiori/features/auth/auth_flow_state.dart';
import 'package:shiori/features/auth/login_controller.dart';
import 'package:shiori/features/evaluation/evaluation_controller.dart';
import 'package:shiori/features/exam/exam_controller.dart';
import 'package:shiori/features/grades/grades_controller.dart';
import 'package:shiori/features/timetable/timetable_controller.dart';
import 'package:shiori/shared/widgets/frosted_app_bar.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 河北大学教务系统分段引导登录页面（方案 B）。
///
/// 支持两条自适应认证路径：
/// 1. 校外推荐（方案一）：经公网 CAS 直接为 WebVPN 签票，保留公网域名「3天免登录」与短信设备信任；
/// 2. 融合门户入口：`https://eportal.hbu.edu.cn/#/index56` → CAS → 门户点击「教务系统学生端」（拦截 `target="_blank"`）→ URP。
///
/// 在 CAS 阶段支持从 Android Keystore（`SecretStore`）安全自动填充学号与密码，
/// 抵达 URP 后通过原生 Cookie 通道无损提取并完成 `Dio` 真实探活校验。
class LoginPage extends ConsumerStatefulWidget {
  const LoginPage({super.key});

  @override
  ConsumerState<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends ConsumerState<LoginPage> {
  WebViewController? _controller;

  final TextEditingController _studentIdController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _isLoading = true;
  double _progress = 0;
  bool _obscurePassword = true;
  bool _showCredentialCard = true;

  String? _lastAutoFilledKey;
  String? _lastAutoCheckedCasKey;
  String? _lastAutoCheckedSmsKey;
  String? _lastAutoClickedPortalKey;
  String? _lastAutoClickedVpnKey;
  int _webVpnGateClickCount = 0;
  int _webVpnPortalNavCount = 0;
  final Set<String> _attemptedProxiedCasServices = <String>{};
  Timer? _spaInspectTimer;

  @override
  void initState() {
    super.initState();
    unawaited(_initWebView());
  }

  @override
  void dispose() {
    _spaInspectTimer?.cancel();
    _studentIdController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _initWebView() async {
    if (kIsWeb ||
        defaultTargetPlatform == TargetPlatform.windows ||
        defaultTargetPlatform == TargetPlatform.linux ||
        defaultTargetPlatform == TargetPlatform.macOS ||
        WebViewPlatform.instance == null) {
      return;
    }

    final cookieJar = ref.read(cookieJarProvider);
    final cookieBridge = ref.read(webViewCookieBridgeProvider);
    final initialLoginState = ref.read(loginControllerProvider);

    await cookieBridge.syncFromCookieJar(cookieJar: cookieJar);
    if (initialLoginState.entryMode == LoginEntryMode.webVpnCas) {
      await HbuSilentSessionRefresher.ensureWebVpnPreWarmed(
        dio: ref.read(dioClientProvider),
        cookieJar: cookieJar,
        cookieBridge: cookieBridge,
        forceRefresh: true,
      );
    }

    final initialUri = ref.read(loginControllerProvider).initialUri;
    final controller = WebViewController();
    await controller.setJavaScriptMode(JavaScriptMode.unrestricted);
    await controller.setUserAgent(kAppBrowserUserAgent);
    await controller.addJavaScriptChannel(
      'ShioriAuthChannel',
      onMessageReceived: (message) {
        _handleJsChannelMessage(message.message);
      },
    );
    await controller.setNavigationDelegate(
      NavigationDelegate(
        onProgress: (progress) {
          if (mounted) {
            setState(() {
              _progress = progress / 100.0;
            });
          }
        },
        onNavigationRequest: _handleNavigationRequest,
        onPageStarted: (url) {
          if (mounted) {
            setState(() {
              _isLoading = true;
            });
          }
        },
        onUrlChange: (change) {
          final url = change.url;
          if (url != null && url.isNotEmpty) {
            _scheduleInspect(url, delayMs: 250);
          }
        },
        onPageFinished: (url) async {
          if (mounted) {
            setState(() {
              _isLoading = false;
            });
          }
          await _inspectAndGuidePage(url);
        },
      ),
    );
    await controller.loadRequest(initialUri);

    if (mounted) {
      setState(() {
        _controller = controller;
      });
    }
  }

  NavigationDecision _handleNavigationRequest(NavigationRequest request) {
    final uri = Uri.tryParse(request.url);
    if (uri == null) return NavigationDecision.navigate;

    final isWebVpnMode =
        ref.read(sessionControllerProvider).networkMode == NetworkMode.webVpn ||
            ref.read(loginControllerProvider).entryMode ==
                LoginEntryMode.webVpnCas;

    // 融合门户中「教务系统学生端」的 href 为 http://zhjw.hbu.cn/login，
    // 校外 WebVPN 模式下直接改写为 WebVPN 加密入口，防止手机流量直连内网超时卡死。
    final rewritten = HbuAuthDomScripts.rewriteUrpForWebVpnIfNeeded(
      uri,
      isWebVpnMode: isWebVpnMode,
    );
    if (rewritten != null) {
      unawaited(_controller?.loadRequest(rewritten));
      return NavigationDecision.prevent;
    }

    return NavigationDecision.navigate;
  }

  void _scheduleInspect(String url, {int delayMs = 300}) {
    _spaInspectTimer?.cancel();
    _spaInspectTimer = Timer(Duration(milliseconds: delayMs), () {
      if (mounted) {
        unawaited(_inspectAndGuidePage(url));
      }
    });
  }

  void _handleJsChannelMessage(String rawMessage) {
    try {
      final dynamic decoded = jsonDecode(rawMessage);
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type'] as String? ?? '';
      if (type == 'credentials') {
        ref.read(loginControllerProvider.notifier).captureFormInput(
              studentId: decoded['userName'] as String?,
              password: decoded['password'] as String?,
            );
      } else if (type == 'url_change') {
        final href = decoded['href'] as String?;
        if (href != null && href.isNotEmpty) {
          _scheduleInspect(href);
        }
      }
    } on FormatException {
      // ignore malformed messages
    }
  }

  Future<void> _inspectAndGuidePage(String url) async {
    final controller = _controller;
    if (controller == null || !mounted) return;
    final loginState = ref.read(loginControllerProvider);
    if (loginState.isBusy || loginState.isCompleted) return;

    final uri = Uri.tryParse(url);
    if (uri == null) return;

    // 1. 注入拦截 target="_blank" / window.open / hashchange 与表单输入捕获钩子
    await _injectPageHooks(controller);

    // 2. 轻量 DOM 探针采集当前页特征
    var domInfo = const <String, dynamic>{};
    try {
      final result = await controller.runJavaScriptReturningResult(
        HbuAuthDomScripts.inspectDomJs,
      );
      domInfo = HbuAuthDomScripts.parseDomProbeResult(result);
    } on Exception {
      // 忽略页面跳转过程中的瞬态 JS 报错
    }

    if (!mounted) return;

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

    final notifier = ref.read(loginControllerProvider.notifier)
      ..applyAnalysis(analysis);

    // 3. 按阶段执行自动引导动作
    switch (analysis.stage) {
      case AuthFlowStage.casPrimary:
        final bridged = analysis.isWebVpnProxied &&
            await _maybeBridgeProxiedCas(controller, analysis, effectiveUri);
        if (bridged) return;
        await _ensureCasAutoLoginChecked(controller, effectiveHref);
        await _maybeAutofillCasForm(controller, effectiveHref);
      case AuthFlowStage.webVpnGate:
        await _maybeTriggerWebVpnCas(controller, effectiveHref);
      case AuthFlowStage.webVpnPortalHome:
        await _handleWebVpnPortalHome(controller, effectiveUri);
      case AuthFlowStage.eportal:
        await _maybeClickPortalUrp(controller, effectiveHref);
      case AuthFlowStage.casMfaSms:
        // 自动勾选常用设备/IP 信任复选框，其余验证码交互交由用户完成
        await _ensureSmsCommonDeviceChecked(controller, effectiveHref);
      case AuthFlowStage.urpReady:
        final ok = await notifier.finalizeLogin(activePageUri: effectiveUri);
        if (ok && mounted) {
          await _refreshAppDataAndClose();
        }
      case AuthFlowStage.initial:
      case AuthFlowStage.verifying:
      case AuthFlowStage.completed:
        break;
    }
  }

  Future<bool> _maybeBridgeProxiedCas(
    WebViewController controller,
    AuthPageAnalysis analysis,
    Uri effectiveUri,
  ) async {
    final serviceParam = HbuAuthDomScripts.extractCasServiceParam(
      ordinaryUri: analysis.ordinaryUri,
      currentUri: effectiveUri,
    );
    if (serviceParam == null ||
        serviceParam.isEmpty ||
        !_attemptedProxiedCasServices.add(serviceParam)) {
      return false;
    }

    final cookieJar = ref.read(cookieJarProvider);
    final cookieBridge = ref.read(webViewCookieBridgeProvider);
    var tgt = await HbuSilentSessionRefresher.findCasTgcInJar(cookieJar);
    if (tgt == null || tgt.isEmpty) {
      await cookieBridge.syncToCookieJar(
        cookieJar: cookieJar,
        activePageUri: effectiveUri,
      );
      tgt = await HbuSilentSessionRefresher.findCasTgcInJar(cookieJar);
    }
    if (tgt == null || tgt.isEmpty) return false;

    final mint = await HbuSilentSessionRefresher.mintServiceTicketDiagnostic(
      dio: ref.read(dioClientProvider),
      tgt: tgt,
      serviceUrl: serviceParam,
    );
    if (!mounted || mint.status != CasTicketMintStatus.success) {
      return false;
    }

    var callbackUri = HbuSilentSessionRefresher.buildServiceCallbackUri(
      serviceParam,
      mint.ticket!,
    );
    callbackUri = HbuAuthDomScripts.rewriteUrpForWebVpnIfNeeded(
          callbackUri,
          isWebVpnMode: true,
        ) ??
        callbackUri;
    await controller.loadRequest(callbackUri);
    return true;
  }

  Future<void> _handleWebVpnPortalHome(
    WebViewController controller,
    Uri effectiveUri,
  ) async {
    if (_webVpnPortalNavCount >= 2) return;
    _webVpnPortalNavCount++;

    final cookieJar = ref.read(cookieJarProvider);
    final cookieBridge = ref.read(webViewCookieBridgeProvider);
    await cookieBridge.syncToCookieJar(
      cookieJar: cookieJar,
      activePageUri: effectiveUri,
    );
    await cookieBridge.syncFromCookieJar(cookieJar: cookieJar);
    if (!mounted) return;
    await controller.loadRequest(HbuAuthDomScripts.buildWebVpnUrpHomeUri());
  }

  Future<void> _injectPageHooks(WebViewController controller) async {
    try {
      await controller.runJavaScript(
        r'''
        (function() {
          if (window.__shioriHooksInstalled) return;
          window.__shioriHooksInstalled = true;

          // 1. 拦截 window.open 与 target="_blank"，统一在当前 WebView 打开（修复融合门户点击无响应）
          window.open = function(url) {
            if (url) { window.location.href = url; }
            return window;
          };
          document.addEventListener('click', function(e) {
            var a = e.target && e.target.closest ? e.target.closest('a') : null;
            if (a && a.getAttribute('target') === '_blank') {
              a.removeAttribute('target');
            }
          }, true);

          // 2. 监听 SPA Hash 路由变化
          window.addEventListener('hashchange', function() {
            if (window.ShioriAuthChannel) {
              window.ShioriAuthChannel.postMessage(JSON.stringify({
                type: 'url_change',
                href: window.location.href
              }));
            }
          });

          // 3. 捕获用户手动输入的 CAS 账号密码（提交或失焦时同步至草稿）
          var captureCreds = function() {
            var u = document.querySelector('#userName, input[name="username"], #user_name');
            var p = document.querySelector('#password, input[type="password"]');
            if (u || p) {
              if (window.ShioriAuthChannel) {
                window.ShioriAuthChannel.postMessage(JSON.stringify({
                  type: 'credentials',
                  userName: u ? u.value : '',
                  password: p ? p.value : ''
                }));
              }
            }
          };
          document.addEventListener('input', function(e) {
            var id = (e.target && e.target.id) || '';
            if (id === 'userName' || id === 'password' || id === 'user_name') {
              captureCreds();
            }
          }, true);
          document.addEventListener('submit', captureCreds, true);
          document.addEventListener('click', function(e) {
            var btn = e.target && e.target.closest ? e.target.closest('button') : null;
            if (btn) captureCreds();
          }, true);

          // 4. 补全 HBU CAS 短信/二步验证回调后遗漏的 autoLoginIn 与 CASTGC 持久化标记
          if (window.location.hostname.indexOf('cas.hbu.edu.cn') !== -1 &&
              window.location.pathname.indexOf('logout') === -1) {
            var syncCasAutoLogin = function() {
              try {
                var match = document.cookie.match(/(?:^|;\s*)CASTGC=([^;]+)/);
                var tgt = match ? match[1] : '';
                if (!tgt) {
                  var rawTgc = localStorage.getItem('TGC');
                  if (rawTgc) {
                    var parsedTgc = JSON.parse(rawTgc);
                    if (parsedTgc && parsedTgc.tgt) tgt = parsedTgc.tgt;
                  }
                }
                if (!tgt) return;

                var needWrite = true;
                var existing = localStorage.getItem('autoLoginIn');
                if (existing) {
                  try {
                    var parsed = JSON.parse(existing);
                    if (parsed && parsed.tgt === tgt && parsed.expireTime > Date.now() + 86400000) {
                      needWrite = false;
                    }
                  } catch (_) {}
                }
                if (needWrite) {
                  localStorage.setItem('autoLoginIn', JSON.stringify({
                    expireTime: Date.now() + 259200000,
                    tgt: tgt
                  }));
                }
                if (window.__shioriCastgcPersisted !== tgt) {
                  window.__shioriCastgcPersisted = tgt;
                  document.cookie = 'CASTGC=' + tgt + '; path=/; max-age=259200; secure';
                }
              } catch (_) {}
            };
            window.addEventListener('pagehide', syncCasAutoLogin);
            window.addEventListener('beforeunload', syncCasAutoLogin);
            window.setInterval(syncCasAutoLogin, 250);
          }
        })();
        ''',
      );
    } on Exception {
      // ignore
    }
  }

  Future<void> _ensureCasAutoLoginChecked(
    WebViewController controller,
    String pageKey,
  ) async {
    if (_lastAutoCheckedCasKey == pageKey) return;
    _lastAutoCheckedCasKey = pageKey;
    try {
      await controller.runJavaScript(
        HbuAuthDomScripts.ensureCasAutoLoginCheckedJs,
      );
    } on Exception {
      // ignore
    }
  }

  Future<void> _ensureSmsCommonDeviceChecked(
    WebViewController controller,
    String pageKey,
  ) async {
    if (_lastAutoCheckedSmsKey == pageKey) return;
    _lastAutoCheckedSmsKey = pageKey;
    try {
      await controller.runJavaScript(
        HbuAuthDomScripts.ensureSmsCommonDeviceCheckedJs,
      );
    } on Exception {
      // ignore
    }
  }

  Future<void> _maybeAutofillCasForm(
    WebViewController controller,
    String pageKey,
  ) async {
    final state = ref.read(loginControllerProvider);
    if (state.studentId.trim().isEmpty && state.password.isEmpty) return;
    if (_lastAutoFilledKey == pageKey) return;
    _lastAutoFilledKey = pageKey;

    await _fillCasInputs(
      controller,
      studentId: state.studentId.trim(),
      password: state.password,
      checkRemember: state.rememberPassword,
    );
  }

  Future<void> _fillCasInputs(
    WebViewController controller, {
    required String studentId,
    required String password,
    required bool checkRemember,
  }) async {
    final userJson = jsonEncode(studentId);
    final pwdJson = jsonEncode(password);
    final remJson = checkRemember ? 'true' : 'false';

    try {
      await controller.runJavaScript(
        '''
        (function() {
          var setReactInput = function(el, val) {
            if (!el || !val) return;
            var proto = window.HTMLInputElement && window.HTMLInputElement.prototype;
            var desc = proto ? Object.getOwnPropertyDescriptor(proto, 'value') : null;
            if (desc && desc.set) {
              desc.set.call(el, val);
            } else {
              el.value = val;
            }
            el.dispatchEvent(new Event('input', { bubbles: true }));
            el.dispatchEvent(new Event('change', { bubbles: true }));
          };
          var u = document.querySelector('#userName, input[name="username"], #user_name');
          var p = document.querySelector('#password, input[type="password"]');
          if ($userJson && u && !u.value) setReactInput(u, $userJson);
          if ($pwdJson && p && !p.value) setReactInput(p, $pwdJson);
          if ($remJson) {
            var rem = document.querySelector('#rememberMe');
            if (rem && !rem.checked) rem.click();
          }
          var vpnRem = document.querySelector('input[name="remember_cookie"]');
          if (vpnRem && !vpnRem.checked) vpnRem.click();
        })();
        ''',
      );
      await controller.runJavaScript(
        HbuAuthDomScripts.ensureCasAutoLoginCheckedJs,
      );
    } on Exception {
      // ignore
    }
  }

  Future<void> _maybeTriggerWebVpnCas(
    WebViewController controller,
    String pageKey,
  ) async {
    if (_lastAutoClickedVpnKey == pageKey || _webVpnGateClickCount >= 1) {
      return;
    }
    _lastAutoClickedVpnKey = pageKey;
    _webVpnGateClickCount++;

    try {
      await controller.runJavaScript(HbuAuthDomScripts.clickWebVpnCasJs);
    } on Exception {
      // ignore
    }
  }

  Future<void> _maybeClickPortalUrp(
    WebViewController controller,
    String pageKey,
  ) async {
    if (_lastAutoClickedPortalKey == pageKey) return;

    try {
      final clicked = await controller.runJavaScriptReturningResult(
        HbuAuthDomScripts.clickPortalUrpJs,
      );
      if (clicked.toString().contains('clicked')) {
        _lastAutoClickedPortalKey = pageKey;
      } else {
        // React SPA 可能仍在异步请求 queryApp 接口，稍后再探测一次
        _scheduleInspect(pageKey, delayMs: 900);
      }
    } on Exception {
      // ignore
    }
  }

  Future<void> _refreshAppDataAndClose() async {
    try {
      await Future.wait([
        ref
            .read(timetableControllerProvider.notifier)
            .loadTimetable(forceRefresh: true),
        ref
            .read(gradesControllerProvider.notifier)
            .loadGrades(forceRefresh: true),
        ref.read(examControllerProvider.notifier).loadExams(forceRefresh: true),
        ref
            .read(evaluationControllerProvider.notifier)
            .loadEvaluations(forceRefresh: true),
      ]).timeout(const Duration(seconds: 4));
    } on Object catch (_) {
      // 不阻塞登录页关闭，首页仍可持续加载
    }

    if (!mounted) return;
    final session = ref.read(sessionControllerProvider);
    final name = session.username ?? '河大学子';
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('欢迎回来，$name！会话校验已通过'),
        backgroundColor: Theme.of(context).colorScheme.primary,
      ),
    );
    Navigator.of(context).pop();
  }

  Future<void> _switchEntryMode(LoginEntryMode mode) async {
    _lastAutoFilledKey = null;
    _lastAutoCheckedCasKey = null;
    _lastAutoCheckedSmsKey = null;
    _lastAutoClickedPortalKey = null;
    _lastAutoClickedVpnKey = null;
    _webVpnGateClickCount = 0;
    _webVpnPortalNavCount = 0;
    _attemptedProxiedCasServices.clear();
    ref.read(loginControllerProvider.notifier).setEntryMode(mode);
    if (mode == LoginEntryMode.webVpnCas) {
      await HbuSilentSessionRefresher.ensureWebVpnPreWarmed(
        dio: ref.read(dioClientProvider),
        cookieJar: ref.read(cookieJarProvider),
        cookieBridge: ref.read(webViewCookieBridgeProvider),
        forceRefresh: true,
      );
    }
    final target = ref.read(loginControllerProvider).initialUri;
    await _controller?.loadRequest(target);
  }

  Future<void> _resetWebViewCookies() async {
    _lastAutoFilledKey = null;
    _lastAutoCheckedCasKey = null;
    _lastAutoCheckedSmsKey = null;
    _lastAutoClickedPortalKey = null;
    _lastAutoClickedVpnKey = null;
    _webVpnGateClickCount = 0;
    _webVpnPortalNavCount = 0;
    _attemptedProxiedCasServices.clear();
    await ref.read(webViewCookieBridgeProvider).clearAllCookies();
    if (ref.read(loginControllerProvider).entryMode ==
        LoginEntryMode.webVpnCas) {
      await HbuSilentSessionRefresher.ensureWebVpnPreWarmed(
        dio: ref.read(dioClientProvider),
        cookieJar: ref.read(cookieJarProvider),
        cookieBridge: ref.read(webViewCookieBridgeProvider),
        forceRefresh: true,
      );
    }
    final target = ref.read(loginControllerProvider).initialUri;
    await _controller?.loadRequest(target);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已彻底清除浏览器缓存与 Cookie')),
      );
    }
  }

  Future<void> _handleManualVerifyTap() async {
    final controller = _controller;
    if (controller == null) return;
    final currentUrl = await controller.currentUrl();
    final uri = currentUrl != null ? Uri.tryParse(currentUrl) : null;

    final state = ref.read(loginControllerProvider);
    if (state.stage == AuthFlowStage.eportal) {
      _lastAutoClickedPortalKey = null;
      await _maybeClickPortalUrp(controller, currentUrl ?? 'eportal');
      return;
    }

    final ok = await ref
        .read(loginControllerProvider.notifier)
        .finalizeLogin(activePageUri: uri);
    if (ok && mounted) {
      await _refreshAppDataAndClose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final loginState = ref.watch(loginControllerProvider);
    final scheme = Theme.of(context).colorScheme;

    // 仅当文本控制器为空时从异步加载的安全存储同步一次预填值
    if (_studentIdController.text.isEmpty &&
        loginState.studentId.isNotEmpty) {
      _studentIdController.text = loginState.studentId;
    }
    if (_passwordController.text.isEmpty && loginState.password.isNotEmpty) {
      _passwordController.text = loginState.password;
    }

    return Scaffold(
      appBar: AppBar(
        flexibleSpace: frostedFlexibleSpace(context),
        title: const Text('教务系统登录'),
        actions: [
          IconButton(
            icon: Icon(
              _showCredentialCard
                  ? Icons.expand_less_rounded
                  : Icons.key_outlined,
            ),
            tooltip: _showCredentialCard ? '收起凭据预填栏' : '展开凭据预填栏',
            onPressed: () {
              setState(() {
                _showCredentialCard = !_showCredentialCard;
              });
            },
          ),
          PopupMenuButton<String>(
            tooltip: '入口与缓存选项',
            onSelected: (value) {
              if (value == 'entry_webvpn') {
                unawaited(_switchEntryMode(LoginEntryMode.webVpnCas));
              } else if (value == 'entry_eportal') {
                unawaited(_switchEntryMode(LoginEntryMode.eportal));
              } else if (value == 'refresh') {
                unawaited(_controller?.reload());
              } else if (value == 'clear_cookies') {
                unawaited(_resetWebViewCookies());
              }
            },
            itemBuilder: (context) => [
              CheckedPopupMenuItem<String>(
                value: 'entry_webvpn',
                checked: loginState.entryMode == LoginEntryMode.webVpnCas,
                child: const Text('校外公网 CAS -> WebVPN（推荐）'),
              ),
              CheckedPopupMenuItem<String>(
                value: 'entry_eportal',
                checked: loginState.entryMode == LoginEntryMode.eportal,
                child: const Text('从融合门户进入（校园网/备选）'),
              ),
              const PopupMenuDivider(),
              const PopupMenuItem<String>(
                value: 'refresh',
                child: Text('刷新当前页面'),
              ),
              const PopupMenuItem<String>(
                value: 'clear_cookies',
                child: Text('彻底清除浏览器 Cookie'),
              ),
            ],
          ),
        ],
        bottom: _isLoading
            ? PreferredSize(
                preferredSize: const Size.fromHeight(3),
                child: LinearProgressIndicator(
                  value: _progress > 0 ? _progress : null,
                ),
              )
            : null,
      ),
      floatingActionButton: _controller != null
          ? FloatingActionButton.extended(
              onPressed: loginState.isBusy ? null : _handleManualVerifyTap,
              icon: Icon(
                loginState.stage == AuthFlowStage.urpReady
                    ? Icons.check_circle_rounded
                    : (loginState.stage == AuthFlowStage.eportal
                        ? Icons.school_rounded
                        : Icons.verified_user_outlined),
              ),
              label: Text(
                loginState.stage == AuthFlowStage.eportal
                    ? '进入「教务系统学生端」'
                    : (loginState.stage == AuthFlowStage.urpReady
                        ? '立即校验并同步'
                        : '已到教务首页？立即校验'),
              ),
            )
          : null,
      body: _controller != null
          ? Column(
              children: [
                _StageProgressHeader(
                  stage: loginState.stage,
                  statusHint: loginState.statusHint,
                  errorMessage: loginState.errorMessage,
                ),
                if (_showCredentialCard &&
                    (loginState.stage == AuthFlowStage.initial ||
                        loginState.stage == AuthFlowStage.casPrimary ||
                        loginState.stage == AuthFlowStage.webVpnGate))
                  _CredentialAutofillCard(
                    studentIdController: _studentIdController,
                    passwordController: _passwordController,
                    obscurePassword: _obscurePassword,
                    rememberPassword: loginState.rememberPassword,
                    onToggleObscure: () {
                      setState(() {
                        _obscurePassword = !_obscurePassword;
                      });
                    },
                    onChangedStudentId: (v) {
                      ref
                          .read(loginControllerProvider.notifier)
                          .updateDraftCredentials(studentId: v);
                    },
                    onChangedPassword: (v) {
                      ref
                          .read(loginControllerProvider.notifier)
                          .updateDraftCredentials(password: v);
                    },
                    onChangedRemember: (v) {
                      ref
                          .read(loginControllerProvider.notifier)
                          .updateDraftCredentials(rememberPassword: v);
                    },
                    onTapAutofill: () {
                      final ctrl = _controller;
                      if (ctrl != null) {
                        unawaited(
                          _fillCasInputs(
                            ctrl,
                            studentId: _studentIdController.text.trim(),
                            password: _passwordController.text,
                            checkRemember: loginState.rememberPassword,
                          ),
                        );
                      }
                    },
                  ),
                Expanded(
                  child: Stack(
                    children: [
                      WebViewWidget(controller: _controller!),
                      if (loginState.isBusy)
                        ColoredBox(
                          color: Colors.black45,
                          child: Center(
                            child: Card(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                  vertical: 16,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const CircularProgressIndicator(),
                                    const SizedBox(width: 16),
                                    Text(loginState.statusHint),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            )
          : _buildFallbackView(scheme),
    );
  }

  Widget _buildFallbackView(ColorScheme scheme) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.devices_other,
              size: 64,
              color: scheme.primary,
            ),
            const SizedBox(height: 16),
            Text(
              '当前平台未启用原生 WebView',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              '河北大学 CAS 图形算术码与二次短信验证依赖 Android 原生 WebView 承载。请在 Android 真机或模拟器上运行登录流程。',
              textAlign: TextAlign.center,
              style: Theme.of(context)
                  .textTheme
                  .bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _StageProgressHeader extends StatelessWidget {
  const _StageProgressHeader({
    required this.stage,
    required this.statusHint,
    this.errorMessage,
  });

  final AuthFlowStage stage;
  final String statusHint;
  final String? errorMessage;

  int get _activeStep {
    switch (stage) {
      case AuthFlowStage.initial:
      case AuthFlowStage.casPrimary:
        return 0;
      case AuthFlowStage.eportal:
      case AuthFlowStage.webVpnGate:
      case AuthFlowStage.webVpnPortalHome:
        return 1;
      case AuthFlowStage.casMfaSms:
        return 2;
      case AuthFlowStage.urpReady:
      case AuthFlowStage.verifying:
      case AuthFlowStage.completed:
        return 3;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const labels = ['统一认证', '门户/网关', '安全验证', '教务同步'];
    final activeIdx = _activeStep;

    return Container(
      width: double.infinity,
      color: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              for (var i = 0; i < labels.length; i++) ...[
                Expanded(
                  child: Column(
                    children: [
                      Container(
                        height: 3,
                        decoration: BoxDecoration(
                          color: i <= activeIdx
                              ? scheme.primary
                              : scheme.outlineVariant,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: i == activeIdx
                              ? FontWeight.w600
                              : FontWeight.normal,
                          color: i <= activeIdx
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (i < labels.length - 1) const SizedBox(width: 6),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Icon(
                errorMessage != null
                    ? Icons.error_outline_rounded
                    : (stage == AuthFlowStage.casMfaSms
                        ? Icons.sms_outlined
                        : Icons.info_outline_rounded),
                size: 15,
                color: errorMessage != null ? scheme.error : scheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  errorMessage ?? statusHint,
                  style: TextStyle(
                    fontSize: 12,
                    color: errorMessage != null
                        ? scheme.error
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CredentialAutofillCard extends StatelessWidget {
  const _CredentialAutofillCard({
    required this.studentIdController,
    required this.passwordController,
    required this.obscurePassword,
    required this.rememberPassword,
    required this.onToggleObscure,
    required this.onChangedStudentId,
    required this.onChangedPassword,
    required this.onChangedRemember,
    required this.onTapAutofill,
  });

  final TextEditingController studentIdController;
  final TextEditingController passwordController;
  final bool obscurePassword;
  final bool rememberPassword;
  final VoidCallback onToggleObscure;
  final ValueChanged<String> onChangedStudentId;
  final ValueChanged<String> onChangedPassword;
  final ValueChanged<bool> onChangedRemember;
  final VoidCallback onTapAutofill;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(
          bottom: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: studentIdController,
                  onChanged: onChangedStudentId,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: '学号',
                    border: OutlineInputBorder(),
                    contentPadding:
                        EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextField(
                  controller: passwordController,
                  onChanged: onChangedPassword,
                  obscureText: obscurePassword,
                  decoration: InputDecoration(
                    isDense: true,
                    labelText: 'CAS 密码',
                    border: const OutlineInputBorder(),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    suffixIcon: IconButton(
                      iconSize: 18,
                      onPressed: onToggleObscure,
                      icon: Icon(
                        obscurePassword
                            ? Icons.visibility_outlined
                            : Icons.visibility_off_outlined,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          Row(
            children: [
              Checkbox(
                value: rememberPassword,
                visualDensity: VisualDensity.compact,
                onChanged: (v) => onChangedRemember(v ?? false),
              ),
              const Text(
                '加密记住学号密码（本地 Keystore）',
                style: TextStyle(fontSize: 12),
              ),
              const Spacer(),
              TextButton.icon(
                onPressed: onTapAutofill,
                icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                label: const Text('填入页面'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

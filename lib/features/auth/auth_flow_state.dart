import 'dart:convert';

import 'package:shiori/core/transport/webvpn_url.dart';

/// 河北大学认证流程阶段。
enum AuthFlowStage {
  /// 初始加载中
  initial,

  /// 首次 CAS 统一身份认证（账号密码 + 算术验证码）
  casPrimary,

  /// 融合门户（选择「教务系统学生端」）
  eportal,

  /// WebVPN 网关登录页（触发「CAS 登录业务系统」）
  webVpnGate,

  /// WebVPN 网关登录成功后的门户首页（`https://v.hbu.cn/`，需自动跳转进教务系统）
  webVpnPortalHome,

  /// 二次 CAS / 手机短信验证码 MFA
  casMfaSms,

  /// 已到达 URP 教务系统页面
  urpReady,

  /// 正在桥接 Cookie 与原生 Dio 探活校验
  verifying,

  /// 认证已完成
  completed,
}

/// 校外 / 校内登录入口偏好。
enum LoginEntryMode {
  /// 校外推荐：经公网 CAS 为 WebVPN 签票（保留公网域名下「3天免登录」与短信常用设备信任）
  webVpnCas,

  /// 从融合门户进入（`https://eportal.hbu.edu.cn/#/index56`，适合校园网直连或手动走门户）
  eportal,
}

/// 河北大学认证流程中复用的入口地址、URL 改写与 DOM 探针脚本。
///
/// 统一由交互式登录页（`LoginPage`）与后台隐式续期 WebView 复用，避免重复维护选择器。
class HbuAuthDomScripts {
  const HbuAuthDomScripts._();

  static final Uri webVpnLoginCallbackUri = Uri.parse(
    'https://v.hbu.cn/login?cas_login=true',
  );
  static final Uri webVpnGateUri = Uri.parse('https://v.hbu.cn/login');
  static final Uri eportalEntryUri = Uri.parse(
    'https://eportal.hbu.edu.cn/#/index56',
  );
  static final Uri urpDefaultHomeUri = Uri.parse('https://zhjw.hbu.cn/index');

  /// 方案一推荐入口：走公网 `cas.hbu.edu.cn` 直接为 WebVPN 签票。
  static Uri buildPublicCasForWebVpnUri() => Uri.parse(
    'https://cas.hbu.edu.cn/lyuapServer/login'
    '?service=${Uri.encodeComponent(webVpnLoginCallbackUri.toString())}',
  );

  /// 构造经 WebVPN 代理访问 URP 首页的目标地址。
  static Uri buildWebVpnUrpHomeUri() =>
      WebVpnUrlRewriter.hbu().toWebVpn(urpDefaultHomeUri);

  /// 提取页面 URI（含 WebVPN 解包后的源 URI）上的 CAS `service` 参数。
  static String? extractCasServiceParam({
    required Uri currentUri,
    Uri? ordinaryUri,
  }) {
    final direct = ordinaryUri?.queryParameters['service'];
    if (direct != null && direct.trim().isNotEmpty) {
      return direct.trim();
    }
    final fallback = currentUri.queryParameters['service'];
    if (fallback != null && fallback.trim().isNotEmpty) {
      return fallback.trim();
    }
    return null;
  }

  /// 检测页面正文是否包含 WebVPN 网关 IP 变更/互踢断线提示。
  static bool hasWebVpnIpOrKickNotice(String text) {
    return text.contains('您的账号IP发生变化') ||
        text.contains('IP发生变化') ||
        text.contains('logoutByIpChange') ||
        text.contains('您的账号已经在其他地点登录') ||
        text.contains('logoutByOther');
  }

  /// 检测页面或响应正文是否包含 CAS 二次风控（TWOVERIFY / 异地登录）特征。
  static bool hasCasTwoVerifyNotice(String text) {
    return text.contains('TWOVERIFY') ||
        text.contains('异地登录') ||
        text.contains('不常用的登录IP') ||
        text.contains('不常用登录IP');
  }

  /// 在 WebVPN 模式下，若页面跳转到内网 `zhjw.hbu.cn` / `jwxt.hbu.edu.cn`，改写为 WebVPN 代理 URL。
  static Uri? rewriteUrpForWebVpnIfNeeded(
    Uri uri, {
    required bool isWebVpnMode,
  }) {
    if (!isWebVpnMode) return null;
    final host = uri.host.toLowerCase();
    if (host == 'zhjw.hbu.cn' || host == 'jwxt.hbu.edu.cn') {
      return WebVpnUrlRewriter.hbu().toWebVpn(uri);
    }
    return null;
  }

  /// 轻量 DOM 探针 JS，提取标题、文本摘要及关键表单/按钮状态。
  static const String inspectDomJs = '''
    (function() {
      var title = document.title || '';
      var body = document.body ? (document.body.innerText || '') : '';
      var userInfo = document.querySelector('.user-info');
      if (userInfo && userInfo.textContent) {
        body = body + '\n' + userInfo.textContent;
      }
      var userInput = document.querySelector('#userName, input[name="username"], #user_name');
      var pwdInput = document.querySelector('#password, input[type="password"]');
      var smsInput = document.querySelector('#smsCode, input[name="smsCode"]');
      var isVisible = function(el) {
        if (!el) return false;
        var s = window.getComputedStyle(el);
        return s.display !== 'none' && s.visibility !== 'hidden' && el.offsetParent !== null;
      };
      var portalItem = document.querySelector('a.index_appItem__1NL8x');
      var casBtn = document.querySelector('#cas-login');
      return JSON.stringify({
        href: window.location.href || '',
        title: title,
        bodyText: body.slice(0, 4000),
        hasPasswordInput: isVisible(pwdInput),
        hasVisibleSmsInput: isVisible(smsInput),
        hasPortalAppItem: !!portalItem,
        hasWebVpnCasButton: !!casBtn,
        hasUserInput: isVisible(userInput)
      });
    })()
  ''';

  /// 安全解析 `runJavaScriptReturningResult` 返回的 DOM 探针 JSON。
  static Map<String, dynamic> parseDomProbeResult(Object? raw) {
    if (raw == null) return const <String, dynamic>{};
    try {
      var clean = raw.toString();
      if (clean.startsWith('"') && clean.endsWith('"')) {
        final inner = jsonDecode(clean);
        if (inner is String) clean = inner;
      }
      final dynamic decoded = jsonDecode(clean);
      if (decoded is Map<String, dynamic>) {
        return decoded;
      }
    } on FormatException {
      // 忽略页面跳转过程中的瞬态 JS 返回格式异常
    }
    return const <String, dynamic>{};
  }

  /// 点击融合门户中的「教务系统学生端」。
  static const String clickPortalUrpJs = '''
    (function() {
      var items = document.querySelectorAll('a.index_appItem__1NL8x, a');
      for (var i = 0; i < items.length; i++) {
        var el = items[i];
        var text = (el.innerText || el.textContent || '').trim();
        var href = el.getAttribute('href') || '';
        if (text.indexOf('教务系统学生端') !== -1 || href.indexOf('zhjw.hbu.cn') !== -1) {
          el.removeAttribute('target');
          el.click();
          return 'clicked';
        }
      }
      return 'not_found';
    })()
  ''';

  /// 触发 WebVPN 网关页的 CAS 登录并默认勾选「下次自动登录」。
  static const String clickWebVpnCasJs = '''
    (function() {
      var vpnRem = document.querySelector('input[name="remember_cookie"]');
      if (vpnRem && !vpnRem.checked) vpnRem.click();
      var casBtn = document.querySelector('#cas-login');
      if (casBtn) {
        casBtn.click();
        return 'clicked';
      }
      return 'not_found';
    })()
  ''';

  /// 在 CAS 首次登录页自动勾选「3天免登录」（Ant Design autoLogin 复选框）。
  static const String ensureCasAutoLoginCheckedJs = '''
    (function() {
      var labels = document.querySelectorAll('label.ant-checkbox-wrapper, label');
      for (var i = 0; i < labels.length; i++) {
        var text = (labels[i].innerText || labels[i].textContent || '').trim();
        if (text.indexOf('3天免登录') !== -1 || text.indexOf('免登录') !== -1) {
          var cb = labels[i].querySelector('input[type="checkbox"]');
          if (cb && !cb.checked) {
            cb.click();
          }
          break;
        }
      }
    })()
  ''';

  /// 在 CAS 二次短信验证页自动勾选常用设备/IP 信任（`#isCommonIP` 等）。
  static const String ensureSmsCommonDeviceCheckedJs = '''
    (function() {
      var directCb = document.querySelector('#isCommonIP, input[name="isCommonIP"]');
      if (directCb && !directCb.checked) {
        directCb.click();
        return 'checked_direct';
      }
      var cbs = document.querySelectorAll('input[type="checkbox"]');
      for (var i = 0; i < cbs.length; i++) {
        var cb = cbs[i];
        var wrapper = cb.closest ? cb.closest('label') : cb.parentElement;
        var text = wrapper ? (wrapper.innerText || wrapper.textContent || '') : '';
        if (text.indexOf('常用') !== -1 || text.indexOf('信任') !== -1 || text.indexOf('免验证') !== -1) {
          if (!cb.checked) cb.click();
          return 'checked_label';
        }
      }
      return 'none';
    })()
  ''';
}

/// 单次页面 URL + DOM 探针分析结果。
class AuthPageAnalysis {
  const AuthPageAnalysis({
    required this.stage,
    required this.isWebVpnProxied,
    this.ordinaryUri,
    this.studentId,
    this.displayName,
    this.capturedHost,
    this.capturedScheme,
    this.capturedSegment,
  });

  final AuthFlowStage stage;
  final bool isWebVpnProxied;
  final Uri? ordinaryUri;
  final String? studentId;
  final String? displayName;
  final String? capturedHost;
  final String? capturedScheme;
  final String? capturedSegment;
}

/// 河北大学复杂登录链路分类器（纯 Dart 实现，可完整单测）。
class HbuAuthClassifier {
  const HbuAuthClassifier._();

  static final RegExp _urpWelcomeRegex = RegExp(
    r'欢迎您[，,:：\s]*([^\s\n\r<,，!！]+)',
  );
  static final RegExp _portalStudentIdRegex = RegExp(r'学号[：:\s]*(\d{6,16})');
  static final RegExp _portalNameRegex = RegExp(r'姓名[：:\s]*([^\s\n\r<,，!！]+)');
  static final RegExp _portalGreetingRegex = RegExp(
    r'(?:早上好|上午好|中午好|下午好|晚上好)[，,\s]*([^\s\n\r<,，!！]+)',
  );

  /// 根据当前页面 URL 与轻量 DOM 特征判定所在登录阶段。
  static AuthPageAnalysis classify({
    required Uri currentUri,
    String pageTitle = '',
    String bodyText = '',
    bool hasPasswordInput = false,
    bool hasVisibleSmsInput = false,
    bool hasPortalAppItem = false,
    bool hasWebVpnCasButton = false,
  }) {
    final host = currentUri.host.toLowerCase();
    final path = currentUri.path.toLowerCase();

    Uri? ordinaryUri;
    var isWebVpnProxied = false;
    String? capturedHost;
    String? capturedScheme;
    String? capturedSegment;

    if (host == WebVpnUrlRewriter.hbuWebVpnHost) {
      final seg = WebVpnUrlRewriter.extractSegment(currentUri);
      if (seg != null) {
        isWebVpnProxied = true;
        capturedSegment = seg;
        try {
          ordinaryUri = WebVpnUrlRewriter.hbu().toOrdinary(currentUri);
          capturedHost = ordinaryUri.host.toLowerCase();
          capturedScheme = ordinaryUri.scheme.toLowerCase();
        } on FormatException {
          ordinaryUri = null;
        }
      }
    }

    final effectiveUri = ordinaryUri ?? currentUri;
    final effectiveHost = effectiveUri.host.toLowerCase();
    final effectivePath = effectiveUri.path.toLowerCase();

    // 1. WebVPN 非代理网关页（https://v.hbu.cn/login vs 已登录门户首页 https://v.hbu.cn/）
    if (host == WebVpnUrlRewriter.hbuWebVpnHost && !isWebVpnProxied) {
      final isLoginGatePath =
          path == '/login' ||
          path.startsWith('/login/') ||
          path.startsWith('/users/sign_in');
      final hasLoginControls =
          hasWebVpnCasButton ||
          hasPasswordInput ||
          bodyText.contains('CAS统一认证') ||
          bodyText.contains('CAS登录业务系统');
      final hasGateNotice =
          bodyText.contains('WEBVPN资源访问系统') ||
          HbuAuthDomScripts.hasWebVpnIpOrKickNotice(bodyText);

      if (isLoginGatePath || hasLoginControls || hasGateNotice) {
        return AuthPageAnalysis(
          stage: AuthFlowStage.webVpnGate,
          isWebVpnProxied: false,
          ordinaryUri: currentUri,
        );
      }

      // 已通过 WebVPN 网关验证、停留在门户首页（例如 https://v.hbu.cn/ 或 /portal）
      return AuthPageAnalysis(
        stage: AuthFlowStage.webVpnPortalHome,
        isWebVpnProxied: false,
        ordinaryUri: currentUri,
      );
    }

    // 2. CAS 统一认证页（直连 cas.hbu.edu.cn 或经 WebVPN 代理的 /lyuapServer/）
    if (effectiveHost.contains('cas.hbu.edu.cn') ||
        effectiveHost.contains('sso.hbu.cn') ||
        effectivePath.contains('/lyuapserver/') ||
        effectivePath.contains('loginagain')) {
      final isSmsMfa =
          (hasVisibleSmsInput && !hasPasswordInput) ||
          effectivePath.contains('loginagain') ||
          HbuAuthDomScripts.hasCasTwoVerifyNotice(bodyText) ||
          bodyText.contains('短信验证码') ||
          bodyText.contains('手机动态码') ||
          bodyText.contains('二次验证') ||
          bodyText.contains('二次认证') ||
          bodyText.contains('安全验证');

      return AuthPageAnalysis(
        stage: isSmsMfa ? AuthFlowStage.casMfaSms : AuthFlowStage.casPrimary,
        isWebVpnProxied: isWebVpnProxied,
        ordinaryUri: effectiveUri,
        capturedHost: capturedHost,
        capturedScheme: capturedScheme,
        capturedSegment: capturedSegment,
      );
    }

    // 3. 融合门户（eportal.hbu.edu.cn，含「我的课表」等卡片时绝不误判为 URP）
    if (effectiveHost.contains('eportal.hbu.edu.cn') ||
        hasPortalAppItem ||
        pageTitle.contains('融合门户') ||
        bodyText.contains('融合门户')) {
      final studentId = _portalStudentIdRegex.firstMatch(bodyText)?.group(1);
      final displayName =
          _portalNameRegex.firstMatch(bodyText)?.group(1) ??
          _portalGreetingRegex.firstMatch(bodyText)?.group(1);

      return AuthPageAnalysis(
        stage: AuthFlowStage.eportal,
        isWebVpnProxied: isWebVpnProxied,
        ordinaryUri: effectiveUri,
        studentId: studentId,
        displayName: displayName,
        capturedHost: capturedHost,
        capturedScheme: capturedScheme,
        capturedSegment: capturedSegment,
      );
    }

    // 4. URP 教务系统（zhjw.hbu.cn 或 jwxt.hbu.edu.cn 且已非登录页）
    final isUrpHost =
        effectiveHost.contains('zhjw.hbu.cn') ||
        effectiveHost.contains('jwxt.hbu.edu.cn');
    final isUrpLoginPath =
        effectivePath == '/login' ||
        effectivePath.endsWith('/login.jsp') ||
        effectivePath.endsWith('/loginaction.do');

    final looksLikeUrp =
        !bodyText.contains('统一身份认证') &&
        !bodyText.contains('WEBVPN资源访问系统') &&
        (pageTitle.contains('URP') ||
            bodyText.contains('URP高校教务管理系统') ||
            bodyText.contains('URP综合教务系统') ||
            bodyText.contains('主修/辅修方案管理') ||
            bodyText.contains('我的待办任务') ||
            bodyText.contains('已修读课程门数') ||
            bodyText.contains('欢迎您'));

    if (isUrpHost && !isUrpLoginPath && looksLikeUrp) {
      final displayName = _urpWelcomeRegex.firstMatch(bodyText)?.group(1);
      return AuthPageAnalysis(
        stage: AuthFlowStage.urpReady,
        isWebVpnProxied: isWebVpnProxied,
        ordinaryUri: effectiveUri,
        displayName: displayName,
        capturedHost: capturedHost,
        capturedScheme: capturedScheme,
        capturedSegment: capturedSegment,
      );
    }

    // 若 URP 域停留在 /login 但尚未进入系统，视为认证引导中
    if (isUrpHost && isUrpLoginPath) {
      return AuthPageAnalysis(
        stage: AuthFlowStage.casPrimary,
        isWebVpnProxied: isWebVpnProxied,
        ordinaryUri: effectiveUri,
        capturedHost: capturedHost,
        capturedScheme: capturedScheme,
        capturedSegment: capturedSegment,
      );
    }

    return AuthPageAnalysis(
      stage: AuthFlowStage.initial,
      isWebVpnProxied: isWebVpnProxied,
      ordinaryUri: effectiveUri,
    );
  }
}

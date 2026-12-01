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
  /// 校外推荐：直接通过 WebVPN CAS（`https://v.hbu.cn/login?cas_login=true`）合并两次认证
  webVpnCas,

  /// 从融合门户进入（`https://eportal.hbu.edu.cn/#/index56`，适合校园网直连或手动走门户）
  eportal,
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

  static final RegExp _urpWelcomeRegex =
      RegExp(r'欢迎您[，,:：\s]*([^\s\n\r<,，!！]+)');
  static final RegExp _portalStudentIdRegex =
      RegExp(r'学号[：:\s]*(\d{6,16})');
  static final RegExp _portalNameRegex =
      RegExp(r'姓名[：:\s]*([^\s\n\r<,，!！]+)');
  static final RegExp _portalGreetingRegex =
      RegExp(r'(?:早上好|上午好|中午好|下午好|晚上好)[，,\s]*([^\s\n\r<,，!！]+)');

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

    // 1. WebVPN 非代理网关页（https://v.hbu.cn/login 等）
    if (host == WebVpnUrlRewriter.hbuWebVpnHost && !isWebVpnProxied) {
      if (path.contains('/login') ||
          hasWebVpnCasButton ||
          bodyText.contains('WEBVPN资源访问系统') ||
          pageTitle.contains('WEBVPN')) {
        return AuthPageAnalysis(
          stage: AuthFlowStage.webVpnGate,
          isWebVpnProxied: false,
          ordinaryUri: currentUri,
        );
      }
      // WebVPN 登录成功后的导航首页，同样归为网关选择阶段
      return AuthPageAnalysis(
        stage: AuthFlowStage.webVpnGate,
        isWebVpnProxied: false,
        ordinaryUri: currentUri,
      );
    }

    // 2. CAS 统一认证页（直连 cas.hbu.edu.cn 或经 WebVPN 代理的 /lyuapServer/）
    if (effectiveHost.contains('cas.hbu.edu.cn') ||
        effectiveHost.contains('sso.hbu.cn') ||
        effectivePath.contains('/lyuapserver/')) {
      final isSmsMfa = (hasVisibleSmsInput && !hasPasswordInput) ||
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
      final displayName = _portalNameRegex.firstMatch(bodyText)?.group(1) ??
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
    final isUrpHost = effectiveHost.contains('zhjw.hbu.cn') ||
        effectiveHost.contains('jwxt.hbu.edu.cn');
    final isUrpLoginPath = effectivePath == '/login' ||
        effectivePath.endsWith('/login.jsp') ||
        effectivePath.endsWith('/loginaction.do');

    final looksLikeUrp = !bodyText.contains('统一身份认证') &&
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

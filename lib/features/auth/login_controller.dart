import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/core/network/cookie_jar_provider.dart';
import 'package:shiori/core/network/webview_cookie_bridge.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/core/transport/webvpn_url.dart';
import 'package:shiori/data/gateway/hbu_urp_gateway.dart';
import 'package:shiori/features/auth/auth_flow_state.dart';

/// 登录控制器状态。
class LoginState {
  const LoginState({
    this.stage = AuthFlowStage.initial,
    this.entryMode = LoginEntryMode.webVpnCas,
    this.studentId = '',
    this.password = '',
    this.rememberPassword = true,
    this.detectedDisplayName,
    this.statusHint = '正在加载统一身份认证页面...',
    this.errorMessage,
    this.isBusy = false,
    this.isCompleted = false,
  });

  final AuthFlowStage stage;
  final LoginEntryMode entryMode;
  final String studentId;
  final String password;
  final bool rememberPassword;
  final String? detectedDisplayName;
  final String statusHint;
  final String? errorMessage;
  final bool isBusy;
  final bool isCompleted;

  bool get hasAutofillCredentials =>
      studentId.trim().isNotEmpty && password.isNotEmpty;

  /// 当前入口 URL。
  Uri get initialUri {
    switch (entryMode) {
      case LoginEntryMode.webVpnCas:
        return HbuAuthDomScripts.buildPublicCasForWebVpnUri();
      case LoginEntryMode.eportal:
        return HbuAuthDomScripts.eportalEntryUri;
    }
  }

  LoginState copyWith({
    AuthFlowStage? stage,
    LoginEntryMode? entryMode,
    String? studentId,
    String? password,
    bool? rememberPassword,
    String? detectedDisplayName,
    String? statusHint,
    String? errorMessage,
    bool clearErrorMessage = false,
    bool? isBusy,
    bool? isCompleted,
  }) {
    return LoginState(
      stage: stage ?? this.stage,
      entryMode: entryMode ?? this.entryMode,
      studentId: studentId ?? this.studentId,
      password: password ?? this.password,
      rememberPassword: rememberPassword ?? this.rememberPassword,
      detectedDisplayName: detectedDisplayName ?? this.detectedDisplayName,
      statusHint: statusHint ?? this.statusHint,
      errorMessage:
          clearErrorMessage ? null : (errorMessage ?? this.errorMessage),
      isBusy: isBusy ?? this.isBusy,
      isCompleted: isCompleted ?? this.isCompleted,
    );
  }
}

/// 分段引导式登录控制器。
class LoginController extends Notifier<LoginState> {
  bool _disposed = false;
  bool _hasUserDraftEdits = false;

  @override
  LoginState build() {
    _disposed = false;
    _hasUserDraftEdits = false;
    ref.onDispose(() => _disposed = true);

    final networkMode = ref.read(sessionControllerProvider).networkMode;
    final defaultEntry = networkMode == NetworkMode.webVpn
        ? LoginEntryMode.webVpnCas
        : LoginEntryMode.eportal;

    unawaited(Future.microtask(_loadSavedCredentials));

    return LoginState(entryMode: defaultEntry);
  }

  Future<void> _loadSavedCredentials() async {
    final secretStore = ref.read(secretStoreProvider);
    final creds = await secretStore.readCredentials();
    if (_disposed) return;

    final fallbackUsername = creds.username ??
        ref.read(sessionControllerProvider).studentId ??
        '';
    final remember =
        creds.hasCredentials || await secretStore.isRememberPassword();
    if (_disposed) return;

    state = state.copyWith(
      studentId: state.studentId.isEmpty ? fallbackUsername : null,
      password: state.password.isEmpty ? (creds.password ?? '') : null,
      rememberPassword: _hasUserDraftEdits
          ? null
          : (creds.hasCredentials || remember),
    );
  }

  /// 更新当前待自动填充的学号与密码。
  void updateDraftCredentials({
    String? studentId,
    String? password,
    bool? rememberPassword,
  }) {
    _hasUserDraftEdits = true;
    state = state.copyWith(
      studentId: studentId,
      password: password,
      rememberPassword: rememberPassword,
      clearErrorMessage: true,
    );
  }

  /// 若从 WebView 表单捕获到了用户手动输入的学号/密码，及时同步至草稿。
  void captureFormInput({String? studentId, String? password}) {
    final cleanId = studentId?.trim();
    final hasId = cleanId != null && cleanId.isNotEmpty;
    final hasPwd = password != null && password.isNotEmpty;
    if (!hasId && !hasPwd) return;

    _hasUserDraftEdits = true;
    state = state.copyWith(
      studentId: hasId ? cleanId : null,
      password: hasPwd ? password : null,
    );
  }

  /// 切换登录入口（WebVPN 直通 CAS vs 融合门户）。
  void setEntryMode(LoginEntryMode mode) {
    state = state.copyWith(
      entryMode: mode,
      stage: AuthFlowStage.initial,
      clearErrorMessage: true,
      statusHint: mode == LoginEntryMode.webVpnCas
          ? '已切换至公网 CAS -> WebVPN 入口（保留独立设备信任）'
          : '已切换至河北大学融合门户入口',
    );
  }

  /// 更新页面分析阶段，同时持久记录真实捕获的 WebVPN 协议与密文段。
  void applyAnalysis(AuthPageAnalysis analysis) {
    if (analysis.capturedHost != null && analysis.capturedSegment != null) {
      WebVpnUrlRewriter.registerValidatedTarget(
        analysis.capturedHost!,
        segment: analysis.capturedSegment!,
        scheme: analysis.capturedScheme,
      );
    }

    final resolvedStudentId =
        (analysis.studentId != null && analysis.studentId!.isNotEmpty)
            ? analysis.studentId!
            : state.studentId;
    final resolvedDisplayName =
        (analysis.displayName != null && analysis.displayName!.isNotEmpty)
            ? analysis.displayName
            : state.detectedDisplayName;

    state = state.copyWith(
      stage: analysis.stage,
      studentId: resolvedStudentId,
      detectedDisplayName: resolvedDisplayName,
      statusHint: _hintForStage(analysis.stage),
      clearErrorMessage: true,
    );
  }

  String _hintForStage(AuthFlowStage stage) {
    switch (stage) {
      case AuthFlowStage.initial:
        return '正在加载认证页面...';
      case AuthFlowStage.casPrimary:
        return state.hasAutofillCredentials
            ? '已识别 CAS 认证页：已预填凭据并勾选「3天免登录」，完成算术验证码后登录'
            : '请完成统一身份认证（已自动勾选「3天免登录」）';
      case AuthFlowStage.eportal:
        return '已进入融合门户，正在自动定位「教务系统学生端」...';
      case AuthFlowStage.webVpnGate:
        return '已到达 WebVPN 网关，正在前往 CAS 统一认证...';
      case AuthFlowStage.webVpnPortalHome:
        return '已通过 WebVPN 网关认证，正在自动进入 URP 教务系统...';
      case AuthFlowStage.casMfaSms:
        return '需要手机短信验证码安全验证（已尝试自动勾选常用设备/IP 信任）';
      case AuthFlowStage.urpReady:
        return '已进入 URP 教务系统，准备校验会话并同步数据...';
      case AuthFlowStage.verifying:
        return '正在按域同步 Cookie 并校验教务会话可用性...';
      case AuthFlowStage.completed:
        return '登录成功，即将返回主界面';
    }
  }

  /// 执行完整 Cookie 桥接、凭据安全存储与原生 Dio 探活验证。
  Future<bool> finalizeLogin({Uri? activePageUri}) async {
    if (state.isBusy) return false;

    state = state.copyWith(
      isBusy: true,
      stage: AuthFlowStage.verifying,
      statusHint: '正在同步多域 Cookie 并校验 URP 会话...',
      clearErrorMessage: true,
    );

    try {
      // 1. 注册最终落地 URI 的权威协议与 WebVPN 段
      if (activePageUri != null &&
          activePageUri.host.toLowerCase() == WebVpnUrlRewriter.hbuWebVpnHost) {
        WebVpnUrlRewriter.registerFromWebVpnUri(activePageUri);
      }

      // 2. 自动校准网络模式（若实际落地在 v.hbu.cn 下则切为 webVpn，否则为 direct）
      final sessionNotifier = ref.read(sessionControllerProvider.notifier);
      final actualMode = (activePageUri != null &&
              activePageUri.host.toLowerCase() ==
                  WebVpnUrlRewriter.hbuWebVpnHost)
          ? NetworkMode.webVpn
          : NetworkMode.direct;
      await sessionNotifier.setNetworkMode(actualMode);

      // 3. 按域无损桥接 Cookie 至 PersistCookieJar，并 flush WebView 磁盘库
      final cookieJar = ref.read(cookieJarProvider);
      final cookieBridge = ref.read(webViewCookieBridgeProvider);
      final syncResult = await cookieBridge.syncToCookieJar(
        cookieJar: cookieJar,
        activePageUri: activePageUri,
      );

      // 4. 用原生 Dio 发起轻量 URP /index 探活，确保离开登录页后数据请求必定有效
      final verifier = ref.read(sessionVerifierProvider);
      final probe = await verifier.verifyAndRefresh(networkMode: actualMode);

      if (probe.outcome != SessionProbeOutcome.valid) {
        state = state.copyWith(
          isBusy: false,
          stage: AuthFlowStage.urpReady,
          errorMessage: probe.outcome == SessionProbeOutcome.offline
              ? '当前网络波动，请重试同步'
              : '教务会话尚未完成验证（Synced=${syncResult.totalSynced}），请确认已进入 URP 首页后再试',
          statusHint: '会话校验未通过，请确认已完整进入教务系统首页',
        );
        return false;
      }

      // 5. 安全保存/更新学号密码到 Android Keystore
      final secretStore = ref.read(secretStoreProvider);
      final resolvedStudentId = _resolveStudentId(
        probeStudentId: probe.studentId,
        cookieUser: syncResult.extractedUsername,
      );
      if (state.rememberPassword &&
          resolvedStudentId.isNotEmpty &&
          state.password.isNotEmpty) {
        await secretStore.saveCredentials(
          username: resolvedStudentId,
          password: state.password,
        );
      } else {
        if (resolvedStudentId.isNotEmpty) {
          await secretStore.saveUsernameOnly(resolvedStudentId);
        }
        if (!state.rememberPassword) {
          await secretStore.clearPasswordOnly();
        }
      }

      // 6. 清理旧网关缓存、延长 CAS 免登录票据在 WebView 磁盘的持久寿命并标记会话就绪
      HbuUrpGateway.clearProbedData();
      await cookieBridge.syncFromCookieJar(cookieJar: cookieJar);
      final resolvedDisplayName =
          probe.displayName ?? state.detectedDisplayName;

      await sessionNotifier.markAuthenticated(
        studentId: resolvedStudentId,
        displayName: resolvedDisplayName,
        networkMode: actualMode,
      );

      state = state.copyWith(
        isBusy: false,
        isCompleted: true,
        stage: AuthFlowStage.completed,
        detectedDisplayName: resolvedDisplayName,
        statusHint: '登录与会话校验完成',
      );
      return true;
    } on Exception catch (e) {
      state = state.copyWith(
        isBusy: false,
        stage: AuthFlowStage.urpReady,
        errorMessage: '会话校验失败: $e',
        statusHint: '会话同步异常，请点击按钮重试',
      );
      return false;
    }
  }

  String _resolveStudentId({
    String? probeStudentId,
    String? cookieUser,
  }) {
    if (state.studentId.trim().isNotEmpty) return state.studentId.trim();
    if (probeStudentId != null && probeStudentId.trim().isNotEmpty) {
      return probeStudentId.trim();
    }
    if (cookieUser != null && cookieUser.trim().isNotEmpty) {
      return cookieUser.trim();
    }
    return '';
  }
}

/// 登录控制器 Provider。
final NotifierProvider<LoginController, LoginState> loginControllerProvider =
    NotifierProvider.autoDispose<LoginController, LoginState>(
  LoginController.new,
);

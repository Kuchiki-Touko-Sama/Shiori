import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/calendar/semester_week.dart';
import 'package:shiori/core/network/cookie_jar_provider.dart';
import 'package:shiori/core/network/dio_client.dart';
import 'package:shiori/core/network/webview_cookie_bridge.dart';
import 'package:shiori/core/network/webvpn_interceptor.dart';
import 'package:shiori/core/session/silent_session_refresher.dart';
import 'package:shiori/core/storage/academic_cache.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/core/transport/webvpn_url.dart';
import 'package:shiori/data/gateway/hbu_urp_gateway.dart';

/// 认证状态。
enum AuthStatus {
  /// 启动检查与真实探活中
  checking,

  /// 未登录
  unauthenticated,

  /// 正在认证 / 正在同步 Cookie
  authenticating,

  /// 已登录（经原生 Dio 实测确认 URP 会话有效）
  authenticated,

  /// 网络不可达但保留了本地会话与缓存（离线可读）
  offlineCached,

  /// 会话已过期（需重新登录）
  expired,
}

/// 访问网络模式。
enum NetworkMode {
  /// 校外：通过 WebVPN（v.hbu.cn）访问
  webVpn,

  /// 校内：直连校园网教务系统
  direct,
}

/// URP 会话真实探活结果。
enum SessionProbeOutcome {
  /// 会话有效（且已提取最新页面用户信息）
  valid,

  /// 会话不存在或已失效（跳回登录/CAS）
  expired,

  /// 网络不可达或超时
  offline,
}

/// 会话探活详情。
class SessionProbeResult {
  const SessionProbeResult({
    required this.outcome,
    this.displayName,
    this.studentId,
    this.currentWeek,
    this.message,
  });

  final SessionProbeOutcome outcome;
  final String? displayName;
  final String? studentId;
  final int? currentWeek;
  final String? message;
}

/// 会话探活验证器接口（支持测试注入模拟）。
abstract interface class SessionVerifier {
  Future<SessionProbeResult> verifyAndRefresh({
    required NetworkMode networkMode,
  });
}

/// 基于真实 [Dio] 与 [WebVpnInterceptor] 的 URP `/index` 探活实现。
class DioSessionVerifier implements SessionVerifier {
  DioSessionVerifier({required this.ref});

  final Ref ref;

  static final RegExp _welcomePattern = RegExp(
    r'欢迎您[，,:：\s]*([^\s\n\r<,，!！]+)',
  );
  static final RegExp _scriptOrStylePattern = RegExp(
    r'<(script|style)\b[^>]*>[\s\S]*?</\1>',
    caseSensitive: false,
  );
  static final RegExp _htmlTagPattern = RegExp('<[^>]*>');

  /// 从 URP 首页原始 HTML 中提取学生姓名（兼容 `<small>欢迎您，</small>\n姓名` 与 `&nbsp;` 等格式）。
  static String? extractDisplayName(String html) {
    final normalized = html
        .replaceAll(_scriptOrStylePattern, ' ')
        .replaceAll(_htmlTagPattern, ' ')
        .replaceAll(RegExp('&nbsp;', caseSensitive: false), ' ');
    final match = _welcomePattern.firstMatch(normalized)?.group(1)?.trim();
    if (match != null && match.isNotEmpty) {
      return match;
    }
    return null;
  }

  @override
  Future<SessionProbeResult> verifyAndRefresh({
    required NetworkMode networkMode,
  }) async {
    final dio = ref.read(dioClientProvider);
    final interceptor = WebVpnInterceptor(
      rewriter: WebVpnUrlRewriter.hbu(),
      isWebVpnMode: () => networkMode == NetworkMode.webVpn,
    );

    final candidateBases = networkMode == NetworkMode.webVpn
        ? const <String>['https://zhjw.hbu.cn', 'http://zhjw.hbu.cn']
        : const <String>['https://zhjw.hbu.cn', 'http://zhjw.hbu.cn'];

    var sawOfflineError = false;

    for (final base in candidateBases) {
      try {
        final response = await dio.get<List<int>>(
          '$base/index',
          options: Options(
            responseType: ResponseType.bytes,
            extra: const <String, dynamic>{
              WebVpnInterceptor.skipExpiredCallbackKey: true,
            },
            validateStatus: (status) => status != null && status < 400,
          ),
        );

        final bytes = response.data;
        final text = bytes == null || bytes.isEmpty ? '' : _decodeBytes(bytes);

        if (interceptor.isExpiredResponse(text, response.realUri)) {
          return const SessionProbeResult(outcome: SessionProbeOutcome.expired);
        }

        if (_looksLikeUrpHome(response.realUri, text)) {
          final name = extractDisplayName(text);
          final detectedWeek = SemesterWeekHelper.extractTeachingWeek(text);
          if (detectedWeek != null) {
            HbuUrpGateway.setDetectedCurrentWeek(detectedWeek);
          }
          return SessionProbeResult(
            outcome: SessionProbeOutcome.valid,
            displayName: name,
            currentWeek: detectedWeek,
          );
        }
      } on DioException catch (e) {
        if (_isNetworkOfflineError(e)) {
          sawOfflineError = true;
        }
      } on Exception {
        // 尝试下一个协议
      }
    }

    if (sawOfflineError) {
      return const SessionProbeResult(
        outcome: SessionProbeOutcome.offline,
        message: '网络连接超时，已进入离线查看模式',
      );
    }
    return const SessionProbeResult(outcome: SessionProbeOutcome.expired);
  }

  static bool _looksLikeUrpHome(Uri realUri, String text) {
    final lowerPath = realUri.path.toLowerCase();
    if (lowerPath.contains('/lyuapserver/') || lowerPath == '/login') {
      return false;
    }
    return text.contains('URP高校教务管理系统') ||
        text.contains('URP综合教务系统') ||
        text.contains('主修/辅修方案管理') ||
        text.contains('我的待办任务') ||
        text.contains('已修读课程门数') ||
        text.contains('欢迎您');
  }

  static bool _isNetworkOfflineError(DioException e) {
    return e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout ||
        e.type == DioExceptionType.connectionError ||
        e.error is SocketException;
  }

  static String _decodeBytes(List<int> bytes) {
    try {
      final text = utf8.decode(bytes);
      final lower = text.toLowerCase();
      if (lower.contains('charset=gb2312') || lower.contains('charset=gbk')) {
        return gbk.decode(bytes);
      }
      return text;
    } on FormatException {
      return gbk.decode(bytes);
    }
  }
}

/// 默认会话探活 Provider。
final sessionVerifierProvider = Provider<SessionVerifier>((ref) {
  return DioSessionVerifier(ref: ref);
});

/// 会话状态。
class SessionState {
  const SessionState({
    this.status = AuthStatus.checking,
    this.studentId,
    this.displayName,
    this.networkMode = NetworkMode.webVpn,
    this.lastLoginTime,
    this.lastVerifiedTime,
    this.errorMessage,
    this.lastRenewFailureReason,
    this.isSilentRenewing = false,
  });

  final AuthStatus status;

  /// 学号（例如 `20231806007`）
  final String? studentId;

  /// 学生姓名（例如 `赵睿哲`）
  final String? displayName;

  final NetworkMode networkMode;
  final DateTime? lastLoginTime;
  final DateTime? lastVerifiedTime;
  final String? errorMessage;
  final SilentRenewFailureReason? lastRenewFailureReason;

  /// 是否正在后台执行无感续期（不阻断页面与离线缓存浏览）
  final bool isSilentRenewing;

  bool get isAuthenticated => status == AuthStatus.authenticated;
  bool get isOfflineCached => status == AuthStatus.offlineCached;
  bool get isWebVpn => networkMode == NetworkMode.webVpn;

  /// 兼容展示名：优先姓名，其次学号。
  String? get username {
    if (displayName != null && displayName!.trim().isNotEmpty) {
      return displayName!.trim();
    }
    if (studentId != null && studentId!.trim().isNotEmpty) {
      return studentId!.trim();
    }
    return null;
  }

  SessionState copyWith({
    AuthStatus? status,
    String? studentId,
    bool clearStudentId = false,
    String? displayName,
    bool clearDisplayName = false,
    NetworkMode? networkMode,
    DateTime? lastLoginTime,
    bool clearLoginTime = false,
    DateTime? lastVerifiedTime,
    bool clearVerifiedTime = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    SilentRenewFailureReason? lastRenewFailureReason,
    bool clearRenewFailureReason = false,
    bool? isSilentRenewing,
  }) {
    return SessionState(
      status: status ?? this.status,
      studentId: clearStudentId ? null : (studentId ?? this.studentId),
      displayName: clearDisplayName ? null : (displayName ?? this.displayName),
      networkMode: networkMode ?? this.networkMode,
      lastLoginTime: clearLoginTime
          ? null
          : (lastLoginTime ?? this.lastLoginTime),
      lastVerifiedTime: clearVerifiedTime
          ? null
          : (lastVerifiedTime ?? this.lastVerifiedTime),
      errorMessage: clearErrorMessage
          ? null
          : (errorMessage ?? this.errorMessage),
      lastRenewFailureReason: clearRenewFailureReason
          ? null
          : (lastRenewFailureReason ?? this.lastRenewFailureReason),
      isSilentRenewing: isSilentRenewing ?? this.isSilentRenewing,
    );
  }
}

/// 会话控制器。
class SessionController extends Notifier<SessionState> {
  static const String _kKeyStudentId = 'session.student_id';
  static const String _kKeyDisplayName = 'session.display_name';
  static const String _kKeyLegacyUsername = 'session.username';
  static const String _kKeyNetworkMode = 'session.network_mode';
  static const String _kKeyHadSession = 'session.had_session';
  static const String _kKeyLegacyIsAuth = 'session.is_authenticated';
  static const String _kKeyLastLogin = 'session.last_login_iso';

  Completer<SilentRenewResult>? _silentRenewCompleter;

  @override
  SessionState build() {
    ref.onDispose(() {
      _silentRenewCompleter = null;
    });
    unawaited(Future.microtask(checkInitialSession));

    final prefs = ref.read(sharedPreferencesProvider);
    final modeStr = prefs.getString(_kKeyNetworkMode);
    final networkMode = modeStr == NetworkMode.direct.name
        ? NetworkMode.direct
        : NetworkMode.webVpn;
    final lastLoginRaw = prefs.getString(_kKeyLastLogin);
    return SessionState(
      studentId: prefs.getString(_kKeyStudentId),
      displayName:
          prefs.getString(_kKeyDisplayName) ??
          prefs.getString(_kKeyLegacyUsername),
      networkMode: networkMode,
      lastLoginTime: lastLoginRaw != null
          ? DateTime.tryParse(lastLoginRaw)
          : null,
    );
  }

  /// 检查本地 Cookie 并通过真实探活确认会话状态；若会话休眠则尝试一次静默续期。
  Future<void> checkInitialSession() async {
    if (!ref.mounted) return;
    final prefs = ref.read(sharedPreferencesProvider);
    final secretStore = ref.read(secretStoreProvider);

    final savedStudentId =
        prefs.getString(_kKeyStudentId) ?? await secretStore.readUsername();
    if (!ref.mounted) return;
    final savedDisplayName =
        prefs.getString(_kKeyDisplayName) ??
        prefs.getString(_kKeyLegacyUsername);
    final hadSession =
        (prefs.getBool(_kKeyHadSession) ?? false) ||
        (prefs.getBool(_kKeyLegacyIsAuth) ?? false);
    final lastLoginRaw = prefs.getString(_kKeyLastLogin);
    final lastLogin = lastLoginRaw != null
        ? DateTime.tryParse(lastLoginRaw)
        : null;

    final modeStr = prefs.getString(_kKeyNetworkMode);
    final networkMode = modeStr == NetworkMode.direct.name
        ? NetworkMode.direct
        : NetworkMode.webVpn;

    state = state.copyWith(
      status: AuthStatus.checking,
      studentId: savedStudentId,
      displayName: savedDisplayName,
      networkMode: networkMode,
      lastLoginTime: lastLogin,
      clearErrorMessage: true,
      clearRenewFailureReason: true,
    );

    final hasAnyCookie = await _hasCandidateCookies();
    if (!ref.mounted) return;
    if (!hasAnyCookie) {
      state = state.copyWith(
        status: hadSession ? AuthStatus.expired : AuthStatus.unauthenticated,
      );
      return;
    }

    final verifier = ref.read(sessionVerifierProvider);
    final probe = await verifier.verifyAndRefresh(networkMode: networkMode);
    if (!ref.mounted) return;

    switch (probe.outcome) {
      case SessionProbeOutcome.valid:
        await _applyValidProbeResult(
          prefs,
          probe,
          savedStudentId: savedStudentId,
          savedDisplayName: savedDisplayName,
          networkMode: networkMode,
        );
      case SessionProbeOutcome.offline:
        state = state.copyWith(
          status: AuthStatus.offlineCached,
          errorMessage: probe.message,
        );
      case SessionProbeOutcome.expired:
        final renewResult = await _executeSilentRenew(
          networkMode: networkMode,
          savedStudentId: savedStudentId,
          savedDisplayName: savedDisplayName,
        );
        if (!ref.mounted) return;
        if (renewResult.outcome == SilentRenewOutcome.renewed) {
          return;
        }
        if (renewResult.outcome == SilentRenewOutcome.offline) {
          state = state.copyWith(
            status: AuthStatus.offlineCached,
            errorMessage: renewResult.message,
          );
          return;
        }
        await prefs.setBool(_kKeyHadSession, hadSession);
        await prefs.remove(_kKeyLegacyIsAuth);
        if (!ref.mounted) return;
        state = state.copyWith(
          status: hadSession ? AuthStatus.expired : AuthStatus.unauthenticated,
          errorMessage: hadSession ? renewResult.message : null,
          lastRenewFailureReason: hadSession ? renewResult.failureReason : null,
        );
    }
  }

  Future<void> _applyValidProbeResult(
    SharedPreferences prefs,
    SessionProbeResult probe, {
    String? savedStudentId,
    String? savedDisplayName,
    NetworkMode? networkMode,
  }) async {
    if (!ref.mounted) return;
    final resolvedId = probe.studentId ?? savedStudentId ?? state.studentId;
    final sanitizedSaved =
        (savedDisplayName != null && savedDisplayName.trim() != resolvedId)
        ? savedDisplayName
        : null;
    final sanitizedState =
        (state.displayName != null && state.displayName!.trim() != resolvedId)
        ? state.displayName
        : null;
    final resolvedName = probe.displayName ?? sanitizedSaved ?? sanitizedState;
    if (probe.currentWeek != null) {
      SemesterWeekHelper.saveObservedWeek(prefs, probe.currentWeek!);
    }
    if (resolvedName != null && resolvedName.isNotEmpty) {
      await prefs.setString(_kKeyDisplayName, resolvedName);
    }
    await prefs.setBool(_kKeyHadSession, true);
    await prefs.remove(_kKeyLegacyIsAuth);
    WebVpnInterceptor.markAuthenticatedNow();
    if (!ref.mounted) return;

    state = state.copyWith(
      status: AuthStatus.authenticated,
      studentId: resolvedId,
      displayName: resolvedName,
      networkMode: networkMode ?? state.networkMode,
      lastVerifiedTime: DateTime.now(),
      isSilentRenewing: false,
      clearErrorMessage: true,
      clearRenewFailureReason: true,
    );
  }

  /// 尝试单飞（single-flight）静默续期；若成功则恢复 `authenticated` 并返回 `true`。
  Future<bool> trySilentRenew() async {
    final result = await _executeSilentRenew(networkMode: state.networkMode);
    if (!ref.mounted) return false;
    if (result.outcome == SilentRenewOutcome.offline) {
      state = state.copyWith(
        status: AuthStatus.offlineCached,
        isSilentRenewing: false,
        errorMessage: result.message,
      );
      return false;
    }
    if (result.outcome != SilentRenewOutcome.renewed) {
      state = state.copyWith(
        errorMessage: result.message,
        lastRenewFailureReason: result.failureReason,
      );
    }
    return result.outcome == SilentRenewOutcome.renewed;
  }

  Future<SilentRenewResult> _executeSilentRenew({
    required NetworkMode networkMode,
    String? savedStudentId,
    String? savedDisplayName,
  }) async {
    final existing = _silentRenewCompleter;
    if (existing != null) {
      return await existing.future;
    }

    final completer = Completer<SilentRenewResult>();
    _silentRenewCompleter = completer;
    if (!ref.mounted) {
      const cancelled = SilentRenewResult(
        outcome: SilentRenewOutcome.requiresInteractiveAuth,
      );
      completer.complete(cancelled);
      _silentRenewCompleter = null;
      return cancelled;
    }
    state = state.copyWith(isSilentRenewing: true);

    try {
      final refresher = ref.read(silentSessionRefresherProvider);
      final result = await refresher.trySilentRenew(networkMode: networkMode);
      if (!ref.mounted) {
        if (!completer.isCompleted) completer.complete(result);
        return result;
      }

      if (result.outcome == SilentRenewOutcome.renewed) {
        final prefs = ref.read(sharedPreferencesProvider);
        await _applyValidProbeResult(
          prefs,
          SessionProbeResult(
            outcome: SessionProbeOutcome.valid,
            displayName: result.displayName,
            studentId: result.studentId,
            currentWeek: result.currentWeek,
            message: result.message,
          ),
          savedStudentId: savedStudentId,
          savedDisplayName: savedDisplayName,
          networkMode: networkMode,
        );
      } else {
        state = state.copyWith(isSilentRenewing: false);
      }

      if (!completer.isCompleted) {
        completer.complete(result);
      }
      return result;
    } on Exception {
      if (ref.mounted) {
        state = state.copyWith(isSilentRenewing: false);
      }
      const fallback = SilentRenewResult(
        outcome: SilentRenewOutcome.requiresInteractiveAuth,
      );
      if (!completer.isCompleted) {
        completer.complete(fallback);
      }
      return fallback;
    } finally {
      if (identical(_silentRenewCompleter, completer)) {
        _silentRenewCompleter = null;
      }
    }
  }

  /// 前台唤醒或手动触发轻量会话核验：若最近刚核验过则节流跳过，若发现休眠则先走静默续期。
  Future<void> ensureFreshSession({
    bool forceProbe = false,
    Duration minInterval = const Duration(minutes: 3),
  }) async {
    if (!ref.mounted) return;
    if (state.status == AuthStatus.unauthenticated ||
        state.status == AuthStatus.checking ||
        state.status == AuthStatus.authenticating) {
      return;
    }

    if (!forceProbe &&
        state.status == AuthStatus.authenticated &&
        state.lastVerifiedTime != null &&
        DateTime.now().difference(state.lastVerifiedTime!) < minInterval) {
      return;
    }

    final verifier = ref.read(sessionVerifierProvider);
    final probe = await verifier.verifyAndRefresh(
      networkMode: state.networkMode,
    );
    if (!ref.mounted) return;

    switch (probe.outcome) {
      case SessionProbeOutcome.valid:
        final prefs = ref.read(sharedPreferencesProvider);
        await _applyValidProbeResult(prefs, probe);
      case SessionProbeOutcome.offline:
        state = state.copyWith(
          status: AuthStatus.offlineCached,
          isSilentRenewing: false,
          errorMessage: probe.message,
        );
      case SessionProbeOutcome.expired:
        final renewResult = await _executeSilentRenew(
          networkMode: state.networkMode,
        );
        if (!ref.mounted) return;
        if (renewResult.outcome == SilentRenewOutcome.renewed) {
          return;
        }
        if (renewResult.outcome == SilentRenewOutcome.offline) {
          state = state.copyWith(
            status: AuthStatus.offlineCached,
            errorMessage: renewResult.message,
          );
          return;
        }
        markExpired(
          message: renewResult.message ?? '会话休眠，请重连或重新认证（本地缓存仍可读）',
          failureReason: renewResult.failureReason,
        );
    }
  }

  /// 前台定时保活：仅当当前已登录时刷新 WebVPN 与 URP 服务端空闲过期计时器。
  Future<void> keepAlivePing() async {
    if (state.status != AuthStatus.authenticated) return;
    await ensureFreshSession(forceProbe: true);
  }

  Future<bool> _hasCandidateCookies() async {
    final cookieJar = ref.read(cookieJarProvider);
    final origins = <Uri>[
      Uri.parse('https://v.hbu.cn/'),
      Uri.parse('https://zhjw.hbu.cn/'),
      Uri.parse('http://zhjw.hbu.cn/'),
      Uri.parse('https://cas.hbu.edu.cn/'),
      Uri.parse('https://cas.hbu.edu.cn/lyuapServer/'),
      Uri.parse('https://eportal.hbu.edu.cn/'),
    ];
    for (final uri in origins) {
      final cookies = await cookieJar.loadForRequest(uri);
      if (cookies.isNotEmpty) return true;
    }
    return false;
  }

  /// 切换网络访问模式（WebVPN / 直连）。
  Future<void> setNetworkMode(NetworkMode mode) async {
    final prefs = ref.read(sharedPreferencesProvider);
    await prefs.setString(_kKeyNetworkMode, mode.name);
    state = state.copyWith(networkMode: mode);
  }

  /// 标记为正在登录中。
  void markAuthenticating() {
    state = state.copyWith(
      status: AuthStatus.authenticating,
      clearErrorMessage: true,
      clearRenewFailureReason: true,
    );
  }

  /// 登录成功并完成校验后更新会话状态。
  Future<void> markAuthenticated({
    String? studentId,
    String? displayName,
    String? username,
    NetworkMode? networkMode,
    DateTime? loginTime,
  }) async {
    final prefs = ref.read(sharedPreferencesProvider);
    final resolvedTime = loginTime ?? DateTime.now();
    final effectiveStudentId =
        (studentId != null && studentId.trim().isNotEmpty)
        ? studentId.trim()
        : state.studentId;
    final effectiveDisplayName =
        (displayName != null && displayName.trim().isNotEmpty)
        ? displayName.trim()
        : ((username != null && username.trim().isNotEmpty)
              ? username.trim()
              : state.displayName);
    final effectiveMode = networkMode ?? state.networkMode;

    await prefs.setBool(_kKeyHadSession, true);
    await prefs.remove(_kKeyLegacyIsAuth);
    await prefs.setString(_kKeyNetworkMode, effectiveMode.name);
    await prefs.setString(_kKeyLastLogin, resolvedTime.toIso8601String());

    if (effectiveStudentId != null && effectiveStudentId.isNotEmpty) {
      await prefs.setString(_kKeyStudentId, effectiveStudentId);
    }
    if (effectiveDisplayName != null && effectiveDisplayName.isNotEmpty) {
      await prefs.setString(_kKeyDisplayName, effectiveDisplayName);
      await prefs.setString(_kKeyLegacyUsername, effectiveDisplayName);
    }

    WebVpnInterceptor.markAuthenticatedNow();

    state = state.copyWith(
      status: AuthStatus.authenticated,
      studentId: effectiveStudentId,
      displayName: effectiveDisplayName,
      networkMode: effectiveMode,
      lastLoginTime: resolvedTime,
      lastVerifiedTime: DateTime.now(),
      clearErrorMessage: true,
      clearRenewFailureReason: true,
    );
  }

  /// 标记会话已过期。
  void markExpired({String? message, SilentRenewFailureReason? failureReason}) {
    if (state.status == AuthStatus.authenticated ||
        state.status == AuthStatus.offlineCached) {
      final prefs = ref.read(sharedPreferencesProvider);
      unawaited(prefs.setBool(_kKeyHadSession, true));
      unawaited(prefs.remove(_kKeyLegacyIsAuth));
      state = state.copyWith(
        status: AuthStatus.expired,
        errorMessage: message ?? state.errorMessage ?? '教务会话已过期，请重新登录',
        lastRenewFailureReason: failureReason ?? state.lastRenewFailureReason,
      );
    }
  }

  /// 退出登录。
  ///
  /// - [switchAccount] 为 false（默认）：仅清空 `CookieJar` 业务会话与网关缓存，
  ///   保留 WebView 持久化设备信任 Cookie（减少下次短信验证码）与用户开启的记住密码；
  /// - [switchAccount] 为 true：彻底清空全部 WebView Cookie、`SecretStore` 凭据与 WebVPN 段映射。
  Future<void> logout({bool switchAccount = false}) async {
    final cookieJar = ref.read(cookieJarProvider);
    await cookieJar.deleteAll();

    HbuUrpGateway.clearProbedData();
    WebVpnInterceptor.lastAuthenticatedAt = null;

    final cookieBridge = ref.read(webViewCookieBridgeProvider);
    final secretStore = ref.read(secretStoreProvider);
    final prefs = ref.read(sharedPreferencesProvider);

    await prefs.setBool(_kKeyHadSession, false);
    await prefs.remove(_kKeyLegacyIsAuth);
    await prefs.remove(_kKeyLastLogin);
    await prefs.remove(_kKeyDisplayName);
    await prefs.remove(_kKeyLegacyUsername);

    if (switchAccount) {
      await cookieBridge.clearAllCookies();
      await secretStore.clearCredentials();
      await ref.read(academicCacheProvider).clearAll();
      await prefs.remove(_kKeyStudentId);
      WebVpnUrlRewriter.clearValidatedSegments(clearPersisted: true);

      state = SessionState(
        status: AuthStatus.unauthenticated,
        networkMode: state.networkMode,
      );
    } else {
      await cookieBridge.clearSessionCookies();
      await cookieBridge.expireCasTickets();
      final remember = await secretStore.isRememberPassword();
      if (!remember) {
        await secretStore.clearPasswordOnly();
      }
      final keptStudentId = remember ? await secretStore.readUsername() : null;
      if (!remember) {
        await prefs.remove(_kKeyStudentId);
      }

      state = SessionState(
        status: AuthStatus.unauthenticated,
        studentId: keptStudentId,
        networkMode: state.networkMode,
      );
    }
  }
}

/// 会话控制器 Provider。
final sessionControllerProvider =
    NotifierProvider<SessionController, SessionState>(SessionController.new);

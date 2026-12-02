import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/session/silent_session_refresher.dart';
import 'package:webview_flutter/webview_flutter.dart';

/// 前台活跃保活服务配置与控制器。
///
/// - 当应用处于前台且会话为 `authenticated` 时，每 [keepAliveInterval] 发送一次轻量探活请求，
///   持续刷新 WebVPN 与 URP 服务端空闲超时计时器；
/// - 当应用从后台切回前台（`AppLifecycleState.resumed`）且距上次核验超过 [resumeCheckThreshold] 时，
///   自动核验会话并在休眠时触发后台静默续期。
class SessionKeepAliveService {
  SessionKeepAliveService({
    required this.onKeepAlivePing,
    required this.onResumeCheck,
    this.keepAliveInterval = const Duration(minutes: 8),
    this.resumeCheckThreshold = const Duration(minutes: 3),
  });

  final Future<void> Function() onKeepAlivePing;
  final Future<void> Function(Duration minInterval) onResumeCheck;
  final Duration keepAliveInterval;
  final Duration resumeCheckThreshold;

  Timer? _timer;
  bool _isForeground = true;
  bool _disposed = false;

  /// 启动服务并注册前台定时保活。
  void start() {
    if (_disposed) return;
    _startTimerIfForeground();
  }

  /// 响应系统前后台切换。
  void handleLifecycleChanged(AppLifecycleState state) {
    if (_disposed) return;
    switch (state) {
      case AppLifecycleState.resumed:
        _isForeground = true;
        _startTimerIfForeground();
        unawaited(onResumeCheck(resumeCheckThreshold));
      case AppLifecycleState.inactive:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        _isForeground = false;
        _stopTimer();
    }
  }

  void _startTimerIfForeground() {
    if (!_isForeground || _disposed) return;
    _timer?.cancel();
    _timer = Timer.periodic(keepAliveInterval, (_) {
      if (_isForeground && !_disposed) {
        unawaited(onKeepAlivePing());
      }
    });
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    _disposed = true;
    _stopTimer();
  }
}

/// 挂载于根组件中的生命周期宿主：同时托管前台心跳保活与 1×1 隐式续期 WebView 容器。
class SessionKeepAliveHost extends ConsumerStatefulWidget {
  const SessionKeepAliveHost({required this.child, super.key});

  final Widget child;

  @override
  ConsumerState<SessionKeepAliveHost> createState() =>
      _SessionKeepAliveHostState();
}

class _SessionKeepAliveHostState extends ConsumerState<SessionKeepAliveHost>
    with WidgetsBindingObserver {
  late final SessionKeepAliveService _service;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service = SessionKeepAliveService(
      onKeepAlivePing: () =>
          ref.read(sessionControllerProvider.notifier).keepAlivePing(),
      onResumeCheck: (minInterval) => ref
          .read(sessionControllerProvider.notifier)
          .ensureFreshSession(minInterval: minInterval),
    )..start();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _service.handleLifecycleChanged(state);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final offstageController = ref.watch(offstageSsoHostProvider);

    return Stack(
      children: [
        widget.child,
        if (offstageController != null)
          Positioned(
            left: 0,
            top: 0,
            width: 1,
            height: 1,
            child: IgnorePointer(
              child: Opacity(
                opacity: 0.01,
                child: WebViewWidget(controller: offstageController),
              ),
            ),
          ),
      ],
    );
  }
}

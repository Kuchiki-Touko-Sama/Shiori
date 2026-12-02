import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/storage/academic_cache.dart';
import 'package:shiori/data/gateway/hbu_urp_gateway.dart';
import 'package:shiori/data/models/exam.dart';

/// 考试安排页面状态。
class ExamState {
  const ExamState({
    this.exams = const <ExamItem>[],
    this.isLoading = false,
    this.lastSyncedAt,
    this.errorMessage,
  });

  /// 考试列表
  final List<ExamItem> exams;

  /// 加载状态
  final bool isLoading;

  /// 最近一次成功同步时间
  final DateTime? lastSyncedAt;

  /// 错误提示
  final String? errorMessage;

  /// 未完成（待考）的考试
  List<ExamItem> get upcomingExams =>
      exams.where((e) => !e.isFinished).toList();

  /// 已考完的考试
  List<ExamItem> get finishedExams =>
      exams.where((e) => e.isFinished).toList();

  ExamState copyWith({
    List<ExamItem>? exams,
    bool? isLoading,
    DateTime? lastSyncedAt,
    String? errorMessage,
  }) {
    return ExamState(
      exams: exams ?? this.exams,
      isLoading: isLoading ?? this.isLoading,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// 考试安排控制器。
class ExamController extends Notifier<ExamState> {
  @override
  ExamState build() {
    ref.listen(sessionControllerProvider, (prev, next) {
      if (prev?.status != AuthStatus.authenticated &&
          next.status == AuthStatus.authenticated) {
        unawaited(loadExams(forceRefresh: true));
      } else if (prev?.status != AuthStatus.unauthenticated &&
          next.status == AuthStatus.unauthenticated &&
          ref
                  .read(academicCacheProvider)
                  .readExams(studentId: next.studentId) ==
              null) {
        state = state.copyWith(exams: const <ExamItem>[]);
      }
    });

    final studentId = ref.read(sessionControllerProvider).studentId;
    final persisted =
        ref.read(academicCacheProvider).readExams(studentId: studentId);

    unawaited(Future.microtask(loadExams));
    return ExamState(
      exams: persisted?.items ?? const <ExamItem>[],
      lastSyncedAt: persisted?.syncedAt,
    );
  }

  /// 加载考试数据（优先显示本地缓存，授权核验通过后再覆写）
  Future<void> loadExams({bool forceRefresh = false}) async {
    final gateway = ref.read(hbuUrpGatewayProvider);
    final session = ref.read(sessionControllerProvider);

    if (forceRefresh) {
      HbuUrpGateway.clearProbedExams();
      if (gateway is HbuUrpGateway && !session.isAuthenticated) {
        await ref
            .read(sessionControllerProvider.notifier)
            .ensureFreshSession(forceProbe: true);
        if (!ref.mounted) return;
      }
    }

    final currentSession = ref.read(sessionControllerProvider);
    if (gateway is HbuUrpGateway &&
        !forceRefresh &&
        state.exams.isNotEmpty &&
        !currentSession.isAuthenticated) {
      return;
    }

    final cached = forceRefresh ? null : HbuUrpGateway.cachedProbedExams;
    if (cached != null) {
      state = state.copyWith(
        exams: cached,
        isLoading: false,
      );
    } else {
      state = state.copyWith(isLoading: state.exams.isEmpty);
    }

    try {
      final exams = await gateway.getExams();
      if (!ref.mounted) return;
      final authorized =
          gateway is! HbuUrpGateway || gateway.lastExamsAuthorized;

      if (authorized && (exams.isNotEmpty || state.exams.isEmpty)) {
        final now = DateTime.now();
        await ref.read(academicCacheProvider).saveExams(
              exams: exams,
              studentId: ref.read(sessionControllerProvider).studentId,
              syncedAt: now,
            );
        if (!ref.mounted) return;
        state = state.copyWith(
          exams: exams,
          lastSyncedAt: now,
          isLoading: false,
        );
      } else {
        state = state.copyWith(
          exams: state.exams.isEmpty ? exams : state.exams,
          isLoading: false,
        );
      }
    } on Exception catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: '加载考试安排失败: $e',
      );
    }
  }
}

/// 考试控制器 Provider。
final examControllerProvider =
    NotifierProvider<ExamController, ExamState>(
  ExamController.new,
);

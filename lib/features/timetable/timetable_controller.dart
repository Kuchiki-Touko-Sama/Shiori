import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/calendar/semester_week.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/storage/academic_cache.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/data/gateway/hbu_urp_gateway.dart';
import 'package:shiori/data/models/course.dart';

/// 课表页面状态。
class TimetableState {
  const TimetableState({
    this.courses = const <Course>[],
    this.currentWeek = 1,
    this.actualWeek = 1,
    this.semesterStartDate,
    this.selectedSemester = '2026-2027学年秋季学期',
    this.availableSemesters = const <String>[],
    this.isLoading = false,
    this.lastSyncedAt,
    this.errorMessage,
  });

  /// 所有的课程列表
  final List<Course> courses;

  /// 当前选中的查看周次（1..25）
  final int currentWeek;

  /// 自动识别出的真实当前教学周
  final int actualWeek;

  /// 本学期第 1 周周一日期（用于自动计算周次及导出日历）
  final DateTime? semesterStartDate;

  /// 当前选中的学期
  final String selectedSemester;

  /// 可选学期列表
  final List<String> availableSemesters;

  /// 是否正在加载中
  final bool isLoading;

  /// 最近一次从教务成功同步时间
  final DateTime? lastSyncedAt;

  /// 错误提示
  final String? errorMessage;

  /// 当前选中周次活跃（需要上课）的课程
  List<Course> get activeCourses =>
      courses.where((c) => c.isActiveInWeek(currentWeek)).toList();

  TimetableState copyWith({
    List<Course>? courses,
    int? currentWeek,
    int? actualWeek,
    DateTime? semesterStartDate,
    String? selectedSemester,
    List<String>? availableSemesters,
    bool? isLoading,
    DateTime? lastSyncedAt,
    String? errorMessage,
  }) {
    return TimetableState(
      courses: courses ?? this.courses,
      currentWeek: currentWeek ?? this.currentWeek,
      actualWeek: actualWeek ?? this.actualWeek,
      semesterStartDate: semesterStartDate ?? this.semesterStartDate,
      selectedSemester: selectedSemester ?? this.selectedSemester,
      availableSemesters: availableSemesters ?? this.availableSemesters,
      isLoading: isLoading ?? this.isLoading,
      lastSyncedAt: lastSyncedAt ?? this.lastSyncedAt,
      errorMessage: errorMessage ?? this.errorMessage,
    );
  }
}

/// 课表控制器。
class TimetableController extends Notifier<TimetableState> {
  bool _userManuallyPickedWeek = false;

  @override
  TimetableState build() {
    _userManuallyPickedWeek = false;
    ref.listen(sessionControllerProvider, (prev, next) {
      if (prev?.status != AuthStatus.authenticated &&
          next.status == AuthStatus.authenticated) {
        unawaited(loadTimetable(forceRefresh: true));
      } else if (prev?.status != AuthStatus.unauthenticated &&
          next.status == AuthStatus.unauthenticated &&
          ref.read(academicCacheProvider).readTimetable(
                studentId: next.studentId,
              ) ==
              null) {
        state = state.copyWith(courses: const <Course>[]);
      }
    });

    final prefs = _tryReadPrefs();
    final studentId = ref.read(sessionControllerProvider).studentId;
    final persisted =
        ref.read(academicCacheProvider).readTimetable(studentId: studentId);

    final detectedWeek =
        HbuUrpGateway.detectedCurrentWeek ?? SemesterWeekHelper.resolveCurrentWeek(prefs);
    final startMonday = HbuUrpGateway.detectedCurrentWeek != null
        ? SemesterWeekHelper.computeSemesterStartMonday(currentWeek: detectedWeek)
        : SemesterWeekHelper.resolveSemesterStartMonday(prefs);

    unawaited(Future.microtask(loadTimetable));
    return TimetableState(
      courses: persisted?.courses ?? const <Course>[],
      availableSemesters: persisted?.semesters ?? const <String>[],
      selectedSemester:
          (persisted?.selectedSemester?.isNotEmpty ?? false)
              ? persisted!.selectedSemester!
              : '2026-2027学年秋季学期',
      lastSyncedAt: persisted?.syncedAt,
      currentWeek: detectedWeek,
      actualWeek: detectedWeek,
      semesterStartDate: startMonday,
    );
  }

  SharedPreferences? _tryReadPrefs() {
    try {
      return ref.read(sharedPreferencesProvider);
    } on Exception {
      return null;
    }
  }

  /// 加载课表数据（优先展示本地持久化缓存，仅在确认授权且有有效数据时覆盖）
  Future<void> loadTimetable({bool forceRefresh = false}) async {
    final gateway = ref.read(hbuUrpGatewayProvider);
    final session = ref.read(sessionControllerProvider);

    if (forceRefresh) {
      HbuUrpGateway.clearProbedCourses();
      if (gateway is HbuUrpGateway && !session.isAuthenticated) {
        await ref
            .read(sessionControllerProvider.notifier)
            .ensureFreshSession(forceProbe: true);
        if (!ref.mounted) return;
      }
    }

    // 真实网关下若已有本地缓存且尚未完成校验/处于休眠，先不空打教务避免阻塞与误判
    final currentSession = ref.read(sessionControllerProvider);
    if (gateway is HbuUrpGateway &&
        !forceRefresh &&
        state.courses.isNotEmpty &&
        !currentSession.isAuthenticated) {
      return;
    }

    final memoryProbed = forceRefresh ? null : HbuUrpGateway.cachedProbedCourses;
    if (memoryProbed != null && memoryProbed.isNotEmpty) {
      state = state.copyWith(
        courses: memoryProbed,
        isLoading: false,
      );
    } else {
      state = state.copyWith(isLoading: state.courses.isEmpty);
    }

    try {
      final semesters = await gateway.getAvailableSemesters();
      final courses = await gateway.getTimetable(
        semester: state.selectedSemester,
      );
      if (!ref.mounted) return;

      final prefs = _tryReadPrefs();
      final urpWeek = HbuUrpGateway.detectedCurrentWeek;
      var nextActualWeek = state.actualWeek;
      var nextStartDate = state.semesterStartDate;

      if (urpWeek != null) {
        nextActualWeek = urpWeek;
        nextStartDate = prefs != null
            ? SemesterWeekHelper.saveObservedWeek(prefs, urpWeek)
            : SemesterWeekHelper.computeSemesterStartMonday(currentWeek: urpWeek);
      }

      final authorized =
          gateway is! HbuUrpGateway || gateway.lastTimetableAuthorized;
      final shouldPersist = courses.isNotEmpty && authorized;

      if (shouldPersist) {
        final now = DateTime.now();
        await ref.read(academicCacheProvider).saveTimetable(
              courses: courses,
              semesters: semesters,
              selectedSemester: state.selectedSemester,
              studentId: ref.read(sessionControllerProvider).studentId,
              syncedAt: now,
            );
        if (!ref.mounted) return;
        state = state.copyWith(
          courses: courses,
          availableSemesters:
              semesters.isNotEmpty ? semesters : state.availableSemesters,
          actualWeek: nextActualWeek,
          semesterStartDate: nextStartDate,
          currentWeek: _userManuallyPickedWeek ? null : nextActualWeek,
          lastSyncedAt: now,
          isLoading: false,
        );
      } else {
        state = state.copyWith(
          courses: state.courses.isEmpty ? courses : state.courses,
          availableSemesters:
              semesters.isNotEmpty ? semesters : state.availableSemesters,
          actualWeek: nextActualWeek,
          semesterStartDate: nextStartDate,
          currentWeek: _userManuallyPickedWeek ? null : nextActualWeek,
          isLoading: false,
        );
      }
    } on Exception catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith(
        isLoading: false,
        errorMessage: '加载课表失败: $e',
      );
    }
  }

  /// 切换当前查看周次
  void setCurrentWeek(int week) {
    if (week >= 1 && week <= 25) {
      _userManuallyPickedWeek = true;
      state = state.copyWith(currentWeek: week);
    }
  }

  /// 回到自动识别的本周
  void jumpToCurrentWeek() {
    _userManuallyPickedWeek = false;
    state = state.copyWith(currentWeek: state.actualWeek);
  }

  /// 切换学期
  Future<void> setSemester(String semester) async {
    state = state.copyWith(selectedSemester: semester);
    await loadTimetable(forceRefresh: true);
  }
}

/// 课表控制器 Provider。
final timetableControllerProvider =
    NotifierProvider<TimetableController, TimetableState>(
  TimetableController.new,
);

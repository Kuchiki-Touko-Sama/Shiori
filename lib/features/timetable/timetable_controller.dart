import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/calendar/semester_week.dart';
import 'package:shiori/core/session/session_manager.dart';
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
      }
    });

    final prefs = _tryReadPrefs();
    final detectedWeek =
        HbuUrpGateway.detectedCurrentWeek ?? SemesterWeekHelper.resolveCurrentWeek(prefs);
    final startMonday = HbuUrpGateway.detectedCurrentWeek != null
        ? SemesterWeekHelper.computeSemesterStartMonday(currentWeek: detectedWeek)
        : SemesterWeekHelper.resolveSemesterStartMonday(prefs);

    unawaited(Future.microtask(loadTimetable));
    return TimetableState(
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

  /// 加载课表数据
  Future<void> loadTimetable({bool forceRefresh = false}) async {
    if (forceRefresh) {
      HbuUrpGateway.clearProbedCourses();
    }
    final cached = forceRefresh ? null : HbuUrpGateway.cachedProbedCourses;
    if (cached != null && cached.isNotEmpty) {
      state = state.copyWith(
        courses: cached,
        isLoading: false,
      );
    } else {
      state = state.copyWith(isLoading: true);
    }

    try {
      final gateway = ref.read(hbuUrpGatewayProvider);
      final semesters = await gateway.getAvailableSemesters();
      final courses = await gateway.getTimetable(
        semester: state.selectedSemester,
      );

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

      state = state.copyWith(
        courses: courses,
        availableSemesters: semesters,
        actualWeek: nextActualWeek,
        semesterStartDate: nextStartDate,
        currentWeek: _userManuallyPickedWeek ? null : nextActualWeek,
        isLoading: false,
      );
    } on Exception catch (e) {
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

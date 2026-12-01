import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';

/// 教学周次识别与学期锚点计算工具。
///
/// 1. 从 URP 页面头部（如 `2026-2027 秋 第14周 星期二`）提取权威教学周；
/// 2. 将第 1 周周一锚点日期持久化至 [SharedPreferences]，离线时也可按自然周自动顺延。
class SemesterWeekHelper {
  const SemesterWeekHelper._();

  static const String _kKeySemesterStartIso = 'timetable.semester_start_monday_iso';
  static const int minWeek = 1;
  static const int maxWeek = 25;

  /// 2026-2027 学年秋季学期默认开学周一（2026-12-01 为第 14 周周二，回推第 1 周周一为 2026-08-31）。
  static final DateTime defaultFall2026Monday = DateTime(2026, 8, 31);

  static final RegExp _urpHeaderRegex = RegExp(
    r'\d{4}-\d{4}[^\n\r]{0,16}?第\s*(\d{1,2})\s*周',
  );
  static final RegExp _weekdayHeaderRegex = RegExp(
    r'第\s*(\d{1,2})\s*周\s*星期[一二三四五六日天]',
  );

  /// 从 URP 首页或课表页 HTML/文本中提取当前教学周（例如 `14`）。
  static int? extractTeachingWeek(String content) {
    final match =
        _urpHeaderRegex.firstMatch(content) ?? _weekdayHeaderRegex.firstMatch(content);
    if (match == null) return null;
    final week = int.tryParse(match.group(1)!);
    if (week == null || week < minWeek || week > maxWeek) return null;
    return week;
  }

  /// 根据已知教学周与参考日期反推该学期第 1 周周一。
  static DateTime computeSemesterStartMonday({
    required int currentWeek,
    DateTime? referenceDate,
  }) {
    final ref = referenceDate ?? DateTime.now();
    final refDay = DateTime(ref.year, ref.month, ref.day);
    final refMonday = refDay.subtract(Duration(days: refDay.weekday - DateTime.monday));
    return refMonday.subtract(Duration(days: (currentWeek - 1) * 7));
  }

  /// 根据第 1 周周一计算当前处于第几周（限制在 [minWeek, maxWeek]）。
  static int computeWeekFromStart({
    required DateTime semesterStartMonday,
    DateTime? now,
  }) {
    final today = now ?? DateTime.now();
    final todayDate = DateTime(today.year, today.month, today.day);
    final startMonday = DateTime(
      semesterStartMonday.year,
      semesterStartMonday.month,
      semesterStartMonday.day,
    );
    final diffDays = todayDate.difference(startMonday).inDays;
    final week = (diffDays ~/ 7) + 1;
    return week.clamp(minWeek, maxWeek);
  }

  /// 保存从 URP 实测到的当前周，并刷新开学周一锚点。
  static DateTime saveObservedWeek(
    SharedPreferences prefs,
    int week, {
    DateTime? referenceDate,
  }) {
    final clamped = week.clamp(minWeek, maxWeek);
    final startMonday = computeSemesterStartMonday(
      currentWeek: clamped,
      referenceDate: referenceDate,
    );
    unawaited(
      prefs.setString(_kKeySemesterStartIso, startMonday.toIso8601String()),
    );
    return startMonday;
  }

  /// 读取持久化开学周一（若尚未校准且当前处于 2026-2027 秋季学期窗口内，回落至默认锚点）。
  static DateTime resolveSemesterStartMonday(
    SharedPreferences? prefs, {
    DateTime? now,
  }) {
    final saved = prefs?.getString(_kKeySemesterStartIso);
    if (saved != null && saved.isNotEmpty) {
      final parsed = DateTime.tryParse(saved);
      if (parsed != null) return parsed;
    }
    return defaultFall2026Monday;
  }

  /// 解析当前教学周（优先使用持久化锚点，否则按当前学期默认锚点推算）。
  static int resolveCurrentWeek(
    SharedPreferences? prefs, {
    DateTime? now,
  }) {
    final start = resolveSemesterStartMonday(prefs, now: now);
    return computeWeekFromStart(semesterStartMonday: start, now: now);
  }
}

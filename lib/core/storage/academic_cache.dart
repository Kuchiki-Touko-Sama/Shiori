import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/data/models/course.dart';
import 'package:shiori/data/models/evaluation.dart';
import 'package:shiori/data/models/exam.dart';
import 'package:shiori/data/models/grade.dart';

/// 通用本地缓存读取结果。
class CachedBundle<T> {
  const CachedBundle({
    required this.items,
    required this.syncedAt,
  });

  final List<T> items;
  final DateTime syncedAt;
}

/// 课表本地缓存结果（含可选学期与当前学期）。
class CachedTimetableBundle {
  const CachedTimetableBundle({
    required this.courses,
    required this.semesters,
    required this.syncedAt,
    this.selectedSemester,
  });

  final List<Course> courses;
  final List<String> semesters;
  final DateTime syncedAt;
  final String? selectedSemester;
}

/// 基于 [SharedPreferences] 的离线优先学术数据持久化缓存。
///
/// 按 `studentId`（未提供时落入 `default`）隔离存储课表、成绩、考试安排与评教列表，
/// 保障冷启动秒开与会话休眠期间离线完整可读；仅在「切换账号（彻底清除）」时销毁。
class AcademicCache {
  AcademicCache(this._prefs);

  final SharedPreferences? _prefs;

  static const String _kPrefix = 'academic_cache.v1';
  static const String _kActiveNamespaceKey = '$_kPrefix.active_namespace';
  static const String _kDefaultNamespace = 'default';

  static String _namespaceFor(String? studentId) {
    final trimmed = studentId?.trim() ?? '';
    return trimmed.isEmpty ? _kDefaultNamespace : trimmed;
  }

  static String _key(String namespace, String domain) =>
      '$_kPrefix.$namespace.$domain';

  String? _resolveReadKey(String? studentId, String domain) {
    final prefs = _prefs;
    if (prefs == null) return null;

    final primaryNs = _namespaceFor(studentId);
    final primaryKey = _key(primaryNs, domain);
    if (prefs.containsKey(primaryKey)) return primaryKey;

    final activeNs = prefs.getString(_kActiveNamespaceKey);
    if (activeNs != null && activeNs.isNotEmpty) {
      final activeKey = _key(activeNs, domain);
      if (prefs.containsKey(activeKey)) return activeKey;
    }

    final defaultKey = _key(_kDefaultNamespace, domain);
    if (prefs.containsKey(defaultKey)) return defaultKey;
    return null;
  }

  Future<void> _writeJson(
    String? studentId,
    String domain,
    Map<String, dynamic> payload,
  ) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final ns = _namespaceFor(studentId);
    await prefs.setString(_kActiveNamespaceKey, ns);
    await prefs.setString(_key(ns, domain), jsonEncode(payload));
  }

  Map<String, dynamic>? _readEnvelope(String? studentId, String domain) {
    final prefs = _prefs;
    if (prefs == null) return null;
    final key = _resolveReadKey(studentId, domain);
    if (key == null) return null;
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) return null;

    try {
      final dynamic decoded = jsonDecode(raw);
      return decoded is Map<String, dynamic> ? decoded : null;
    } on FormatException {
      return null;
    }
  }

  Future<void> _saveList<T>({
    required String? studentId,
    required String domain,
    required List<T> items,
    required Map<String, dynamic> Function(T item) toMap,
    DateTime? syncedAt,
  }) async {
    await _writeJson(studentId, domain, <String, dynamic>{
      'syncedAt': (syncedAt ?? DateTime.now()).toIso8601String(),
      'items': items.map(toMap).toList(),
    });
  }

  CachedBundle<T>? _readList<T>({
    required String? studentId,
    required String domain,
    required T Function(Map<String, dynamic> map) fromMap,
  }) {
    final envelope = _readEnvelope(studentId, domain);
    if (envelope == null) return null;

    final rawItems = envelope['items'];
    if (rawItems is! List<dynamic>) return null;

    final items = <T>[];
    for (final entry in rawItems) {
      if (entry is Map<String, dynamic>) {
        try {
          items.add(fromMap(entry));
        } on Object {
          // 跳过单条损坏缓存项，不影响其余条目恢复
        }
      }
    }
    final syncedAt =
        DateTime.tryParse(envelope['syncedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);
    return CachedBundle<T>(items: items, syncedAt: syncedAt);
  }

  /// 保存课表与学期元数据。
  Future<void> saveTimetable({
    required List<Course> courses,
    required List<String> semesters,
    String? selectedSemester,
    String? studentId,
    DateTime? syncedAt,
  }) async {
    await _writeJson(studentId, 'timetable', <String, dynamic>{
      'syncedAt': (syncedAt ?? DateTime.now()).toIso8601String(),
      'selectedSemester': selectedSemester,
      'semesters': semesters,
      'items': courses.map((c) => c.toMap()).toList(),
    });
  }

  /// 读取本地缓存的课表。
  CachedTimetableBundle? readTimetable({String? studentId}) {
    final envelope = _readEnvelope(studentId, 'timetable');
    if (envelope == null) return null;

    final rawItems = envelope['items'];
    if (rawItems is! List<dynamic>) return null;

    final courses = <Course>[];
    for (final entry in rawItems) {
      if (entry is Map<String, dynamic>) {
        try {
          courses.add(Course.fromMap(entry));
        } on Object {
          // ignore malformed entry
        }
      }
    }

    final semesters = (envelope['semesters'] as List<dynamic>?)
            ?.whereType<String>()
            .toList() ??
        const <String>[];
    final selectedSemester = envelope['selectedSemester'] as String?;
    final syncedAt =
        DateTime.tryParse(envelope['syncedAt'] as String? ?? '') ??
            DateTime.fromMillisecondsSinceEpoch(0);

    return CachedTimetableBundle(
      courses: courses,
      semesters: semesters,
      syncedAt: syncedAt,
      selectedSemester: selectedSemester,
    );
  }

  /// 保存历年成绩。
  Future<void> saveGrades({
    required List<GradeItem> grades,
    String? studentId,
    DateTime? syncedAt,
  }) =>
      _saveList<GradeItem>(
        studentId: studentId,
        domain: 'grades',
        items: grades,
        toMap: (g) => g.toMap(),
        syncedAt: syncedAt,
      );

  /// 读取本地缓存成绩。
  CachedBundle<GradeItem>? readGrades({String? studentId}) =>
      _readList<GradeItem>(
        studentId: studentId,
        domain: 'grades',
        fromMap: GradeItem.fromMap,
      );

  /// 保存考试安排。
  Future<void> saveExams({
    required List<ExamItem> exams,
    String? studentId,
    DateTime? syncedAt,
  }) =>
      _saveList<ExamItem>(
        studentId: studentId,
        domain: 'exams',
        items: exams,
        toMap: (e) => e.toMap(),
        syncedAt: syncedAt,
      );

  /// 读取本地缓存考试安排。
  CachedBundle<ExamItem>? readExams({String? studentId}) =>
      _readList<ExamItem>(
        studentId: studentId,
        domain: 'exams',
        fromMap: ExamItem.fromMap,
      );

  /// 保存教学评价列表。
  Future<void> saveEvaluations({
    required List<EvaluationItem> evaluations,
    String? studentId,
    DateTime? syncedAt,
  }) =>
      _saveList<EvaluationItem>(
        studentId: studentId,
        domain: 'evaluations',
        items: evaluations,
        toMap: (e) => e.toMap(),
        syncedAt: syncedAt,
      );

  /// 读取本地缓存教学评价。
  CachedBundle<EvaluationItem>? readEvaluations({String? studentId}) =>
      _readList<EvaluationItem>(
        studentId: studentId,
        domain: 'evaluations',
        fromMap: EvaluationItem.fromMap,
      );

  /// 彻底清除所有已缓存的学术数据（用于切换账号）。
  Future<void> clearAll() async {
    final prefs = _prefs;
    if (prefs == null) return;
    final keysToRemove = prefs
        .getKeys()
        .where((k) => k.startsWith('$_kPrefix.'))
        .toList(growable: false);
    for (final k in keysToRemove) {
      await prefs.remove(k);
    }
  }
}

/// 学术数据离线持久化缓存服务 Provider。
final academicCacheProvider = Provider<AcademicCache>((ref) {
  return AcademicCache(ref.watch(sharedPreferencesProvider));
});

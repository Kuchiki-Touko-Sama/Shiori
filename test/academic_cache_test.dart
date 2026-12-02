import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/network/cookie_jar_provider.dart';
import 'package:shiori/core/network/webview_cookie_bridge.dart';
import 'package:shiori/core/session/session_manager.dart';
import 'package:shiori/core/storage/academic_cache.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/data/models/course.dart';
import 'package:shiori/data/models/evaluation.dart';
import 'package:shiori/data/models/exam.dart';
import 'package:shiori/data/models/grade.dart';

class _StubVerifier implements SessionVerifier {
  _StubVerifier(this.outcome);

  final SessionProbeOutcome outcome;

  @override
  Future<SessionProbeResult> verifyAndRefresh({
    required NetworkMode networkMode,
  }) async =>
      SessionProbeResult(outcome: outcome);
}

class _NoopTransport implements WebViewCookieTransport {
  @override
  Future<bool> clearAllCookies() async => true;
  @override
  Future<bool> clearSessionCookies() async => true;
  @override
  Future<void> flush() async {}
  @override
  Future<String?> getCookies(Uri url) async => null;
  @override
  Future<void> setCookie(Uri url, String cookieHeader) async {}
}

void main() {
  group('AcademicCache 离线持久化与账号隔离测试', () {
    late SharedPreferences prefs;
    late AcademicCache cache;

    setUp(() async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      prefs = await SharedPreferences.getInstance();
      cache = AcademicCache(prefs);
    });

    test('按 studentId 完整存取课表、成绩、考试与评教，且不同学号互不串扰', () async {
      final syncedAt = DateTime(2026, 12, 2, 10, 30);
      await cache.saveTimetable(
        studentId: '20231806007',
        selectedSemester: '2026-2027学年秋季学期',
        semesters: const ['2026-2027学年秋季学期'],
        courses: const [
          Course(
            id: 'c1',
            name: '嵌入式系统',
            dayOfWeek: 1,
            startPeriod: 5,
            endPeriod: 6,
            weeks: [1, 2, 3, 7],
            classroom: 'D3座 315',
          ),
        ],
        syncedAt: syncedAt,
      );

      await cache.saveGrades(
        studentId: '20231806007',
        grades: const [
          GradeItem(
            id: 'g1',
            courseName: '电路分析基础',
            credit: 4,
            rawScore: '88',
            score: 88,
            gradePoint: 3.8,
            semester: '2025-2026-2',
          ),
        ],
        syncedAt: syncedAt,
      );

      await cache.saveExams(
        studentId: '20231806007',
        exams: [
          ExamItem(
            id: 'e1',
            courseName: '智能仪表与工业总线',
            examDate: '2026-11-23',
            examTime: '15:00-16:30',
            location: '七一路校区 A2二阶',
            parsedDateTime: DateTime(2026, 11, 23, 15),
          ),
        ],
        syncedAt: syncedAt,
      );

      await cache.saveEvaluations(
        studentId: '20231806007',
        evaluations: const [
          EvaluationItem(
            id: 'ev1',
            title: '课堂评估',
            courseName: '工程数学A',
            teacher: '张老师',
            wjbm: 'wj01',
            bpr: '101',
            pgnr: 'c1',
          ),
        ],
        syncedAt: syncedAt,
      );

      // 另一名学生不应读到前者成绩，但同名命名空间可稳定回显
      await cache.saveGrades(
        studentId: '20239999999',
        grades: const [
          GradeItem(
            id: 'g2',
            courseName: '大学物理',
            credit: 3,
            rawScore: '92',
            score: 92,
            gradePoint: 4.2,
          ),
        ],
        syncedAt: syncedAt,
      );

      final tt = cache.readTimetable(studentId: '20231806007');
      expect(tt, isNotNull);
      expect(tt!.courses, hasLength(1));
      expect(tt.courses.first.name, '嵌入式系统');
      expect(tt.syncedAt, syncedAt);

      final g1 = cache.readGrades(studentId: '20231806007');
      expect(g1!.items.single.courseName, '电路分析基础');
      final g2 = cache.readGrades(studentId: '20239999999');
      expect(g2!.items.single.courseName, '大学物理');

      final exams = cache.readExams(studentId: '20231806007');
      expect(exams!.items.single.courseName, '智能仪表与工业总线');

      final evals = cache.readEvaluations(studentId: '20231806007');
      expect(evals!.items.single.courseName, '工程数学A');
    });

    test('会话过期 markExpired 绝不清空本地缓存，切换账号 logout(switchAccount: true) 彻底清理',
        () async {
      await cache.saveTimetable(
        studentId: '20231806007',
        semesters: const ['2026-2027学年秋季学期'],
        courses: const [
          Course(
            id: 'c1',
            name: '工程数学A',
            dayOfWeek: 1,
            startPeriod: 1,
            endPeriod: 2,
            weeks: [1, 2],
          ),
        ],
      );

      final container = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          cookieJarProvider.overrideWithValue(CookieJar()),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          sessionVerifierProvider.overrideWithValue(
            _StubVerifier(SessionProbeOutcome.valid),
          ),
          webViewCookieBridgeProvider.overrideWithValue(
            WebViewCookieBridge(transport: _NoopTransport()),
          ),
        ],
      );
      addTearDown(container.dispose);

      final session = container.read(sessionControllerProvider.notifier);
      await session.markAuthenticated(
        studentId: '20231806007',
        displayName: '赵睿哲',
      );

      session.markExpired();
      expect(cache.readTimetable(studentId: '20231806007'), isNotNull);

      await session.logout(switchAccount: true);
      expect(cache.readTimetable(studentId: '20231806007'), isNull);
    });

    test('损坏的 JSON 缓存安全返回 null 不抛出异常', () async {
      await prefs.setString('academic_cache.v1.default.grades', '{corrupt json');
      expect(cache.readGrades(), isNull);
    });
  });
}

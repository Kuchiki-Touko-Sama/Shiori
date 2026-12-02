import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/app/app.dart';
import 'package:shiori/core/storage/academic_cache.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/data/gateway/edu_gateway.dart';
import 'package:shiori/data/gateway/hbu_urp_gateway.dart';
import 'package:shiori/data/models/course.dart';
import 'package:shiori/data/models/evaluation.dart';
import 'package:shiori/data/models/exam.dart';
import 'package:shiori/data/models/grade.dart';

class LocalTestEduGateway implements EduSystemGateway {
  @override
  Future<List<Course>> getTimetable({String? semester}) async =>
      HbuUrpGateway.sampleCourses;

  @override
  Future<List<ExamItem>> getExams({String? semester}) async =>
      HbuUrpGateway.sampleExams;

  @override
  Future<List<GradeItem>> getGrades({String? semester}) async =>
      HbuUrpGateway.sampleGrades;

  @override
  Future<List<String>> getAvailableSemesters() async =>
      const <String>['2026-2027学年秋季学期'];

  @override
  Future<List<EvaluationItem>> getEvaluations() async =>
      HbuUrpGateway.sampleEvaluations;

  @override
  Future<bool> submitEvaluation(
    EvaluationItem item, {
    int rating = 5,
    String comment = '教学认真负责，讲课重点突出，启发性强。',
  }) async =>
      true;
}

void main() {
  Future<void> pumpApp(WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          hbuUrpGatewayProvider.overrideWithValue(LocalTestEduGateway()),
        ],
        child: const ShioriApp(),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('App 启动并显示底部导航与课表页', (tester) async {
    await pumpApp(tester);

    expect(find.text('课表'), findsWidgets);
    expect(find.text('成绩'), findsWidgets);
    expect(find.text('考试'), findsWidgets);
    expect(find.text('我的'), findsWidgets);
    expect(find.textContaining(RegExp(r'^第 \d+ 周$')), findsOneWidget);
  });

  testWidgets('点击课表周次弹出选择面板并可切换周次', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.textContaining(RegExp(r'^第 \d+ 周$')));
    await tester.pumpAndSettle();

    expect(find.text('选择查看周次'), findsOneWidget);
    await tester.tap(find.text('第5周'));
    await tester.pumpAndSettle();

    expect(find.text('第 5 周'), findsOneWidget);
  });

  testWidgets('切换到「成绩」页并显示 GPA 与成绩列表', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.text('成绩').first);
    await tester.pumpAndSettle();

    expect(find.text('成绩与 GPA'), findsOneWidget);
    expect(find.text('平均绩点 (GPA)'), findsOneWidget);
    expect(find.text('全部历年'), findsOneWidget);
  });

  testWidgets('切换到「考试」页并显示考试安排', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.text('考试').first);
    await tester.pumpAndSettle();

    expect(find.text('考试安排'), findsOneWidget);
  });

  testWidgets('切换到「我的」页并显示主题设置', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pumpAndSettle();

    expect(find.text('外观'), findsOneWidget);
    expect(find.text('Material You 动态取色'), findsOneWidget);
    expect(find.text('OLED 纯黑背景'), findsOneWidget);
    expect(find.text('主题色'), findsOneWidget);
  });

  testWidgets('OLED 开关切换后主题背景变为纯黑', (tester) async {
    await pumpApp(tester);

    await tester.tap(find.byIcon(Icons.person_outline));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('深色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('OLED 纯黑背景'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OLED 纯黑背景'));
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(context).scaffoldBackgroundColor, Colors.black);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('theme.oledDark'), isTrue);
    expect(prefs.getString('theme.mode'), 'dark');
  });

  testWidgets('会话过期时课表、成绩、考试页仍展示本地持久化缓存与非阻塞重连提示条', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'session.had_session': true,
      'session.student_id': '20231806007',
      'session.display_name': '赵睿哲',
    });
    final prefs = await SharedPreferences.getInstance();
    final cache = AcademicCache(prefs);
    final syncedAt = DateTime(2026, 12, 2, 9);

    await cache.saveTimetable(
      studentId: '20231806007',
      semesters: const ['2026-2027学年秋季学期'],
      courses: const [
        Course(
          id: 'cached_c1',
          name: '缓存数字信号处理',
          dayOfWeek: 1,
          startPeriod: 1,
          endPeriod: 2,
          weeks: [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16],
          classroom: 'B2座 102',
        ),
      ],
      syncedAt: syncedAt,
    );
    await cache.saveGrades(
      studentId: '20231806007',
      grades: const [
        GradeItem(
          id: 'cached_g1',
          courseName: '缓存编译原理',
          credit: 3.5,
          rawScore: '91',
          score: 91,
          gradePoint: 4.1,
          semester: '2025-2026-2',
        ),
      ],
      syncedAt: syncedAt,
    );
    await cache.saveExams(
      studentId: '20231806007',
      exams: [
        ExamItem(
          id: 'cached_e1',
          courseName: '缓存嵌入式系统期末',
          examDate: '2026-12-20',
          examTime: '09:00-11:00',
          location: 'A1座 302',
          parsedDateTime: DateTime(2026, 12, 20, 9),
        ),
      ],
      syncedAt: syncedAt,
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          hbuUrpGatewayProvider.overrideWithValue(
            const _EmptyOfflineGateway(),
          ),
        ],
        child: const ShioriApp(),
      ),
    );
    await tester.pumpAndSettle();

    // 课表页正常渲染缓存课程与非阻塞横幅
    expect(find.textContaining('当前展示本地缓存（会话休眠）'), findsOneWidget);
    expect(find.text('重连'), findsWidgets);
    expect(find.text('重登'), findsWidgets);
    expect(find.textContaining('缓存数字信号处理'), findsOneWidget);

    // 切换成绩页正常渲染缓存成绩与横幅
    await tester.tap(find.text('成绩').first);
    await tester.pumpAndSettle();
    expect(find.text('缓存编译原理'), findsOneWidget);

    // 切换考试页正常渲染缓存考试与横幅
    await tester.tap(find.text('考试').first);
    await tester.pumpAndSettle();
    expect(find.text('缓存嵌入式系统期末'), findsOneWidget);
  });
}

class _EmptyOfflineGateway implements EduSystemGateway {
  const _EmptyOfflineGateway();

  @override
  Future<List<String>> getAvailableSemesters() async => const [];

  @override
  Future<List<EvaluationItem>> getEvaluations() async => const [];

  @override
  Future<List<ExamItem>> getExams({String? semester}) async => const [];

  @override
  Future<List<GradeItem>> getGrades({String? semester}) async => const [];

  @override
  Future<List<Course>> getTimetable({String? semester}) async => const [];

  @override
  Future<bool> submitEvaluation(
    EvaluationItem item, {
    int rating = 5,
    String comment = '',
  }) async =>
      false;
}

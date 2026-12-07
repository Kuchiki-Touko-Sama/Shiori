import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/data/gateway/edu_gateway.dart';
import 'package:shiori/data/gateway/hbu_urp_gateway.dart';
import 'package:shiori/data/models/course.dart';
import 'package:shiori/data/models/evaluation.dart';
import 'package:shiori/data/models/exam.dart';
import 'package:shiori/data/models/grade.dart';
import 'package:shiori/features/exam/exam_page.dart';
import 'package:shiori/shared/theme/app_theme.dart';

class _TestExamGateway implements EduSystemGateway {
  const _TestExamGateway(this.exams);

  final List<ExamItem> exams;

  @override
  Future<List<ExamItem>> getExams({String? semester}) async => exams;

  @override
  Future<List<Course>> getTimetable({String? semester}) async => const [];

  @override
  Future<List<GradeItem>> getGrades({String? semester}) async => const [];

  @override
  Future<List<String>> getAvailableSemesters() async => const [];

  @override
  Future<List<EvaluationItem>> getEvaluations() async => const [];

  @override
  Future<bool> submitEvaluation(
    EvaluationItem item, {
    int rating = 5,
    String comment = '',
  }) async => true;
}

void main() {
  Future<void> pumpExamPage(
    WidgetTester tester, {
    required List<ExamItem> exams,
    Size surfaceSize = const Size(360, 780),
    Brightness brightness = Brightness.light,
    bool oledDark = false,
    double textScale = 1.0,
  }) async {
    tester.view.physicalSize = surfaceSize;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues(<String, Object>{});
    final prefs = await SharedPreferences.getInstance();

    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: [
          sharedPreferencesProvider.overrideWithValue(prefs),
          secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          hbuUrpGatewayProvider.overrideWithValue(_TestExamGateway(exams)),
        ],
        child: MaterialApp(
          theme: buildAppTheme(brightness: Brightness.light),
          darkTheme: buildAppTheme(
            brightness: Brightness.dark,
            oledDark: oledDark,
          ),
          themeMode: brightness == Brightness.dark
              ? ThemeMode.dark
              : ThemeMode.light,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(textScale)),
            child: child ?? const SizedBox.shrink(),
          ),
          home: const ExamPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('考试安排以竖向时间轴顺序排列，展示日期节点、倒计时、考场与学分', (tester) async {
    final now = DateTime.now();
    final todayEnd = DateTime(now.year, now.month, now.day, 23, 59);
    final pastExamDay = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(days: 2));
    final futureExamDay = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 5, hours: 9));

    String fmtDate(DateTime d) =>
        '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final exams = [
      ExamItem(
        id: 'e_past',
        courseName: '计算机组成原理',
        examDate: fmtDate(pastExamDay),
        examTime: '${fmtDate(pastExamDay)} 09:00 - 11:00',
        location: '第三教学楼 201',
        seatNumber: '12',
        credit: 3.5,
        parsedDateTime: pastExamDay,
      ),
      ExamItem(
        id: 'e_today',
        courseName: '操作系统',
        examDate: fmtDate(todayEnd),
        examTime: '${fmtDate(todayEnd)} 19:00 - 21:00',
        location: '第七教学楼 301',
        seatNumber: '28',
        parsedDateTime: todayEnd,
      ),
      ExamItem(
        id: 'e_future',
        courseName: '编译原理',
        examDate: fmtDate(futureExamDay),
        examTime: '${fmtDate(futureExamDay)} 09:00 - 11:00',
        location: '第五教学楼 405',
        parsedDateTime: futureExamDay,
      ),
    ];

    await pumpExamPage(tester, exams: exams);

    expect(find.text('考试时间轴 · 共 3 场'), findsOneWidget);
    expect(find.text('2 场待考'), findsOneWidget);
    expect(find.text('已考完'), findsOneWidget);
    expect(find.text('今天开考'), findsOneWidget);
    expect(find.text('还有 5 天'), findsOneWidget);

    // 验证竖向从上到下按时间轴依次排列
    final firstY = tester.getTopLeft(find.text('计算机组成原理')).dy;
    final secondY = tester.getTopLeft(find.text('操作系统')).dy;
    final thirdY = tester.getTopLeft(find.text('编译原理')).dy;
    expect(firstY, lessThan(secondY));
    expect(secondY, lessThan(thirdY));

    // 时间行去掉重复日期前缀，仅展示具体时段
    expect(find.text('19:00 - 21:00'), findsOneWidget);
    expect(find.text('座位号：28 号'), findsOneWidget);
    expect(find.text('3.5 学分'), findsOneWidget);
  });

  testWidgets('空列表状态正确展示空视图提示', (tester) async {
    await pumpExamPage(tester, exams: const []);
    expect(find.text('暂无考试安排'), findsOneWidget);
  });

  testWidgets('窄屏 2.0x 大字体与深色 OLED 模式下时间轴无溢出且符合无障碍准则', (tester) async {
    final now = DateTime.now();
    final future = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 3, hours: 14));
    final exams = [
      ExamItem(
        id: 'e1',
        courseName: '高等数学(上)',
        examDate: '2026-12-10',
        examTime: '2026-12-10 14:30 - 16:30',
        location: '第七教学楼 301',
        seatNumber: '28',
        parsedDateTime: future,
      ),
    ];

    await pumpExamPage(
      tester,
      exams: exams,
      surfaceSize: const Size(320, 640),
      brightness: Brightness.dark,
      oledDark: true,
      textScale: 2,
    );
    expect(find.text('高等数学(上)'), findsOneWidget);

    final handle = tester.ensureSemantics();
    try {
      for (final scenario in [
        (Brightness.light, false),
        (Brightness.dark, true),
      ]) {
        await pumpExamPage(
          tester,
          exams: exams,
          brightness: scenario.$1,
          oledDark: scenario.$2,
        );
        await expectLater(tester, meetsGuideline(androidTapTargetGuideline));
        await expectLater(tester, meetsGuideline(iOSTapTargetGuideline));
        await expectLater(tester, meetsGuideline(labeledTapTargetGuideline));
        await expectLater(tester, meetsGuideline(textContrastGuideline));
      }
    } finally {
      handle.dispose();
    }
  });
}

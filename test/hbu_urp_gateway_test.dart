import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/calculator/gpa_calculator.dart';
import 'package:shiori/core/storage/secret_store.dart';
import 'package:shiori/core/storage/shared_preferences_provider.dart';
import 'package:shiori/data/gateway/hbu_urp_gateway.dart';
import 'package:shiori/data/models/grade.dart';
import 'package:shiori/data/parsers/grade_parser.dart';
import 'package:shiori/features/grades/grades_page.dart';

typedef _MockResponder = ({int statusCode, String body, Uri? realUri}) Function(
  RequestOptions options,
);

class _StubAdapter implements HttpClientAdapter {
  _StubAdapter(this.handler);

  final _MockResponder handler;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final result = handler(options);
    return ResponseBody.fromString(
      result.body,
      result.statusCode,
      headers: const {
        Headers.contentTypeHeader: ['text/html; charset=utf-8'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUp(HbuUrpGateway.clearProbedData);
  tearDown(HbuUrpGateway.clearProbedData);

  group('HbuUrpGateway 考试与不及格成绩回归测试', () {
    test('examPlan 页面导航栏含 lyuapServer/统一身份认证 登出链接时不被误判为未登录', () async {
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((options) {
          if (options.path.contains('/student/examinationManagement/examPlan/index')) {
            return (
              statusCode: 200,
              body: '''
              <html>
                <head><title>考试安排</title></head>
                <body>
                  <a href="https://cas.hbu.edu.cn/lyuapServer/logout">退出统一身份认证</a>
                  <div>URP高校教务管理系统 2026-2027 秋 第14周 星期二</div>
                  <div class="timeline-container">
                    <div class="timeline-item">
                      <div class="widget-box">
                        <div class="widget-header">
                          <h5>(1323S04008-01) 智能仪表与工业总线</h5>
                        </div>
                        <div class="widget-body">
                          <div class="widget-main">
                            <div>考试名称：第13周结课考试</div>
                            <div>考试时间：13周 2026-11-23 星期一 15:00-16:30</div>
                            <div>地点：七一路校区 七一路校区A2座 A2二阶</div>
                            <div>座位号：</div>
                          </div>
                        </div>
                      </div>
                    </div>
                  </div>
                </body>
              </html>
              ''',
              realUri: null,
            );
          }
          return (statusCode: 404, body: '', realUri: null);
        });

      final gateway = HbuUrpGateway(dio: dio);
      final exams = await gateway.getExams();

      expect(exams, hasLength(1));
      expect(exams.first.courseName, '智能仪表与工业总线');
      expect(exams.first.isFinished, isTrue);
    });

    test('真实跳转到 WEBVPN/CAS 登录页时仍拦截并拒绝解析', () async {
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((_) {
          return (
            statusCode: 200,
            body: '''
            <html>
              <title>统一身份认证平台</title>
              <form action="https://cas.hbu.edu.cn/lyuapServer/login">
                <input name="userName" /><input name="password" />
              </form>
            </html>
            ''',
            realUri: null,
          );
        });

      final gateway = HbuUrpGateway(dio: dio);
      final exams = await gateway.getExams();
      expect(exams, isEmpty);
    });

    test('getGrades 并行合并及格成绩与不及格成绩（含尚不及格/缺考）并去重', () async {
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((options) {
          final path = options.path;
          if (path.contains('allPassingScores/index')) {
            return (
              statusCode: 200,
              body:
                  '<script>var u = "/student/integratedQuery/scoreQuery/passTok1/allPassingScores/callback";</script>',
              realUri: null,
            );
          }
          if (path.contains('passTok1/allPassingScores/callback')) {
            return (
              statusCode: 200,
              body: jsonEncode({
                'lnList': [
                  {
                    'cjbh': '2025-2026学年秋',
                    'cjList': [
                      {
                        'courseName': '智能仪表与工业总线',
                        'credit': 2.0,
                        'courseScore': 88.0,
                        'gradePointScore': 3.8,
                        'academicYearCode': '2025-2026',
                        'termName': '秋',
                        'courseAttributeName': '必修',
                      },
                      {
                        'courseName': '工程数学A',
                        'credit': 4.0,
                        'courseScore': 76.0,
                        'gradePointScore': 3.1,
                        'academicYearCode': '2025-2026',
                        'termName': '秋',
                        'courseAttributeName': '必修',
                        'studyModeCode': '04',
                      },
                      {
                        'courseName': '大学生安全教育',
                        'credit': 1.0,
                        'courseScore': 99.0,
                        'gradePointScore': null,
                        'academicYearCode': '2025-2026',
                        'termName': '秋',
                        'courseAttributeName': '任选',
                      },
                    ],
                  },
                ],
              }),
              realUri: null,
            );
          }
          if (path.contains('unpassedScores/index')) {
            return (
              statusCode: 200,
              body:
                  '<script>var u = "/student/integratedQuery/scoreQuery/WcEr55p96M/unpassed/scores/callback";</script>',
              realUri: null,
            );
          }
          if (path.contains('WcEr55p96M/unpassed/scores/callback')) {
            return (
              statusCode: 200,
              body: jsonEncode({
                'lnList': [
                  {
                    'cjList': [
                      {
                        'id': {'executiveEducationPlanNumber': '2024-2025-2-1'},
                        'courseName': '电路分析基础',
                        'credit': 3.0,
                        'courseScore': 48.0,
                        'gradePointScore': 0.0,
                        'courseAttributeName': '必修',
                        'notByReasonName': '不及格',
                      },
                      {
                        'id': {'executiveEducationPlanNumber': '2024-2025-1-1'},
                        'courseName': '工程数学A',
                        'credit': 4.0,
                        'courseScore': null,
                        'gradePointScore': 0.0,
                        'courseAttributeName': '必修',
                        'notByReasonName': '缺考',
                      },
                    ],
                  },
                ],
              }),
              realUri: null,
            );
          }
          if (path.contains('thisTermScores/index')) {
            return (
              statusCode: 200,
              body:
                  '<script>var u = "/student/integratedQuery/scoreQuery/termTok3/thisTermScores/data";</script>',
              realUri: null,
            );
          }
          if (path.contains('termTok3/thisTermScores/data')) {
            return (
              statusCode: 200,
              body: jsonEncode([
                {
                  'state': '2026-2027学年秋',
                  'list': [
                    {
                      'courseName': '未出分课程',
                      'credit': 2.0,
                      'courseScore': '',
                    },
                  ],
                },
              ]),
              realUri: null,
            );
          }
          return (statusCode: 404, body: '', realUri: null);
        });

      final gateway = HbuUrpGateway(dio: dio);
      final grades = await gateway.getGrades();

      expect(grades, hasLength(5));
      final passedMath = grades.firstWhere(
        (g) => g.courseName == '工程数学A' && g.isPassed,
      );
      final safetyEdu = grades.firstWhere(
        (g) => g.courseName == '大学生安全教育',
      );
      final absentMath = grades.firstWhere(
        (g) => g.courseName == '工程数学A' && !g.isPassed,
      );
      final failedCircuit = grades.firstWhere(
        (g) => g.courseName == '电路分析基础',
      );

      expect(passedMath.score, 76);
      expect(passedMath.isRetake, isTrue);
      expect(safetyEdu.countsInGpa, isFalse);
      expect(absentMath.rawScore, '缺考');
      expect(absentMath.score, 0);
      expect(absentMath.semester, '2024-2025学年秋季学期');
      expect(failedCircuit.rawScore, '48.0');
      expect(failedCircuit.isPassed, isFalse);
      expect(failedCircuit.semester, '2024-2025学年春季学期');

      final summary = GpaCalculator.calculate(grades: grades);
      expect(summary.failedCoursesCount, 2);
      // 仅计入通过学分 (2 + 4 + 1 = 7.0)，GPA 仅计有绩点的智能仪表(2*3.8)与工程数学A(4*3.1) = 20.0/6 = 3.33
      expect(summary.totalCredits, 7.0);
      expect(summary.gpa, 3.33);
    });
  });

  group('GradeParser 与 GradesPage 挂科及卡片平面化验证', () {
    test('GpaCalculator 与 GradeItem 正确识别未通过/缺考/不及格', () {
      expect(GpaCalculator.parseScore('缺考'), 0);
      expect(GpaCalculator.parseScore('未通过'), 0);
      expect(GpaCalculator.parseScore('不及格'), 50);

      const absent = GradeItem(
        id: '1',
        courseName: '电路分析',
        credit: 3,
        rawScore: '缺考',
      );
      expect(absent.isPassed, isFalse);

      const parser = GradeParser();
      final htmlGrades = parser.parse('''
        <table>
          <tr><td>课程名</td><td>学分</td><td>成绩</td></tr>
          <tr><td>大学物理</td><td>3</td><td>缺考</td></tr>
          <tr><td>线性代数</td><td>2.5</td><td>不及格</td></tr>
        </table>
      ''');
      expect(htmlGrades, hasLength(2));
      expect(htmlGrades.every((g) => !g.isPassed), isTrue);
      expect(htmlGrades.first.score, 0);
    });

    testWidgets('成绩单科目卡片无厚重投影且显示未及格标记', (tester) async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();
      HbuUrpGateway.setProbedGrades(const <GradeItem>[
        GradeItem(
          id: 'g1',
          courseName: '电路分析基础',
          credit: 3,
          rawScore: '48',
          score: 48,
          semester: '2024-2025学年春季学期',
        ),
      ]);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            sharedPreferencesProvider.overrideWithValue(prefs),
            secretStoreProvider.overrideWithValue(InMemorySecretStore()),
          ],
          child: const MaterialApp(
            home: GradesPage(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('电路分析基础'), findsOneWidget);
      expect(find.text('48'), findsOneWidget);
      expect(find.text('未及格'), findsOneWidget);

      final cards = tester.widgetList<Card>(find.byType(Card)).toList();
      final gradeCard = cards.last;
      expect(gradeCard.elevation, 0);
      expect(gradeCard.shadowColor, Colors.transparent);
    });

    test('备选兼容端点均携带 skipExpiredCallbackKey 以防老端点误杀全局会话', () async {
      final extraByPath = <String, dynamic>{};
      final dio = Dio()
        ..httpClientAdapter = _StubAdapter((options) {
          extraByPath[options.path] = options.extra['shiori_skip_expired_callback'];
          return (statusCode: 404, body: '', realUri: null);
        });

      final gateway = HbuUrpGateway(dio: dio);
      await gateway.getExams();

      final ksActionKey = extraByPath.keys.firstWhere(
        (k) => k.contains('ksAction.do'),
      );
      expect(extraByPath[ksActionKey], isTrue);
      expect(gateway.lastExamsAuthorized, isFalse);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/core/calculator/gpa_calculator.dart';
import 'package:shiori/data/models/grade.dart';

void main() {
  group('GpaCalculator 算法与汇总测试', () {
    test('单门课程绩点换算（河大 5.0 官方分段制）', () {
      expect(GpaCalculator.calculatePoint(100, GpaAlgorithm.hbu5), 5.0);
      expect(GpaCalculator.calculatePoint(97, GpaAlgorithm.hbu5), 5.0);
      expect(GpaCalculator.calculatePoint(95, GpaAlgorithm.hbu5), 5.0);
      expect(GpaCalculator.calculatePoint(94, GpaAlgorithm.hbu5), 4.9);
      expect(GpaCalculator.calculatePoint(85, GpaAlgorithm.hbu5), 4.0);
      expect(GpaCalculator.calculatePoint(79, GpaAlgorithm.hbu5), 3.4);
      expect(GpaCalculator.calculatePoint(65, GpaAlgorithm.hbu5), 2.0);
      expect(GpaCalculator.calculatePoint(64, GpaAlgorithm.hbu5), 1.8);
      expect(GpaCalculator.calculatePoint(60, GpaAlgorithm.hbu5), 1.0);
      expect(GpaCalculator.calculatePoint(59, GpaAlgorithm.hbu5), 0.0);
    });

    test('单门课程绩点换算（河大 4.0 制）', () {
      expect(GpaCalculator.calculatePoint(100, GpaAlgorithm.hbu4), 4.0);
      expect(GpaCalculator.calculatePoint(90, GpaAlgorithm.hbu4), 4.0);
      expect(GpaCalculator.calculatePoint(85, GpaAlgorithm.hbu4), 3.5);
      expect(GpaCalculator.calculatePoint(60, GpaAlgorithm.hbu4), 1.0);
      expect(GpaCalculator.calculatePoint(59, GpaAlgorithm.hbu4), 0.0);
    });

    test('单门课程绩点换算（标准 4.0 阶梯制）', () {
      expect(GpaCalculator.calculatePoint(95, GpaAlgorithm.standard4), 4.0);
      expect(GpaCalculator.calculatePoint(85, GpaAlgorithm.standard4), 3.0);
      expect(GpaCalculator.calculatePoint(75, GpaAlgorithm.standard4), 2.0);
      expect(GpaCalculator.calculatePoint(65, GpaAlgorithm.standard4), 1.0);
      expect(GpaCalculator.calculatePoint(55, GpaAlgorithm.standard4), 0.0);
    });

    test('等第成绩字符串解析', () {
      expect(GpaCalculator.parseScore('92'), 92.0);
      expect(GpaCalculator.parseScore('优秀'), 95.0);
      expect(GpaCalculator.parseScore('良好'), 85.0);
      expect(GpaCalculator.parseScore('中等'), 75.0);
      expect(GpaCalculator.parseScore('及格'), 65.0);
      expect(GpaCalculator.parseScore('不及格'), 50.0);
    });

    test('多门课程加权 GPA 与平均分统计计算', () {
      final grades = [
        const GradeItem(
          id: 'g1',
          courseName: '高等数学',
          credit: 4,
          rawScore: '90',
          score: 90,
          gradePoint: 4,
        ),
        const GradeItem(
          id: 'g2',
          courseName: '大学英语',
          credit: 2,
          rawScore: '80',
          score: 80,
          gradePoint: 3,
        ),
      ];

      // HBU 4.0 兼容模式：
      // 高等数学 (4 学分): 90分 -> 4.0绩点，加权绩点 = 16
      // 大学英语 (2 学分): 80分 -> (80-60)/10 + 1.0 = 3.0绩点，加权绩点 = 6
      // 总学分 = 6, 平均 GPA = (16 + 6) / 6 = 3.67
      // 加权均分 = (90 * 4 + 80 * 2) / 6 = (360 + 160) / 6 = 86.7
      final summary = GpaCalculator.calculate(
        grades: grades,
        algorithm: GpaAlgorithm.hbu4,
      );

      expect(summary.totalCredits, 6.0);
      expect(summary.passedCredits, 6.0);
      expect(summary.courseCount, 2);
      expect(summary.failedCoursesCount, 0);
      expect(summary.gpa, 3.67);
      expect(summary.weightedAverage, 86.7);
    });

    test('不及格与曾经不及格记录及无绩点慕课不稀释学分与 GPA（默认河大 5.0 制）', () {
      const grades = [
        GradeItem(
          id: 'g1',
          courseName: '大学物理1',
          credit: 2,
          rawScore: '64',
          score: 64,
          gradePoint: 1.8,
          isRetake: true,
        ),
        GradeItem(
          id: 'g2',
          courseName: '大学物理1',
          credit: 2,
          rawScore: '49',
          score: 49,
          countsInGpa: false,
        ),
        GradeItem(
          id: 'g3',
          courseName: '工程数学A',
          credit: 4,
          rawScore: '40',
          score: 40,
          countsInGpa: false,
        ),
        GradeItem(
          id: 'g4',
          courseName: '大学生安全教育',
          credit: 1,
          rawScore: '85',
          score: 85,
          countsInGpa: false,
        ),
        GradeItem(
          id: 'g5',
          courseName: '自动控制原理A',
          credit: 4,
          rawScore: '80',
          score: 80,
          gradePoint: 3.5,
        ),
      ];

      final summary = GpaCalculator.calculate(grades: grades);
      // 仅计入已通过课程（2 + 1 + 4 = 7 学分）；不计绩点慕课 1 学分不计入 GPA 分母
      // GPA = (2*1.8 + 4*3.5) / (2 + 4) = 17.6 / 6 = 2.93
      expect(summary.totalCredits, 7.0);
      expect(summary.passedCredits, 7.0);
      expect(summary.courseCount, 3);
      expect(summary.failedCoursesCount, 2);
      expect(summary.gpa, 2.93);
    });
  });
}

import 'dart:math' as math;
import 'package:shiori/data/models/grade.dart';

/// GPA 换算算法模式。
enum GpaAlgorithm {
  /// 河北大学 5.0 制（官方教务分段表）：
  /// - 0 <= score < 60: 0
  /// - 60 <= score < 65: 按整分步进 +0.2（60~61 -> 1.0，...，64~65 -> 1.8）
  /// - 65 <= score < 95: 按整分步进 +0.1（65~66 -> 2.0，...，94~95 -> 4.9）
  /// - 95 <= score <= 100: 5.0
  /// - 等级成绩：优=4.5，良=3.5，中=2.5，及格=1.0，不及格=0.0
  hbu5('河北大学 5.0 制'),

  /// 标准 4.0 制（分段阶梯）：
  /// - 90~100: 4.0
  /// - 80~89: 3.0
  /// - 70~79: 2.0
  /// - 60~69: 1.0
  /// - < 60: 0.0
  standard4('标准 4.0 阶梯制'),

  /// 北京大学 4.0 制（平滑曲线）：
  /// - 4.0 - 3 * (100 - X)^2 / 1600 (X in [60, 100])
  pku4('北大 4.0 曲线制'),

  /// WES 4.0 制（中国高校成绩单换算）：
  /// - 85~100: 4.0
  /// - 75~84: 3.0
  /// - 60~74: 2.0
  /// - < 60: 0.0
  wes4('WES 4.0 制');

  GpaAlgorithm(this.label);
  final String label;
}

/// 成绩与绩点统计汇总结果。
class GpaSummary {
  const GpaSummary({
    required this.gpa,
    required this.weightedAverage,
    required this.totalCredits,
    required this.passedCredits,
    required this.courseCount,
    required this.failedCoursesCount,
  });

  /// 平均绩点 GPA（如 3.65）
  final double gpa;

  /// 加权平均成绩（百分制，如 86.8）
  final double weightedAverage;

  /// 修读总学分
  final double totalCredits;

  /// 已通过学分
  final double passedCredits;

  /// 修读课程门数
  final int courseCount;

  /// 未及格（需补考/重修）门数
  final int failedCoursesCount;
}

/// GPA 与均分计算引擎。
class GpaCalculator {
  const GpaCalculator();

  /// 计算给定成绩列表的 GPA 与学分汇总
  static GpaSummary calculate({
    required List<GradeItem> grades,
    GpaAlgorithm algorithm = GpaAlgorithm.hbu5,
  }) {
    if (grades.isEmpty) {
      return const GpaSummary(
        gpa: 0,
        weightedAverage: 0,
        totalCredits: 0,
        passedCredits: 0,
        courseCount: 0,
        failedCoursesCount: 0,
      );
    }

    var totalCredits = 0.0;
    var passedCredits = 0.0;
    var totalWeightedPoints = 0.0;
    var gpaCredits = 0.0;
    var totalWeightedScore = 0.0;
    var scoredCredits = 0.0;
    var passedCount = 0;
    var failedCount = 0;

    for (final item in grades) {
      final credit = item.credit;
      if (!item.isPassed) {
        failedCount++;
        // 不及格及曾经不及格的挂科记录不计入总学分、加权均分与 GPA
        continue;
      }

      passedCount++;
      totalCredits += credit;
      passedCredits += credit;

      final numericScore = item.score ?? parseScore(item.rawScore);
      totalWeightedScore += numericScore * credit;
      scoredCredits += credit;

      if (item.countsInGpa) {
        final point = (algorithm == GpaAlgorithm.hbu5 && item.gradePoint > 0)
            ? item.gradePoint
            : calculatePointForRaw(
                item.rawScore,
                algorithm,
                numericScore: numericScore,
              );
        totalWeightedPoints += point * credit;
        gpaCredits += credit;
      }
    }

    final gpa = gpaCredits > 0 ? (totalWeightedPoints / gpaCredits) : 0.0;
    final weightedAverage =
        scoredCredits > 0 ? (totalWeightedScore / scoredCredits) : 0.0;

    return GpaSummary(
      gpa: double.parse(gpa.toStringAsFixed(2)),
      weightedAverage: double.parse(weightedAverage.toStringAsFixed(1)),
      totalCredits: totalCredits,
      passedCredits: passedCredits,
      courseCount: passedCount,
      failedCoursesCount: failedCount,
    );
  }

  /// 将文字等第或字符串成绩转换为百分制数值
  static double parseScore(String raw) {
    final trimmed = raw.trim();
    final directVal = double.tryParse(trimmed);
    if (directVal != null) return directVal;

    // 常见等第成绩换算（先判定未通过/不及格状态，再匹配及格/通过）
    if (trimmed.contains('未通过') ||
        trimmed.contains('缺考') ||
        trimmed.contains('作弊') ||
        trimmed.contains('违纪') ||
        trimmed.contains('取消')) {
      return 0;
    }
    if (trimmed.contains('不及格') ||
        trimmed.contains('不合格') ||
        trimmed.toUpperCase() == 'F') {
      return 50;
    }
    if (trimmed.contains('优') || trimmed.contains('A')) return 95;
    if (trimmed.contains('良') || trimmed.contains('B')) return 85;
    if (trimmed.contains('中') || trimmed.contains('C')) return 75;
    if (trimmed.contains('及格') || trimmed.contains('D')) return 65;
    if (trimmed.contains('合格') || trimmed.contains('通过')) return 80;

    return 60;
  }

  /// 根据原始成绩文本（含数值或等级制「优/良/中/及格/不及格」）计算单门课程绩点
  static double calculatePointForRaw(
    String rawScore,
    GpaAlgorithm algorithm, {
    double? numericScore,
  }) {
    final trimmed = rawScore.trim();
    final directNum = double.tryParse(trimmed);
    if (directNum != null) {
      return calculatePoint(directNum, algorithm);
    }

    if (algorithm == GpaAlgorithm.hbu5) {
      if (trimmed.contains('不及格') ||
          trimmed.contains('不合格') ||
          trimmed.contains('未通过') ||
          trimmed.contains('缺考') ||
          trimmed.contains('作弊') ||
          trimmed.contains('违纪') ||
          trimmed.contains('取消') ||
          trimmed.toUpperCase() == 'F') {
        return 0;
      }
      if (trimmed.contains('优')) return 4.5;
      if (trimmed.contains('良')) return 3.5;
      if (trimmed.contains('中')) return 2.5;
      if (trimmed.contains('及格') ||
          trimmed.contains('合格') ||
          trimmed.contains('通过')) {
        return 1;
      }
    }

    return calculatePoint(numericScore ?? parseScore(trimmed), algorithm);
  }

  /// 计算单门课程的绩点（百分制数值输入）
  static double calculatePoint(double score, GpaAlgorithm algorithm) {
    if (score < 60) return 0;

    switch (algorithm) {
      case GpaAlgorithm.hbu5:
        final floored = score.floor();
        if (floored < 65) {
          return double.parse((1 + (floored - 60) * 0.2).toStringAsFixed(2));
        }
        if (floored < 95) {
          return double.parse((2 + (floored - 65) * 0.1).toStringAsFixed(2));
        }
        return 5;

      case GpaAlgorithm.standard4:
        if (score >= 90) return 4;
        if (score >= 80) return 3;
        if (score >= 70) return 2;
        return 1;

      case GpaAlgorithm.pku4:
        final delta = 100 - score;
        final point = 4 - 3 * (delta * delta) / 1600;
        return math.min(4, math.max(0, point));

      case GpaAlgorithm.wes4:
        if (score >= 85) return 4;
        if (score >= 75) return 3;
        return 2;
    }
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiori/core/calendar/semester_week.dart';

void main() {
  group('SemesterWeekHelper 当前教学周自动识别测试', () {
    test('从 URP 校历头部准确提取当前教学周', () {
      const header = '2026-2027 秋 第14周 星期二 欢迎您，赵睿哲';
      expect(SemesterWeekHelper.extractTeachingWeek(header), 14);
      expect(
        SemesterWeekHelper.extractTeachingWeek('课程时间：第1-16周 不应误判'),
        isNull,
      );
    });

    test('根据参考日期和教学周反推第 1 周周一并跨周顺延', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{});
      final prefs = await SharedPreferences.getInstance();

      // 2026-12-01 是星期二，校历为第 14 周 -> 第 1 周周一为 2026-08-31
      final start = SemesterWeekHelper.saveObservedWeek(
        prefs,
        14,
        referenceDate: DateTime(2026, 12),
      );
      expect(start, DateTime(2026, 8, 31));

      // 次周周一（2026-12-07）自动顺延到第 15 周
      expect(
        SemesterWeekHelper.resolveCurrentWeek(
          prefs,
          now: DateTime(2026, 12, 7),
        ),
        15,
      );
    });
  });
}

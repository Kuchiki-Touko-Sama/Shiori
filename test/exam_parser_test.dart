import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/parsers/exam_parser.dart';

void main() {
  group('ExamParser 考试安排解析测试', () {
    const parser = ExamParser();

    test('解析典型 URP 考试安排表格 HTML', () {
      const sampleHtml = '''
      <html>
        <body>
          <table id="user">
            <tr>
              <td>序号</td><td>课程名称</td><td>考试时间</td><td>考试地点</td><td>座位号</td><td>形式</td>
            </tr>
            <tr>
              <td>1</td>
              <td>大学英语(三)</td>
              <td>2026-11-20 09:00 - 11:00</td>
              <td>七教 301</td>
              <td>28</td>
              <td>期末考试</td>
            </tr>
            <tr>
              <td>2</td>
              <td>高等数学(上)</td>
              <td>2026-11-25 14:30 - 16:30</td>
              <td>二教 105</td>
              <td>12</td>
              <td>期末考试</td>
            </tr>
          </table>
        </body>
      </html>
      ''';

      final exams = parser.parse(sampleHtml);
      expect(exams.length, 2);

      final english = exams.first;
      expect(english.courseName, '大学英语(三)');
      expect(english.location, '七教 301');
      expect(english.seatNumber, '28');
      expect(english.examDate, '2026-11-20');
      expect(english.parsedDateTime, isNotNull);
      expect(english.parsedDateTime!.hour, 9);

      final math = exams[1];
      expect(math.courseName, '高等数学(上)');
      expect(math.seatNumber, '12');
      expect(math.parsedDateTime!.hour, 14);
      expect(math.parsedDateTime!.minute, 30);
    });

    test('解析新版 URP 考试时间轴卡片 HTML（含空表格且已考完科目）', () {
      const timelineHtml = '''
      <html>
        <body>
          <div>考试时间轴</div>
          <div class="timeline-container">
            <div class="timeline-item">
              <div class="timeline-info">20261123</div>
              <div class="widget-box">
                <div class="widget-header">
                  <h5 class="widget-title">(1323S04008-01) 智能仪表与工业总线</h5>
                </div>
                <div class="widget-body">
                  <div class="widget-main">
                    <div>考试名称：第13周结课考试</div>
                    <div>考试时间：13周 2026-11-23 星期一 15:00-16:30</div>
                    <div>地点：七一路校区 七一路校区A2座 A2二阶</div>
                    <div>座位号：</div>
                    <div>准考证号：</div>
                  </div>
                </div>
              </div>
            </div>
          </div>
          <table>
            <tr><th>序号</th><th>课程号</th><th>课程名</th><th>考试名称</th><th>考试时间</th></tr>
          </table>
        </body>
      </html>
      ''';

      final exams = parser.parse(timelineHtml);
      expect(exams, hasLength(1));
      final exam = exams.first;
      expect(exam.courseName, '智能仪表与工业总线');
      expect(exam.examType, '第13周结课考试');
      expect(exam.examDate, '2026-11-23');
      expect(exam.examTime, '13周 2026-11-23 星期一 15:00-16:30');
      expect(exam.location, '七一路校区 七一路校区A2座 A2二阶');
      expect(exam.seatNumber, isEmpty);
      expect(exam.parsedDateTime, DateTime(2026, 11, 23, 15));
      expect(exam.isFinished, isTrue);
    });

    test('解析标签与值换行的 Ace Admin 嵌套 widget-box 时间轴卡片（含全角括号与空座位号）', () {
      const splitTagHtml = '''
      <html>
        <body>
          <div class="widget-box">
            <div class="widget-header"><h5>考试时间轴</h5></div>
            <div class="widget-body">
              <div class="timeline-container">
                <div class="timeline-item">
                  <div class="timeline-info">20261123</div>
                  <div class="widget-box">
                    <div class="widget-header">
                      <h5>（1323S04008-01）智能仪表与工业总线</h5>
                    </div>
                    <div class="widget-body">
                      <div class="widget-main">
                        <div><span>考试名称：</span><span>第13周结课考试</span></div>
                        <div>
                          <span>考试时间：</span>
                          <span>13周 2026-11-23 星期一 15:00-16:30</span>
                        </div>
                        <div>
                          <span>地点：</span>
                          <span>七一路校区 七一路校区A2座 A2二阶</span>
                        </div>
                        <div><span>座位号：</span></div>
                        <div><span>准考证号：</span></div>
                      </div>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          </div>
        </body>
      </html>
      ''';

      final exams = parser.parse(splitTagHtml);
      expect(exams, hasLength(1));
      final exam = exams.first;
      expect(exam.courseName, '智能仪表与工业总线');
      expect(exam.examType, '第13周结课考试');
      expect(exam.examDate, '2026-11-23');
      expect(exam.location, '七一路校区 七一路校区A2座 A2二阶');
      expect(exam.seatNumber, isEmpty);
      expect(exam.isFinished, isTrue);
    });

    test('解析教务系统真实 HTML：考试名称与考试时间同行、时间字段多行折行及含 nbsp', () {
      const liveCapturedHtml = '''
      <html>
        <body>
          <div id="timeline-1">
            <div class="timeline-container">
              <div class="timeline-label">
                <span class="label label-primary"><b>2026-2027学年秋(三学期) </b></span>
              </div>
              <div class="timeline-items">
                <div class="timeline-item clearfix">
                  <div class="timeline-info">
                    <font size="1" color="blue">20261123</font>
                  </div>
                  <div class="widget-box widget-color-grey">
                    <div class="widget-header widget-header-small">
                      <h5 class="widget-title smaller">
                        （1323S04008-01）智能仪表与工业总线
                      </h5>
                    </div>
                    <div class="widget-body">
                      <div class="widget-main">
                        考试名称:&nbsp;第13周结课考试 考试时间:&nbsp;
                        
                          13周&nbsp;
                        
                        2026-11-23
                        &nbsp;
                        星期一
                        &nbsp;15:00-16:30
                        地点:&nbsp;七一路校区&nbsp;七一路校区A2座&nbsp;A2二阶
                        座位号:&nbsp; 准考证号:&nbsp;
                      </div>
                    </div>
                  </div>
                </div>
              </div>
            </div>
          </div>
          <table><thead><tr><th>序号</th><th>课程号</th></tr></thead><tbody></tbody></table>
        </body>
      </html>
      ''';

      final exams = parser.parse(liveCapturedHtml);
      expect(exams, hasLength(1));
      final exam = exams.first;
      expect(exam.courseName, '智能仪表与工业总线');
      expect(exam.examType, '第13周结课考试');
      expect(exam.examDate, '2026-11-23');
      expect(exam.examTime, '13周 2026-11-23 星期一 15:00-16:30');
      expect(exam.location, '七一路校区 七一路校区A2座 A2二阶');
      expect(exam.seatNumber, isEmpty);
      expect(exam.parsedDateTime, DateTime(2026, 11, 23, 15));
      expect(exam.isFinished, isTrue);
    });
  });
}

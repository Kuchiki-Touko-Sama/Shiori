import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/features/auth/auth_flow_state.dart';

void main() {
  group('HbuAuthClassifier 河北大学复杂登录链路识别测试', () {
    test('直连首次 CAS 认证页识别为 casPrimary', () {
      final analysis = HbuAuthClassifier.classify(
        currentUri: Uri.parse(
          'https://cas.hbu.edu.cn/lyuapServer/login?service=https://eportal.hbu.edu.cn/shiro-cas',
        ),
        pageTitle: '统一身份认证平台-认证中心',
        bodyText: '请输入您的账号 请输入密码 请输入算术答案 记住密码 3天免登录 短信登录',
        hasPasswordInput: true,
      );

      expect(analysis.stage, AuthFlowStage.casPrimary);
      expect(analysis.isWebVpnProxied, isFalse);
    });

    test('WebVPN 代理下的 CAS 页面准确解包并识别为 casPrimary', () {
      final analysis = HbuAuthClassifier.classify(
        currentUri: Uri.parse(
          'https://v.hbu.cn/https/77726476706e69737468656265737421f3f652d22f327d1e7b0c9ce29b5b/lyuapServer/login?service=https%3A%2F%2Fv.hbu.cn%2Flogin%3Fcas_login%3Dtrue',
        ),
        pageTitle: '统一身份认证平台-认证中心',
        hasPasswordInput: true,
      );

      expect(analysis.stage, AuthFlowStage.casPrimary);
      expect(analysis.isWebVpnProxied, isTrue);
      expect(analysis.capturedHost, 'cas.hbu.edu.cn');
      expect(analysis.capturedScheme, 'https');
    });

    test('WebVPN 网关登录页识别为 webVpnGate', () {
      final analysis = HbuAuthClassifier.classify(
        currentUri: Uri.parse('https://v.hbu.cn/login'),
        pageTitle: 'WEBVPN资源访问系统',
        bodyText: 'CAS统一认证（推荐） 统一认证（CAS登录业务系统）',
        hasWebVpnCasButton: true,
      );

      expect(analysis.stage, AuthFlowStage.webVpnGate);
      expect(analysis.isWebVpnProxied, isFalse);
    });

    test('WebVPN 登录成功后的门户首页识别为 webVpnPortalHome', () {
      final analysis = HbuAuthClassifier.classify(
        currentUri: Uri.parse('https://v.hbu.cn/'),
        pageTitle: 'WEBVPN资源访问系统',
        bodyText: '我的收藏 常用校内资源 教务系统 退出登录',
      );

      expect(analysis.stage, AuthFlowStage.webVpnPortalHome);
      expect(analysis.isWebVpnProxied, isFalse);
    });

    test('CAS TWOVERIFY 跳转的 /loginAgain 识别为 casMfaSms', () {
      final analysis = HbuAuthClassifier.classify(
        currentUri: Uri.parse('https://cas.hbu.edu.cn/loginAgain'),
        pageTitle: '统一身份认证平台',
        bodyText: '异地登录提示 获取验证码',
      );

      expect(analysis.stage, AuthFlowStage.casMfaSms);
      expect(analysis.isWebVpnProxied, isFalse);
    });

    test('extractCasServiceParam 从 WebVPN 代理的 CAS 地址提取原始 service', () {
      final uri = Uri.parse(
        'https://v.hbu.cn/https/77726476706e69737468656265737421f3f652d22f327d1e7b0c9ce29b5b/lyuapServer/login?service=http%3A%2F%2Fzhjw.hbu.cn%2Fj_spring_cas_security_check',
      );
      final analysis = HbuAuthClassifier.classify(currentUri: uri);
      final service = HbuAuthDomScripts.extractCasServiceParam(
        ordinaryUri: analysis.ordinaryUri,
        currentUri: uri,
      );
      expect(service, 'http://zhjw.hbu.cn/j_spring_cas_security_check');
    });

    test('融合门户含「我的课表」和姓名时绝不误判为 URP，且准确提取学号姓名', () {
      final analysis = HbuAuthClassifier.classify(
        currentUri: Uri.parse('https://eportal.hbu.edu.cn/#/index56'),
        pageTitle: '河北大学融合门户',
        bodyText: '''
          河北大学 融合门户 晚上好，赵睿哲
          学号：20231806007
          姓名：赵睿哲
          我的课表
          教学管理 教务系统学生端
        ''',
        hasPortalAppItem: true,
      );

      expect(analysis.stage, AuthFlowStage.eportal);
      expect(analysis.studentId, '20231806007');
      expect(analysis.displayName, '赵睿哲');
    });

    test('二次 CAS 手机短信验证码阶段识别为 casMfaSms', () {
      final analysis = HbuAuthClassifier.classify(
        currentUri: Uri.parse(
          'https://v.hbu.cn/https/77726476706e69737468656265737421f3f652d22f327d1e7b0c9ce29b5b/lyuapServer/login',
        ),
        pageTitle: '统一身份认证平台-安全验证',
        bodyText: '安全验证 请输入短信验证码 获取验证码',
        hasVisibleSmsInput: true,
      );

      expect(analysis.stage, AuthFlowStage.casMfaSms);
      expect(analysis.isWebVpnProxied, isTrue);
    });

    test('WebVPN 代理下的真实 URP 首页准确识别为 urpReady 并提取 https 协议与姓名', () {
      final analysis = HbuAuthClassifier.classify(
        currentUri: Uri.parse(
          'https://v.hbu.cn/https/77726476706e69737468656265737421eaff4b8b69386a45300b87/index',
        ),
        pageTitle: 'URP综合教务系统首页',
        bodyText: '''
          URP高校教务管理系统
          2026-2027 秋 第14周 星期二
          欢迎您， 赵睿哲
          学业信息 已修读课程门数 97 绩点成绩 2.46
          我的待办任务 1 主修/辅修方案管理
        ''',
      );

      expect(analysis.stage, AuthFlowStage.urpReady);
      expect(analysis.isWebVpnProxied, isTrue);
      expect(analysis.capturedHost, 'zhjw.hbu.cn');
      expect(analysis.capturedScheme, 'https');
      expect(
        analysis.capturedSegment,
        '77726476706e69737468656265737421eaff4b8b69386a45300b87',
      );
      expect(analysis.displayName, '赵睿哲');
    });

    test('直连模式下的真实 URP 首页识别为 urpReady 且 isWebVpnProxied 为 false', () {
      final analysis = HbuAuthClassifier.classify(
        currentUri: Uri.parse('http://zhjw.hbu.cn/index'),
        pageTitle: 'URP高校教务管理系统',
        bodyText: '欢迎您，赵睿哲 我的待办任务 1',
      );

      expect(analysis.stage, AuthFlowStage.urpReady);
      expect(analysis.isWebVpnProxied, isFalse);
    });
  });
}

import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/core/network/webview_cookie_bridge.dart';

class _FakeWebViewCookieTransport implements WebViewCookieTransport {
  _FakeWebViewCookieTransport(this.cookiesByUrl);

  final Map<String, String> cookiesByUrl;
  final List<({Uri url, String header})> setCookieCalls =
      <({Uri url, String header})>[];
  bool flushed = false;
  bool clearedSession = false;
  bool clearedAll = false;

  @override
  Future<String?> getCookies(Uri url) async => cookiesByUrl[url.toString()];

  @override
  Future<void> setCookie(Uri url, String cookieHeader) async {
    setCookieCalls.add((url: url, header: cookieHeader));
  }

  @override
  Future<void> flush() async {
    flushed = true;
  }

  @override
  Future<bool> clearSessionCookies() async {
    clearedSession = true;
    return true;
  }

  @override
  Future<bool> clearAllCookies() async {
    clearedAll = true;
    return true;
  }
}

void main() {
  group('WebViewCookieBridge 无损解析与按域隔离测试', () {
    test('parseCookieHeader 保留值内部及末尾的等号（修复 Base64 截断 Bug）', () {
      const raw =
          'wengine_vpn_ticketv_hbu_cn=abCD12==; CASTGC=TGT-99=xyz=1==; webvpn_user=20231806007';

      final cookies = WebViewCookieBridge.parseCookieHeader(
        raw,
        domain: 'v.hbu.cn',
      );

      expect(cookies, hasLength(3));
      expect(cookies[0].name, 'wengine_vpn_ticketv_hbu_cn');
      expect(cookies[0].value, 'abCD12==');
      expect(cookies[1].name, 'CASTGC');
      expect(cookies[1].value, 'TGT-99=xyz=1==');
      expect(cookies[2].name, 'webvpn_user');
      expect(cookies[2].value, '20231806007');
    });

    test('syncToCookieJar 强制刷盘、按域隔离且不跨域污染', () async {
      final transport = _FakeWebViewCookieTransport({
        'https://v.hbu.cn/':
            'wengine_vpn_ticketv_hbu_cn=vpn_tok==; webvpn_user=20231806007',
        'https://cas.hbu.edu.cn/': 'route=cas_route_1',
        'https://cas.hbu.edu.cn/lyuapServer/':
            'route=cas_route_1; CASTGC=TGT-abc-xyz==',
        'https://zhjw.hbu.cn/': 'JSESSIONID=urp_sess_999',
      });
      final bridge = WebViewCookieBridge(transport: transport);
      final jar = CookieJar();

      final result = await bridge.syncToCookieJar(
        cookieJar: jar,
        activePageUri: Uri.parse(
          'https://v.hbu.cn/https/77726476706e69737468656265737421eaff4b8b69386a45300b87/index',
        ),
      );

      expect(transport.flushed, isTrue);
      expect(result.extractedUsername, '20231806007');
      expect(result.hasVpnTicket, isTrue);
      expect(result.hasUrpSession, isTrue);

      final vpnCookies = await jar.loadForRequest(Uri.parse('https://v.hbu.cn/'));
      expect(vpnCookies.map((c) => c.name), contains('wengine_vpn_ticketv_hbu_cn'));
      expect(vpnCookies.map((c) => c.name), isNot(contains('JSESSIONID')));

      final zhjwCookies =
          await jar.loadForRequest(Uri.parse('https://zhjw.hbu.cn/'));
      expect(zhjwCookies.map((c) => c.name), contains('JSESSIONID'));
      // 严禁把 v.hbu.cn Cookie 污染写入 zhjw.hbu.cn
      expect(
        zhjwCookies.map((c) => c.name),
        isNot(contains('wengine_vpn_ticketv_hbu_cn')),
      );

      final casRoot =
          await jar.loadForRequest(Uri.parse('https://cas.hbu.edu.cn/'));
      expect(casRoot.map((c) => c.name), contains('route'));

      final casLyuap = await jar.loadForRequest(
        Uri.parse('https://cas.hbu.edu.cn/lyuapServer/login'),
      );
      final tgt = casLyuap.firstWhere((c) => c.name == 'CASTGC');
      expect(tgt.value, 'TGT-abc-xyz==');
      expect(tgt.maxAge, 259200);
    });

    test('syncFromCookieJar 反向回写 CookieJar 到 WebView 并为无过期 CASTGC 延长 3 天 Max-Age',
        () async {
      final transport = _FakeWebViewCookieTransport(<String, String>{});
      final bridge = WebViewCookieBridge(transport: transport);
      final jar = CookieJar();

      await jar.saveFromResponse(
        Uri.parse('https://cas.hbu.edu.cn/lyuapServer/'),
        [
          Cookie('CASTGC', 'TGT-3day-persist')
            ..domain = 'cas.hbu.edu.cn'
            ..path = '/lyuapServer',
        ],
      );
      await jar.saveFromResponse(
        Uri.parse('https://v.hbu.cn/'),
        [
          Cookie('wengine_vpn_ticketv_hbu_cn', 'vpn_fresh_999')
            ..domain = 'v.hbu.cn'
            ..path = '/'
            ..httpOnly = true,
        ],
      );

      final count = await bridge.syncFromCookieJar(cookieJar: jar);
      expect(count, greaterThanOrEqualTo(2));
      expect(transport.flushed, isTrue);

      final casSet = transport.setCookieCalls.firstWhere(
        (c) => c.header.startsWith('CASTGC='),
      );
      expect(casSet.header, contains('Max-Age=259200'));
      expect(casSet.header, contains('Secure'));

      final vpnSet = transport.setCookieCalls.firstWhere(
        (c) => c.header.startsWith('wengine_vpn_ticketv_hbu_cn='),
      );
      expect(vpnSet.header, contains('HttpOnly'));
    });

    test('expireCasTickets 主动失效 CASTGC 与 session Cookie', () async {
      final transport = _FakeWebViewCookieTransport(<String, String>{});
      final bridge = WebViewCookieBridge(transport: transport);

      await bridge.expireCasTickets();
      expect(transport.flushed, isTrue);
      expect(
        transport.setCookieCalls.any(
          (c) => c.header.contains('CASTGC=;') && c.header.contains('Max-Age=0'),
        ),
        isTrue,
      );
    });
  });
}

import 'dart:io' as io;

import 'package:cookie_jar/cookie_jar.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 底层 WebView Cookie 存储访问通道抽象（便于原生实现与单元测试替换）。
abstract interface class WebViewCookieTransport {
  /// 读取指定 [url] 命中的所有 Cookie 原始请求头字符串（`k1=v1; k2=v2`）。
  Future<String?> getCookies(Uri url);

  /// 向指定 [url] 写入一条 Set-Cookie 规则字符串。
  Future<void> setCookie(Uri url, String cookieHeader);

  /// 将内存中的 WebView Cookie 立即刷写到磁盘。
  Future<void> flush();

  /// 仅清除无过期时间的会话 Cookie，保留持久化设备信任 Cookie（如 3 天免登录）。
  Future<bool> clearSessionCookies();

  /// 清空全部 WebView Cookie（切换账号或彻底重置时使用）。
  Future<bool> clearAllCookies();
}

/// 基于 Android 原生 `android.webkit.CookieManager` 的无损通道实现。
///
/// 绕开 `webview_flutter_android` 中 `cookie.split('=').last` 截断含 `=` 号
/// Cookie 值（如 Base64 令牌）的已知缺陷，并支持 `flush()` 强制落盘。
class MethodChannelWebViewCookieTransport implements WebViewCookieTransport {
  MethodChannelWebViewCookieTransport({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(_channelName);

  static const String _channelName = 'dev.shiori.shiori/webview_cookies';

  final MethodChannel _channel;

  bool get _isAndroidSupported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Future<String?> getCookies(Uri url) async {
    if (!_isAndroidSupported) return null;
    try {
      return await _channel.invokeMethod<String>(
        'getCookies',
        <String, dynamic>{'url': url.toString()},
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  @override
  Future<void> setCookie(Uri url, String cookieHeader) async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<void>(
        'setCookie',
        <String, dynamic>{
          'url': url.toString(),
          'cookie': cookieHeader,
        },
      );
    } on MissingPluginException {
      // 测试或非 Android 宿主环境安全跳过
    } on PlatformException {
      // 忽略异常避免阻断主流程
    }
  }

  @override
  Future<void> flush() async {
    if (!_isAndroidSupported) return;
    try {
      await _channel.invokeMethod<void>('flush');
    } on MissingPluginException {
      // ignore
    } on PlatformException {
      // ignore
    }
  }

  @override
  Future<bool> clearSessionCookies() async {
    if (!_isAndroidSupported) return false;
    try {
      final result = await _channel.invokeMethod<bool>('clearSessionCookies');
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> clearAllCookies() async {
    if (!_isAndroidSupported) return false;
    try {
      final result = await _channel.invokeMethod<bool>('clearAllCookies');
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}

/// WebView Cookie 同步结果摘要（不含敏感凭证值）。
class WebViewCookieSyncResult {
  const WebViewCookieSyncResult({
    required this.totalSynced,
    required this.cookiesByHost,
    this.extractedUsername,
  });

  final int totalSynced;
  final Map<String, List<String>> cookiesByHost;
  final String? extractedUsername;

  bool get hasVpnTicket =>
      cookiesByHost['v.hbu.cn']?.any(
        (n) =>
            n.toLowerCase().contains('wengine_vpn_ticket') ||
            n.toLowerCase().contains('wrdvpn'),
      ) ??
      false;

  bool get hasUrpSession =>
      (cookiesByHost['zhjw.hbu.cn']?.any(
            (n) => n.toLowerCase().contains('jsessionid'),
          ) ??
          false) ||
      hasVpnTicket;
}

/// 负责在 WebView 与原生 [CookieJar] 之间执行按域隔离、无损解析的 Cookie 桥接。
class WebViewCookieBridge {
  WebViewCookieBridge({WebViewCookieTransport? transport})
      : _transport = transport ?? MethodChannelWebViewCookieTransport();

  final WebViewCookieTransport _transport;

  /// 河北大学认证与教务链路涉及的权威目标点（按域与子路径严格区分）。
  static final List<({Uri uri, String path, bool dedupeByOrigin})>
      authoritativeTargets = <({Uri uri, String path, bool dedupeByOrigin})>[
    (uri: Uri.parse('https://v.hbu.cn/'), path: '/', dedupeByOrigin: false),
    (
      uri: Uri.parse('https://v.hbu.cn/login'),
      path: '/',
      dedupeByOrigin: true,
    ),
    (
      uri: Uri.parse('https://cas.hbu.edu.cn/'),
      path: '/',
      dedupeByOrigin: false,
    ),
    (
      uri: Uri.parse('https://cas.hbu.edu.cn/lyuapServer/'),
      path: '/lyuapServer',
      dedupeByOrigin: true,
    ),
    (
      uri: Uri.parse('https://eportal.hbu.edu.cn/'),
      path: '/',
      dedupeByOrigin: false,
    ),
    (
      uri: Uri.parse('https://zhjw.hbu.cn/'),
      path: '/',
      dedupeByOrigin: false,
    ),
    (
      uri: Uri.parse('http://zhjw.hbu.cn/'),
      path: '/',
      dedupeByOrigin: true,
    ),
  ];

  /// 反向回写 (`CookieJar -> WebView`) 的标准源站目标。
  static final List<Uri> syncBackTargets = <Uri>[
    Uri.parse('https://v.hbu.cn/'),
    Uri.parse('https://cas.hbu.edu.cn/'),
    Uri.parse('https://cas.hbu.edu.cn/lyuapServer/'),
    Uri.parse('https://eportal.hbu.edu.cn/'),
    Uri.parse('https://zhjw.hbu.cn/'),
    Uri.parse('http://zhjw.hbu.cn/'),
  ];

  /// 无损解析浏览器原始 `Cookie` 串（`k1=v1; k2=v2=with=equals`）。
  ///
  /// 使用首个 `=` 的索引拆分键值，完整保留值内部或结尾的 `=` 号（如 Base64 填充符）。
  static List<io.Cookie> parseCookieHeader(
    String? rawHeader, {
    String? domain,
    String path = '/',
  }) {
    if (rawHeader == null || rawHeader.trim().isEmpty) {
      return const <io.Cookie>[];
    }

    final cookies = <io.Cookie>[];
    final seenNames = <String>{};

    for (final rawPair in rawHeader.split(';')) {
      final pair = rawPair.trim();
      if (pair.isEmpty) continue;

      final eqIdx = pair.indexOf('=');
      if (eqIdx <= 0) continue;

      final name = pair.substring(0, eqIdx).trim();
      final value = pair.substring(eqIdx + 1).trim();
      if (name.isEmpty || !seenNames.add(name)) continue;

      final cookie = _buildSafeCookie(name, value, domain: domain, path: path);
      if (cookie != null) {
        cookies.add(cookie);
      }
    }

    return cookies;
  }

  static io.Cookie? _buildSafeCookie(
    String name,
    String value, {
    String? domain,
    String path = '/',
  }) {
    try {
      final cookie = io.Cookie(name, value)..path = path;
      if (domain != null && domain.isNotEmpty) {
        cookie.domain = domain;
      }
      return cookie;
    } on FormatException {
      // 某些服务端 Cookie 值若未加引号但含特殊字符，尝试剥离首尾双引号或兜底解析
      try {
        final parsed = io.Cookie.fromSetCookieValue('$name=$value')
          ..path = path;
        if (domain != null && domain.isNotEmpty) {
          parsed.domain = domain;
        }
        return parsed;
      } on FormatException {
        return null;
      }
    }
  }

  /// 将 WebView 中各权威域的 Cookie 无损写入 [cookieJar]，并强制刷盘保留设备信任票据。
  Future<WebViewCookieSyncResult> syncToCookieJar({
    required CookieJar cookieJar,
    Uri? activePageUri,
  }) async {
    await _transport.flush();

    var totalSynced = 0;
    final cookiesByHost = <String, List<String>>{};
    final seenNamesByHost = <String, Set<String>>{};
    String? extractedUsername;

    Future<void> collectFor({
      required Uri uri,
      required String path,
      required bool dedupeWithHost,
    }) async {
      final raw = await _transport.getCookies(uri);
      if (raw == null || raw.trim().isEmpty) return;

      final host = uri.host.toLowerCase();
      final hostSeen = seenNamesByHost.putIfAbsent(host, () => <String>{});
      final parsed = parseCookieHeader(raw, domain: host, path: path);
      final toSave = <io.Cookie>[];

      for (final c in parsed) {
        if (dedupeWithHost && hostSeen.contains(c.name)) {
          continue;
        }
        hostSeen.add(c.name);
        if ((c.name == 'CASTGC' || c.name == 'session') &&
            host.contains('cas.hbu.edu.cn') &&
            c.expires == null &&
            (c.maxAge == null || c.maxAge! <= 0)) {
          // CAS 前端未设置 Max-Age，落盘时补齐 3 天有效期以确保持久保存
          c.maxAge = 259200;
        }
        toSave.add(c);

        final lower = c.name.toLowerCase();
        if (extractedUsername == null &&
            (lower == 'webvpn_user' ||
                lower == 'username' ||
                lower == 'user') &&
            c.value.isNotEmpty) {
          extractedUsername = _safeDecodeUriComponent(c.value);
        }
      }

      if (toSave.isNotEmpty) {
        await cookieJar.saveFromResponse(uri, toSave);
        totalSynced += toSave.length;
        cookiesByHost
            .putIfAbsent(host, () => <String>[])
            .addAll(toSave.map((c) => c.name));
      }
    }

    for (final target in authoritativeTargets) {
      await collectFor(
        uri: target.uri,
        path: target.path,
        dedupeWithHost: target.dedupeByOrigin,
      );
    }

    // 补充采集当前落地页路径上可能作用域更窄的 Cookie（仅限校内相关域名）
    if (activePageUri != null && _isHbuHost(activePageUri.host)) {
      final path = activePageUri.path.isEmpty ? '/' : activePageUri.path;
      await collectFor(
        uri: activePageUri,
        path: path,
        dedupeWithHost: true,
      );
    }

    return WebViewCookieSyncResult(
      totalSynced: totalSynced,
      cookiesByHost: cookiesByHost,
      extractedUsername: extractedUsername,
    );
  }

  /// 将持久化 [cookieJar] 中的权威域 Cookie 反向回写至 Android WebView，并刷新落盘。
  ///
  /// 解决 `Dio` 运行过程中收到的 `Set-Cookie`（如 WebVPN/URP 续期票据）未能反馈给 WebView，
  /// 以及 CAS `CASTGC` 因服务端前端未设 `Max-Age` 在 WebView 冷重启后被当作会话 Cookie 清理的问题。
  Future<int> syncFromCookieJar({
    required CookieJar cookieJar,
    List<Uri>? targets,
    bool extendCasTgcTtl = true,
  }) async {
    final targetList = targets ?? syncBackTargets;
    var writtenCount = 0;
    final seen = <String>{};

    for (final uri in targetList) {
      final cookies = await cookieJar.loadForRequest(uri);
      if (cookies.isEmpty) continue;

      for (final c in cookies) {
        if (c.name.isEmpty) continue;
        final path = (c.path == null || c.path!.isEmpty) ? '/' : c.path!;
        final dedupeKey = '${uri.host.toLowerCase()}|$path|${c.name}';
        if (!seen.add(dedupeKey)) continue;

        final header = _formatSetCookieHeader(
          c,
          uri: uri,
          path: path,
          extendCasTgcTtl: extendCasTgcTtl,
        );
        await _transport.setCookie(uri, header);
        writtenCount++;
      }
    }

    if (writtenCount > 0) {
      await _transport.flush();
    }
    return writtenCount;
  }

  /// 构造供 `android.webkit.CookieManager.setCookie` 写入的标准 Set-Cookie 规则串。
  static String _formatSetCookieHeader(
    io.Cookie cookie, {
    required Uri uri,
    required String path,
    required bool extendCasTgcTtl,
  }) {
    final parts = <String>[
      '${cookie.name}=${cookie.value}',
      'Path=$path',
    ];
    final domain = cookie.domain?.trim();
    if (domain != null && domain.isNotEmpty) {
      parts.add('Domain=$domain');
    }
    if (cookie.expires != null) {
      parts.add('Expires=${io.HttpDate.format(cookie.expires!)}');
    } else if (cookie.maxAge != null && cookie.maxAge! > 0) {
      parts.add('Max-Age=${cookie.maxAge}');
    } else if (extendCasTgcTtl &&
        cookie.name == 'CASTGC' &&
        uri.host.toLowerCase().contains('cas.hbu.edu.cn')) {
      // 河北大学 CAS JS 前端写入 CASTGC 时不带 Max-Age，但其服务端 tgcTimeout=259200s（3天）
      parts.add('Max-Age=259200');
    }
    if (uri.scheme.toLowerCase() == 'https' || cookie.secure) {
      parts.add('Secure');
    }
    if (cookie.httpOnly) {
      parts.add('HttpOnly');
    }
    return parts.join('; ');
  }

  /// 主动使当前 `CASTGC` 失效（仅在用户主动「退出登录」时调用，会话自然过期绝不调用）。
  Future<void> expireCasTickets() async {
    final targets = <({Uri uri, String path})>[
      (uri: Uri.parse('https://cas.hbu.edu.cn/'), path: '/'),
      (
        uri: Uri.parse('https://cas.hbu.edu.cn/lyuapServer/'),
        path: '/lyuapServer',
      ),
    ];
    for (final t in targets) {
      await _transport.setCookie(
        t.uri,
        'CASTGC=; Path=${t.path}; Max-Age=0; Secure',
      );
      await _transport.setCookie(
        t.uri,
        'session=; Path=${t.path}; Max-Age=0; Secure',
      );
    }
    await _transport.flush();
  }

  /// 仅清除会话级 Cookie（尽量保留 CAS 的「3天免登录」/ 设备信任 Cookie）。
  Future<bool> clearSessionCookies() => _transport.clearSessionCookies();

  /// 清空全部 WebView Cookie（切换账号时使用）。
  Future<bool> clearAllCookies() => _transport.clearAllCookies();

  /// 将内存 Cookie 立即刷写到 WebView 磁盘库。
  Future<void> flush() => _transport.flush();

  static bool _isHbuHost(String host) {
    final lower = host.toLowerCase();
    return lower == 'hbu.cn' ||
        lower.endsWith('.hbu.cn') ||
        lower == 'hbu.edu.cn' ||
        lower.endsWith('.hbu.edu.cn');
  }

  static String _safeDecodeUriComponent(String raw) {
    // 先校验是否存在非法 % 编码序列，避免触发 ArgumentError
    if (RegExp('%(?![0-9A-Fa-f]{2})').hasMatch(raw)) {
      return raw;
    }
    try {
      return Uri.decodeComponent(raw);
    } on FormatException {
      return raw;
    }
  }
}

/// WebView Cookie 桥接器 Provider。
final webViewCookieBridgeProvider = Provider<WebViewCookieBridge>((ref) {
  return WebViewCookieBridge();
});

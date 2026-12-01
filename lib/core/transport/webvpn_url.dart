import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:pointycastle/export.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 从真实 WebVPN 网关动态捕获并核验过的目标站点映射。
class ValidatedWebVpnTarget {
  const ValidatedWebVpnTarget({
    required this.segment,
    this.schemeOverride,
    this.portOverride,
  });

  factory ValidatedWebVpnTarget.fromJson(Map<String, dynamic> json) {
    return ValidatedWebVpnTarget(
      segment: json['segment'] as String? ?? '',
      schemeOverride: json['scheme'] as String?,
      portOverride: (json['port'] as num?)?.toInt(),
    );
  }

  /// WebVPN 路径中的加密主机段（32 位 IV hex + host 密文 hex）。
  final String segment;

  /// 若真实网关使用特定协议（例如 `zhjw.hbu.cn` 实测走 `https`），覆盖调用方协议。
  final String? schemeOverride;

  /// 若真实网关附带显式端口（例如 `8080`），覆盖默认端口。
  final int? portOverride;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'segment': segment,
        if (schemeOverride != null) 'scheme': schemeOverride,
        if (portOverride != null) 'port': portOverride,
      };
}

/// 网瑞达（WRD）WebVPN 加密 URL 改写器。
///
/// WebVPN 网关把内网原始地址改写为如下形态：
///
/// ```text
/// https://{webvpnHost}/{scheme}[-{port}]/{ivHex}{hostCipherHex}/{原始路径}
/// ```
///
/// 密文段由两部分拼接：前 32 个十六进制字符是本次加密使用的 IV，
/// 其后是内网域名经 AES-128-CFB（无填充、小写十六进制）加密的密文。
/// 算法依据开源逆向项目 webvpn-dlut / Get-Web-Address，抓包确认
/// 密钥配对后即可投入使用（见 docs/protocol.md）。
class WebVpnUrlRewriter {
  WebVpnUrlRewriter({
    required this.webvpnHost,
    required this.key,
    required this.iv,
  })  : assert(
          utf8.encode(key).length == 16,
          'AES-128 密钥必须为 16 字节',
        ),
        assert(
          utf8.encode(iv).length == 16,
          'CFB IV 必须为 16 字节',
        );

  /// 河北大学默认改写器。
  ///
  /// 密钥配对已于 2026 年实测抓包核实：
  /// `var __vpn_host_crypt_key = "wrdvpnisthebest!";`
  /// `var __vpn_host_crypt_iv = "wrdvpnisthebest!";`
  factory WebVpnUrlRewriter.hbu() => WebVpnUrlRewriter(
        webvpnHost: hbuWebVpnHost,
        key: legacyKeyIv,
        iv: legacyKeyIv,
      );

  /// WebVPN 网关域名，如 `v.hbu.cn`。
  final String webvpnHost;

  /// AES-128 密钥。网关升级会更换密钥，以抓包结果为准。
  final String key;

  /// CFB 模式 IV，以十六进制明文形式出现在每个改写 URL 的密文段前。
  final String iv;

  /// 早期网关密钥对（key 与 iv 相同）。
  static const String legacyKeyIv = 'wrdvpnisthebest!';

  /// 2023 年之后的密钥对（key 与 iv 相同）。
  static const String currentKeyIv = r'Wxzxvpn2023key@$';

  /// 河北大学 WebVPN 网关。
  static const String hbuWebVpnHost = 'v.hbu.cn';

  static const String _kPrefsKeyTargets = 'webvpn.validated_targets_v1';

  /// 真实网关验证过的主机映射缓存（如 `zhjw.hbu.cn` -> scheme/segment）。
  static final Map<String, ValidatedWebVpnTarget> _validatedTargets =
      <String, ValidatedWebVpnTarget>{};

  static SharedPreferences? _boundPrefs;

  /// 绑定 [SharedPreferences] 并从本地恢复持久化映射，使冷启动 `Dio` 与真机抓包结果一致。
  static void bindPreferences(SharedPreferences prefs) {
    _boundPrefs = prefs;
    hydrateFromPreferences(prefs);
  }

  /// 从 [SharedPreferences] 加载已持久化的目标映射。
  static void hydrateFromPreferences(SharedPreferences prefs) {
    final raw = prefs.getString(_kPrefsKeyTargets);
    if (raw == null || raw.isEmpty) return;
    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        for (final entry in decoded.entries) {
          final value = entry.value;
          if (value is Map<String, dynamic>) {
            final target = ValidatedWebVpnTarget.fromJson(value);
            if (target.segment.isNotEmpty) {
              _validatedTargets[entry.key.toLowerCase()] = target;
            }
          }
        }
      }
    } on FormatException {
      // 损坏数据安全忽略
    }
  }

  static void _persistTargetsIfBound() {
    final prefs = _boundPrefs;
    if (prefs == null) return;
    final payload = <String, dynamic>{
      for (final entry in _validatedTargets.entries)
        entry.key: entry.value.toJson(),
    };
    unawaited(prefs.setString(_kPrefsKeyTargets, jsonEncode(payload)));
  }

  /// 注册权威主机密文段（保持向后兼容，不覆盖请求自身协议）。
  static void registerValidatedSegment(String host, String segment) {
    if (segment.isNotEmpty) {
      final key = host.toLowerCase();
      final existing = _validatedTargets[key];
      _validatedTargets[key] = ValidatedWebVpnTarget(
        segment: segment,
        schemeOverride: existing?.schemeOverride,
        portOverride: existing?.portOverride,
      );
      _persistTargetsIfBound();
    }
  }

  /// 注册完整权威目标（包含真实代理协议，如 `https`）。
  static void registerValidatedTarget(
    String host, {
    required String segment,
    String? scheme,
    int? port,
  }) {
    if (segment.isEmpty) return;
    _validatedTargets[host.toLowerCase()] = ValidatedWebVpnTarget(
      segment: segment,
      schemeOverride: scheme?.toLowerCase(),
      portOverride: port,
    );
    _persistTargetsIfBound();
  }

  /// 从真实 WebVPN URL 自动解析原始主机、协议、端口并持久化注册。
  static Uri? registerFromWebVpnUri(
    Uri webvpnUri, {
    WebVpnUrlRewriter? rewriter,
  }) {
    final seg = extractSegment(webvpnUri);
    if (seg == null) return null;
    final helper = rewriter ?? WebVpnUrlRewriter.hbu();
    try {
      final ordinary = helper.toOrdinary(webvpnUri);
      final defaultPort = ordinary.scheme == 'https' ? 443 : 80;
      registerValidatedTarget(
        ordinary.host,
        segment: seg,
        scheme: ordinary.scheme,
        port: ordinary.port == defaultPort ? null : ordinary.port,
      );
      return ordinary;
    } on FormatException {
      return null;
    }
  }

  /// 获取已注册的主机密文段。
  static String? getValidatedSegment(String host) =>
      _validatedTargets[host.toLowerCase()]?.segment;

  /// 获取已注册的完整权威目标。
  static ValidatedWebVpnTarget? getValidatedTarget(String host) =>
      _validatedTargets[host.toLowerCase()];

  /// 清除缓存（用于测试或彻底切换账号重置）。
  static void clearValidatedSegments({bool clearPersisted = false}) {
    _validatedTargets.clear();
    if (clearPersisted && _boundPrefs != null) {
      unawaited(_boundPrefs!.remove(_kPrefsKeyTargets));
    }
  }

  /// 尝试从 WebVPN URL 中提取密文段（形如 `/http/777264.../` 或 `/https/777264.../`）。
  static String? extractSegment(Uri uri) {
    if (uri.pathSegments.length >= 2) {
      final schemePart = uri.pathSegments[0];
      if (schemePart.startsWith('http')) {
        final seg = uri.pathSegments[1];
        if (seg.length > 32) {
          return seg;
        }
      }
    }
    return null;
  }

  static const int _blockSize = 16;

  late final Uint8List _keyBytes = Uint8List.fromList(utf8.encode(key));
  late final AESEngine _aes = AESEngine()
    ..init(
      true,
      KeyParameter(_keyBytes),
    );

  /// 把原始教务地址改写为通过 WebVPN 访问的地址。
  Uri toWebVpn(Uri url) {
    final rawScheme = url.scheme;
    if (rawScheme != 'http' && rawScheme != 'https') {
      throw ArgumentError.value(url, 'url', '仅支持 http/https 地址');
    }

    final known = _validatedTargets[url.host.toLowerCase()];
    final effectiveScheme = known?.schemeOverride ?? rawScheme;

    // Uri 不记录端口是否显式写出，按 scheme 默认端口判断
    final rawDefaultPort = rawScheme == 'https' ? 443 : 80;
    final hasExplicitPort = url.hasPort && url.port != rawDefaultPort;
    final effectivePort =
        hasExplicitPort ? url.port : known?.portOverride;
    final effectiveDefaultPort = effectiveScheme == 'https' ? 443 : 80;
    final portPart = (effectivePort == null || effectivePort == effectiveDefaultPort)
        ? ''
        : '-$effectivePort';

    // 优先采用从真机 WebView 动态捕获并校验过的权威密文段
    final String segment;
    if (known != null && known.segment.isNotEmpty) {
      segment = known.segment;
    } else {
      final cipherHex = _toHex(
        _cfb128(
          Uint8List.fromList(utf8.encode(url.host)),
          forEncryption: true,
          ivOverride: null,
        ),
      );
      segment = '${_toHex(utf8.encode(iv))}$cipherHex';
    }

    final path = url.path.startsWith('/') ? url.path : '/${url.path}';
    final target =
        'https://$webvpnHost/$effectiveScheme$portPart/$segment$path';
    return url.hasQuery
        ? Uri.parse('$target?${url.query}')
        : Uri.parse(target);
  }

  /// 把 WebVPN 改写地址还原为原始教务地址。
  Uri toOrdinary(Uri webvpnUrl) {
    final segments = webvpnUrl.pathSegments;
    if (segments.length < 2) {
      throw const FormatException('不是合法的 WebVPN 改写地址：缺少密文段');
    }
    final match =
        RegExp(r'^(https?)(?:-(\d+))?$').firstMatch(segments[0]);
    if (match == null) {
      throw const FormatException('无法解析 WebVPN 协议段');
    }
    final scheme = match.group(1)!;
    final port = int.tryParse(match.group(2) ?? '') ?? 0;
    final host = _hostFromSegment(segments[1]);
    final restPath = segments
        .skip(2)
        .map(Uri.decodeComponent)
        .join('/');
    final portPart = port == 0 ? '' : ':$port';
    final target = '$scheme://$host$portPart/$restPath';
    return webvpnUrl.hasQuery
        ? Uri.parse('$target?${webvpnUrl.query}')
        : Uri.parse(target);
  }

  String _hostFromSegment(String segment) {
    if (segment.length <= 32 || segment.length.isOdd) {
      throw const FormatException('密文段长度不合法');
    }
    final ivBytes = _fromHex(segment.substring(0, 32));
    final cipherBytes = _fromHex(segment.substring(32));
    final plain = _cfb128(
      cipherBytes,
      forEncryption: false,
      ivOverride: ivBytes,
    );
    return utf8.decode(plain);
  }

  /// AES-128-CFB（128-bit 反馈，等价 PyCryptodome segment_size=128）。
  ///
  /// CFB 是流式模式，最后一块允许不足 16 字节；反馈寄存器永远保存
  /// 最近 16 字节密文，加密时密文是输出块，解密时密文是输入块。
  Uint8List _cfb128(
    Uint8List data, {
    required bool forEncryption,
    required Uint8List? ivOverride,
  }) {
    final register = Uint8List.fromList(
      ivOverride ?? utf8.encode(iv),
    );
    final out = BytesBuilder(copy: false);
    final keystream = Uint8List(_blockSize);
    for (var offset = 0; offset < data.length; offset += _blockSize) {
      _aes.processBlock(register, 0, keystream, 0);
      final chunkLength = math.min(_blockSize, data.length - offset);
      final chunk = Uint8List(chunkLength);
      for (var i = 0; i < chunkLength; i++) {
        chunk[i] = data[offset + i] ^ keystream[i];
      }
      if (offset + chunkLength < data.length) {
        final feedback = forEncryption
            ? chunk
            : Uint8List.sublistView(
                data,
                offset,
                offset + chunkLength,
              );
        register.setRange(0, _blockSize, feedback);
      }
      out.add(chunk);
    }
    return out.toBytes();
  }

  String _toHex(List<int> bytes) => bytes
      .map((b) => b.toRadixString(16).padLeft(2, '0'))
      .join();

  Uint8List _fromHex(String hex) {
    final bytes = <int>[];
    for (var i = 0; i < hex.length; i += 2) {
      final value = int.tryParse(hex.substring(i, i + 2), radix: 16);
      if (value == null) {
        throw const FormatException('密文段包含非十六进制字符');
      }
      bytes.add(value);
    }
    return Uint8List.fromList(bytes);
  }
}

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// 用户保存的学号与密码凭据。
class UserCredentials {
  const UserCredentials({
    this.username,
    this.password,
    this.rememberPassword = false,
    this.updatedAt,
  });

  /// 学号（与 [studentId] 等价）
  final String? username;

  /// CAS 统一认证密码
  final String? password;

  /// 用户是否开启了「记住密码」
  final bool rememberPassword;

  /// 凭据最近更新时间
  final DateTime? updatedAt;

  String? get studentId => username;

  bool get hasUsername => username != null && username!.trim().isNotEmpty;

  /// 是否包含完整的学号与密码
  bool get hasCredentials =>
      hasUsername && password != null && password!.isNotEmpty;
}

/// 基于系统安全存储（Android Keystore）的安全凭据存储。
class SecretStore {
  SecretStore({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const String _keyUsername = 'auth_username';
  static const String _keyPassword = 'auth_password';
  static const String _keyRemember = 'auth_remember_password';
  static const String _keyUpdatedAt = 'auth_updated_at';

  Future<String?> _safeRead(String key) async {
    try {
      return await _storage.read(key: key);
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }

  Future<void> _safeWrite(String key, String value) async {
    try {
      await _storage.write(key: key, value: value);
    } on PlatformException {
      // Keystore 瞬态异常不导致业务崩溃
    } on MissingPluginException {
      // 测试或不支持平台忽略
    }
  }

  Future<void> _safeDelete(String key) async {
    try {
      await _storage.delete(key: key);
    } on PlatformException {
      // ignore
    } on MissingPluginException {
      // ignore
    }
  }

  /// 保存用户凭据与「记住密码」标记。
  ///
  /// 若 [rememberPassword] 为 false，仅保留学号并清除已保存密码。
  Future<void> saveCredentials({
    required String username,
    required String password,
    bool rememberPassword = true,
  }) async {
    final trimmedUser = username.trim();
    if (trimmedUser.isNotEmpty) {
      await _safeWrite(_keyUsername, trimmedUser);
    }
    if (rememberPassword && password.isNotEmpty) {
      await _safeWrite(_keyPassword, password);
      await _safeWrite(_keyRemember, 'true');
      await _safeWrite(_keyUpdatedAt, DateTime.now().toIso8601String());
    } else {
      await _safeDelete(_keyPassword);
      await _safeWrite(_keyRemember, 'false');
    }
  }

  /// 仅保存学号（不保存密码）。
  Future<void> saveUsernameOnly(String username) async {
    final trimmed = username.trim();
    if (trimmed.isEmpty) return;
    await _safeWrite(_keyUsername, trimmed);
  }

  /// 读取已保存的凭据。
  Future<UserCredentials> readCredentials() async {
    final username = await _safeRead(_keyUsername);
    final remember = await isRememberPassword();
    final password = remember ? await _safeRead(_keyPassword) : null;
    final updatedRaw = await _safeRead(_keyUpdatedAt);
    final updatedAt =
        updatedRaw != null ? DateTime.tryParse(updatedRaw) : null;

    return UserCredentials(
      username: username,
      password: password,
      rememberPassword: remember,
      updatedAt: updatedAt,
    );
  }

  /// 仅读取已保存的学号。
  Future<String?> readUsername() => _safeRead(_keyUsername);

  /// 是否开启了「记住密码」。
  Future<bool> isRememberPassword() async {
    final val = await _safeRead(_keyRemember);
    return val == 'true';
  }

  /// 更新「记住密码」开关（关闭时顺带清除存储的密码，保留学号）。
  Future<void> setRememberPassword(bool remember) async {
    await _safeWrite(_keyRemember, remember ? 'true' : 'false');
    if (!remember) {
      await _safeDelete(_keyPassword);
    }
  }

  /// 仅清除密码与记住标记（保留学号方便下次预填）。
  Future<void> clearPasswordOnly() async {
    await _safeDelete(_keyPassword);
    await _safeWrite(_keyRemember, 'false');
  }

  /// 清除全部凭据与记住密码标记。
  Future<void> clearCredentials() async {
    await _safeDelete(_keyUsername);
    await _safeDelete(_keyPassword);
    await _safeDelete(_keyRemember);
    await _safeDelete(_keyUpdatedAt);
  }
}

/// 纯内存实现的凭据存储（主要用于单元测试与快速预览）。
class InMemorySecretStore implements SecretStore {
  final Map<String, String> _data = <String, String>{};

  @override
  FlutterSecureStorage get _storage => throw UnimplementedError();

  @override
  Future<String?> _safeRead(String key) async => _data[key];

  @override
  Future<void> _safeWrite(String key, String value) async {
    _data[key] = value;
  }

  @override
  Future<void> _safeDelete(String key) async {
    _data.remove(key);
  }

  @override
  Future<void> saveCredentials({
    required String username,
    required String password,
    bool rememberPassword = true,
  }) async {
    final trimmedUser = username.trim();
    if (trimmedUser.isNotEmpty) {
      _data[SecretStore._keyUsername] = trimmedUser;
    }
    if (rememberPassword && password.isNotEmpty) {
      _data[SecretStore._keyPassword] = password;
      _data[SecretStore._keyRemember] = 'true';
      _data[SecretStore._keyUpdatedAt] = DateTime.now().toIso8601String();
    } else {
      _data.remove(SecretStore._keyPassword);
      _data[SecretStore._keyRemember] = 'false';
    }
  }

  @override
  Future<void> saveUsernameOnly(String username) async {
    final trimmed = username.trim();
    if (trimmed.isNotEmpty) {
      _data[SecretStore._keyUsername] = trimmed;
    }
  }

  @override
  Future<UserCredentials> readCredentials() async {
    final remember = await isRememberPassword();
    final updatedRaw = _data[SecretStore._keyUpdatedAt];
    return UserCredentials(
      username: _data[SecretStore._keyUsername],
      password: remember ? _data[SecretStore._keyPassword] : null,
      rememberPassword: remember,
      updatedAt: updatedRaw != null ? DateTime.tryParse(updatedRaw) : null,
    );
  }

  @override
  Future<String?> readUsername() async => _data[SecretStore._keyUsername];

  @override
  Future<bool> isRememberPassword() async =>
      _data[SecretStore._keyRemember] == 'true';

  @override
  Future<void> setRememberPassword(bool remember) async {
    _data[SecretStore._keyRemember] = remember ? 'true' : 'false';
    if (!remember) {
      _data.remove(SecretStore._keyPassword);
    }
  }

  @override
  Future<void> clearPasswordOnly() async {
    _data.remove(SecretStore._keyPassword);
    _data[SecretStore._keyRemember] = 'false';
  }

  @override
  Future<void> clearCredentials() async {
    _data.clear();
  }
}

/// 安全存储 Provider。
final secretStoreProvider = Provider<SecretStore>((ref) {
  return SecretStore();
});

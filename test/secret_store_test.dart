import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/core/storage/secret_store.dart';

void main() {
  group('InMemorySecretStore 凭据存储测试', () {
    late InMemorySecretStore store;

    setUp(() {
      store = InMemorySecretStore();
    });

    test('开启记住密码保存凭据后能够正确读取', () async {
      await store.saveCredentials(
        username: '20231806007',
        password: 'mySecretPassword',
      );

      final creds = await store.readCredentials();
      expect(creds.hasCredentials, isTrue);
      expect(creds.rememberPassword, isTrue);
      expect(creds.username, '20231806007');
      expect(creds.studentId, '20231806007');
      expect(creds.password, 'mySecretPassword');

      expect(await store.readUsername(), '20231806007');
      expect(await store.isRememberPassword(), isTrue);
    });

    test('未开启记住密码时仅保存学号、不保存密码', () async {
      await store.saveCredentials(
        username: '20231806007',
        password: 'mySecretPassword',
        rememberPassword: false,
      );

      final creds = await store.readCredentials();
      expect(creds.hasUsername, isTrue);
      expect(creds.hasCredentials, isFalse);
      expect(creds.rememberPassword, isFalse);
      expect(creds.password, isNull);
    });

    test('clearPasswordOnly 仅清除密码并保留学号', () async {
      await store.saveCredentials(
        username: '20231806007',
        password: 'mySecretPassword',
      );

      await store.clearPasswordOnly();

      final creds = await store.readCredentials();
      expect(creds.username, '20231806007');
      expect(creds.password, isNull);
      expect(creds.hasCredentials, isFalse);
      expect(await store.isRememberPassword(), isFalse);
    });

    test('clearCredentials 清空已存凭据', () async {
      await store.saveCredentials(
        username: '20231806007',
        password: 'mySecretPassword',
      );

      await store.clearCredentials();

      final creds = await store.readCredentials();
      expect(creds.hasCredentials, isFalse);
      expect(creds.username, isNull);
      expect(creds.password, isNull);
      expect(await store.isRememberPassword(), isFalse);
    });
  });
}

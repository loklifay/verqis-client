import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/result.dart';
import 'package:verqis_client/data/backup/webdav_account.dart';

import '../storage/in_memory_secure_store.dart';

void main() {
  group('the folder address', () {
    test('gains the slash it is resolved against', () {
      expect(
        parseWebDavFolder(' https://cloud.example.com/dav/files/anna ')
            .toString(),
        'https://cloud.example.com/dav/files/anna/',
      );
    });

    test('is refused when it is not one', () {
      for (final typed in [
        '',
        'cloud.example.com/dav',
        'ftp://cloud.example.com/',
        'https:///dav/',
        'https://anna:secret@cloud.example.com/dav/',
        'https://cloud.example.com/dav/?share=1',
      ]) {
        expect(parseWebDavFolder(typed), isNull, reason: typed);
      }
    });
  });

  group('the stored account', () {
    test('reads back as it was saved', () async {
      final repository = WebDavAccountRepository(InMemorySecureStore());
      final account = WebDavAccount(
        folder: Uri.parse('https://cloud.example.com/dav/'),
        user: 'anna',
        password: 'секрет',
        certificate: 'ab12',
      );

      await repository.save(account);

      expect(
        await repository.load(),
        isA<Success<WebDavAccount?>>().having(
          (success) => success.value,
          'value',
          account,
        ),
      );
    });

    test('keeps the known copy through a new password alone', () async {
      final repository = WebDavAccountRepository(InMemorySecureStore());
      WebDavAccount account({
        String folder = 'https://cloud.example.com/dav/',
        String user = 'anna',
        String password = 'секрет',
      }) => WebDavAccount(
        folder: Uri.parse(folder),
        user: user,
        password: password,
      );
      final written = DateTime.utc(2026, 9, 24, 15, 40, 12);
      Future<DateTime?> known() async => switch (await repository.knownCopy()) {
        Success(:final value) => value,
        Failure(:final failure) => throw failure,
      };

      for (final (next, expected) in [
        (account(password: 'новый'), written),
        (account(user: 'boris'), null),
        (account(folder: 'https://cloud.example.com/other/'), null),
      ]) {
        await repository.save(account());
        await repository.rememberCopy(account(), written);
        expect(await known(), written);

        await repository.save(next);

        expect(await known(), expected);
      }

      await repository.rememberCopy(account(), written);
      expect(await known(), isNull, reason: 'another storage by now');
    });

    test('is gone once forgotten', () async {
      final repository = WebDavAccountRepository(InMemorySecureStore());
      await repository.save(
        WebDavAccount(
          folder: Uri.parse('https://cloud.example.com/dav/'),
          user: 'anna',
          password: 'секрет',
        ),
      );

      await repository.forget();

      expect(
        await repository.load(),
        isA<Success<WebDavAccount?>>().having(
          (success) => success.value,
          'value',
          isNull,
        ),
      );
    });
  });
}

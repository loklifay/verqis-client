import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/xray_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('xraySettingsAlike', () {
    test('a key written with its default is no change', () {
      expect(
        xraySettingsAlike(<String, Object?>{}, <String, Object?>{
          XraySettingKeys.xhttpMode: XrayDefaults.xhttpMode,
          XraySettingKeys.xPaddingBytesMax: XrayDefaults.xPaddingBytesMax,
        }),
        isTrue,
      );
    });

    test('a flag reads as the flag it means', () {
      expect(
        xraySettingsAlike(<String, Object?>{}, <String, Object?>{
          XraySettingKeys.xmuxEnabled: true,
          XraySettingKeys.mldsa65: false,
        }),
        isTrue,
      );
      expect(
        xraySettingsAlike(<String, Object?>{}, <String, Object?>{
          XraySettingKeys.xmuxEnabled: false,
        }),
        isFalse,
      );
    });

    test('«no flow» is a flow of its own, not the default', () {
      expect(
        xraySettingsAlike(<String, Object?>{}, <String, Object?>{
          XraySettingKeys.flow: '',
        }),
        isFalse,
      );
    });

    test('order does not matter, a different value does', () {
      final stored = <String, Object?>{
        XraySettingKeys.transport: 'raw',
        XraySettingKeys.security: 'reality',
      };

      expect(
        xraySettingsAlike(stored, <String, Object?>{
          XraySettingKeys.security: 'reality',
          XraySettingKeys.transport: 'raw',
        }),
        isTrue,
      );
      expect(
        xraySettingsAlike(stored, <String, Object?>{
          ...stored,
          XraySettingKeys.transport: 'xhttp',
        }),
        isFalse,
      );
    });

    test('keys outside the knobs compare as they are', () {
      expect(
        xraySettingsAlike(
          <String, Object?>{
            'clients': <Object?>['a'],
          },
          <String, Object?>{
            'clients': <Object?>['b'],
          },
        ),
        isFalse,
      );
    });
  });

  group("the owner's site behind REALITY", () {
    Map<String, Object?> server(Map<String, Object?> changes) => {
      XraySettingKeys.site: 'www.samsung.com',
      XraySettingKeys.ownSite: true,
      XraySettingKeys.ownSiteDomain: 'Site.Example.org',
      ...changes,
    };
    Map<String, Object?> reality(
      Map<String, Object?> settings, {
      List<String> earlierNames = const [],
    }) => xrayServerReality(
      settings,
      privateKey: 'key',
      shortId: 'a1',
      earlierNames: earlierNames,
    );

    test('is reached on the loopback, and issued keys keep their name', () {
      final written = reality(
        server(const {}),
        earlierNames: ['old.example.org', 'www.samsung.com'],
      );

      expect(written['dest'], xrayOwnSiteTarget);
      expect(written['serverNames'], [
        'site.example.org',
        'www.samsung.com',
        'old.example.org',
      ]);
      expect(
        xrayClientReality(
          server(const {}),
          publicKey: 'key',
          shortId: 'a1',
        )['serverName'],
        'site.example.org',
      );
    });

    test('gives way to the borrowed one once off, or without REALITY', () {
      final off = server(const {XraySettingKeys.ownSite: false});

      expect(reality(off)['dest'], 'www.samsung.com:443');
      expect(reality(off)['serverNames'], ['www.samsung.com']);
      expect(
        xrayOwnSiteOf(server(const {XraySettingKeys.security: 'tls'})),
        isNull,
      );
    });

    test('needs a public name and port 443', () {
      for (final name in ['', 'localhost', '203.0.113.7', 'a_b.example.org']) {
        final settings = server({XraySettingKeys.ownSiteDomain: name});
        expect(
          xrayOwnSiteProblem(settings),
          XrayOwnSiteProblem.domain,
          reason: name,
        );
        expect(xrayOwnSiteOf(settings), isNull);
      }
      expect(
        xrayOwnSiteProblem(server(const {ConfigKeys.port: '8443'})),
        XrayOwnSiteProblem.port,
      );
      expect(
        xrayOwnSiteOf(server(const {XraySettingKeys.ownSiteDomain: 'сайт.рф'})),
        'xn--80aswg.xn--p1ai',
      );
    });
  });

  group('the grant of an XDRIVE entrance', () {
    const bucket = XrayS3Grant(
      endpoint: 'https://storage.example.com',
      region: '',
      bucket: 'exchange',
      pathStyle: false,
      accessKey: 'AKIAIOSFODNN7EXAMPLE',
      secretKey: 'secret',
      folder: 'x-a1b2c3d4',
    );

    test('settings written before S3 read as Google', () {
      expect(
        xrayXdriveGrant({
          XraySettingKeys.xdriveClientId: 'id',
          XraySettingKeys.xdriveClientSecret: 's',
          XraySettingKeys.xdriveRefreshToken: '1//r',
          XraySettingKeys.xdriveFolder: 'folder',
        }),
        isA<XrayGoogleDriveGrant>(),
      );
    });

    test('a bucket reads back as written', () {
      final settings = {
        for (final MapEntry(:key, :value) in xrayXdriveGrantSettings(
          bucket,
        ).entries)
          key: ?value,
      };

      final read = xrayXdriveGrant(settings);

      expect(read, isA<XrayS3Grant>());
      if (read is! XrayS3Grant) return;
      expect(read.endpoint, bucket.endpoint);
      expect(read.bucket, bucket.bucket);
      expect(read.pathStyle, isFalse);
      expect(read.accessKey, bucket.accessKey);
      expect(read.folder, bucket.folder);
    });

    test('a change of storage clears the keys of the old one', () {
      final written = xrayXdriveGrantSettings(bucket);

      expect(written[XraySettingKeys.xdriveRefreshToken], isNull);
      expect(written.containsKey(XraySettingKeys.xdriveRefreshToken), isTrue);
    });
  });

  group('the fields of a bucket', () {
    Set<XrayS3Problem> problems({
      String endpoint = 'https://storage.example.com',
      String region = '',
      String bucket = 'exchange',
      bool pathStyle = true,
      String accessKey = 'AKIAIOSFODNN7EXAMPLE',
      String secretKey = 'secret',
    }) => xrayS3Problems(
      endpoint: endpoint,
      region: region,
      bucket: bucket,
      pathStyle: pathStyle,
      accessKey: accessKey,
      secretKey: secretKey,
    );

    test('are taken as the core takes them', () {
      expect(problems(), isEmpty);
      expect(problems(region: 'ru-central1', bucket: 'My_Bucket'), isEmpty);
    });

    test('refuse an address the exchange would cross in the clear', () {
      expect(problems(endpoint: 'http://storage.example.com'), {
        XrayS3Problem.endpoint,
      });
      expect(problems(endpoint: 'https://user:pw@storage.example.com'), {
        XrayS3Problem.endpoint,
      });
      expect(problems(endpoint: 'storage.example.com'), {
        XrayS3Problem.endpoint,
      });
    });

    test('ask a DNS name of the bucket placed before the address', () {
      expect(problems(bucket: 'My_Bucket', pathStyle: false), {
        XrayS3Problem.bucket,
      });
      expect(problems(endpoint: 'https://203.0.113.7', pathStyle: false), {
        XrayS3Problem.bucket,
      });
      expect(problems(bucket: 'a/b'), {XrayS3Problem.bucket});
    });

    test('refuse keys the core would not sign with', () {
      expect(problems(region: 'ru central', accessKey: 'a/b', secretKey: ''), {
        XrayS3Problem.region,
        XrayS3Problem.accessKey,
        XrayS3Problem.secretKey,
      });
    });
  });

  group('the name REALITY greets with', () {
    test('an address in the SNI is refused there', () {
      expect(
        xrayRealityAddressField(<String, Object?>{
          XraySettingKeys.site: 'www.example.com',
          XraySettingKeys.sni: '203.0.113.7',
        }),
        XraySettingKeys.sni,
      );
    });

    test('an address in the site is refused there while no SNI is set', () {
      expect(
        xrayRealityAddressField(<String, Object?>{
          XraySettingKeys.site: '2001:db8::7',
        }),
        XraySettingKeys.site,
      );
      expect(
        xrayRealityAddressField(<String, Object?>{
          XraySettingKeys.site: '203.0.113.7',
          XraySettingKeys.sni: 'www.example.com',
        }),
        isNull,
      );
    });

    test('an address is no matter under TLS or mKCP', () {
      for (final settings in [
        <String, Object?>{XraySettingKeys.security: 'tls'},
        <String, Object?>{XraySettingKeys.transport: 'mkcp'},
      ]) {
        expect(
          xrayRealityAddressField({
            ...settings,
            XraySettingKeys.site: '203.0.113.7',
          }),
          isNull,
        );
      }
    });
  });
}

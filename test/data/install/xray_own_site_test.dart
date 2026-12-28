import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/install/container_startup.dart';
import 'package:verqis_client/data/install/patch_entrypoint.dart';
import 'package:verqis_client/data/install/xray_own_site.dart';
import 'package:verqis_client/data/install/xray_server_apply.dart';
import 'package:verqis_client/data/ssh/script_registry.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';

import '../posix_shell.dart';
import '../ssh/fake_ssh_session.dart';

const String _address = '203.0.113.20';

FakeSshSession _machine({
  String domain = _address,
  String caddy = 'own_site=ready\n',
}) => FakeSshSession()
  ..answer(
    'getent',
    stdout: 'own_site_domain=$domain\nown_site_host=$_address\n',
  )
  ..answer('caddy validate', stdout: caddy)
  ..answer('ip -o addr', stdout: '10.0.0.5\n2001:db8::5\n');

Future<void> _prepare(FakeSshSession session) => prepareXrayOwnSite(
  session,
  DockerContainer.xray,
  domain: 'site.example.org',
  hostName: 'vpn.example.org',
  scripts: ScriptRegistry((path) async => 'the start script'),
);

Matcher _fails(ServerFailureReason reason) => throwsA(ServerFailure(reason));

void main() {
  group('a domain is taken', () {
    test('when every address of it is this server\'s', () async {
      for (final leads in [_address, '$_address 2001:db8::5', '10.0.0.5']) {
        await expectLater(_prepare(_machine(domain: leads)), completes);
      }
    });

    test('and refused when one is not, or there is none', () async {
      for (final leads in ['198.51.100.1', '$_address 2001:db8::66', '']) {
        final session = _machine(domain: leads);

        await expectLater(
          _prepare(session),
          _fails(ServerFailureReason.xrayOwnSiteDomainElsewhere),
        );
        expect(session.containerUploads, isEmpty, reason: leads);
      }
    });
  });

  test('a container that takes no web server says so', () async {
    await expectLater(
      _prepare(_machine(caddy: '')),
      _fails(ServerFailureReason.xrayOwnSiteUnsupported),
    );
  });

  test('the start script lands under the wrapper of the patches', () async {
    final plain = _machine();
    final patched = _machine()
      ..containerFiles[PatchEntrypoint.original] = 'the older one';
    await _prepare(plain);
    await _prepare(patched);

    expect(plain.containerFiles[containerStartupPath], 'the start script');
    expect(patched.containerFiles, isNot(contains(containerStartupPath)));
    expect(
      patched.containerFiles[PatchEntrypoint.original],
      'the start script',
    );
  });

  test('a refused certificate is told from one asked for too often', () {
    expect(
      xrayOwnSiteFailure('limited').reason,
      ServerFailureReason.xrayOwnSiteLimited,
    );
    expect(
      xrayOwnSiteFailure('short').reason,
      ServerFailureReason.xrayMldsa65SiteTooShort,
    );
    for (final said in ['refused', 'silent']) {
      expect(
        xrayOwnSiteFailure(said).reason,
        ServerFailureReason.xrayOwnSiteRefused,
      );
    }
  });

  test('the state reads the certificate and the pages', () async {
    final state = await readXrayOwnSite(
      FakeSshSession()..answer(
        'own_site_until',
        stdout:
            'own_site_until=2027-03-25 20:12:55Z\n'
            'own_site_files=2\nown_site_bytes=19\n',
      ),
      DockerContainer.xray,
    );

    expect(
      state,
      XrayOwnSiteState(
        certificateUntil: DateTime.utc(2027, 3, 25, 20, 12, 55),
        files: 2,
        bytes: 19,
      ),
    );
    expect(state.endsUnrenewed(DateTime.utc(2027, 3, 1)), isFalse);
    expect(state.endsUnrenewed(DateTime.utc(2027, 3, 20)), isTrue);
    expect(const XrayOwnSiteState().endsUnrenewed(DateTime(2027)), isFalse);
  });

  test('a file named for a shell goes up under a number', () async {
    final session = FakeSshSession()
      ..answer('own_site_pages', stdout: 'own_site_pages=up\n');

    await publishXrayOwnSite(session, DockerContainer.xray, [
      (name: 'index.html', bytes: utf8.encode('<h1>hi</h1>')),
      (name: r'a$(reboot).css', bytes: const [1]),
      (name: '.htaccess', bytes: const [1]),
    ]);

    final copied = session.commands
        .where((command) => command.contains('www.new/'))
        .join('\n');
    expect(copied, contains('www.new/index.html'));
    expect(copied, contains('www.new/file-1'));
    expect(copied, contains('www.new/file-2'));
    expect(copied, isNot(contains('reboot')));
  });

  group('the scripts in a container', () {
    final shell = posixShell();
    late Directory sandbox;

    setUp(() {
      sandbox = Directory.systemTemp.createTempSync('own-site');
      Directory('${sandbox.path}/www.new').createSync();
    });

    tearDown(() {
      if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
    });

    String root() => sandbox.path.replaceAll(r'\', '/');

    Future<String> run(String script) async {
      final result = await Process.run(
        shell!,
        [
          '-c',
          script
              .replaceAll('/tmp/', '${root()}/')
              .replaceAll(xrayOwnSiteDirectory, root()),
        ],
        environment: shellEnvironment(shell),
      ).timeout(const Duration(seconds: 60));
      return '${result.stdout}';
    }

    void incoming(String path, String text) =>
        File('${sandbox.path}/www.new/$path')
          ..createSync(recursive: true)
          ..writeAsStringSync(text);

    String? page(String path) {
      final file = File('${sandbox.path}/www/$path');
      return file.existsSync() ? file.readAsStringSync() : null;
    }

    test('a lone page becomes the index', () async {
      incoming('landing.html', 'hello');

      expect(await run(xrayPublishScript), contains('own_site_files=1'));
      expect(page('index.html'), 'hello');
    });

    test('the folder of the index becomes the site', () async {
      incoming('my site/dist/index.html', 'hello');
      incoming('my site/dist/css/a.css', 'b');
      incoming('my site/readme.txt', 'no');
      incoming('__MACOSX/x', 'no');

      expect(await run(xrayPublishScript), contains('own_site_pages=up'));
      expect(page('index.html'), 'hello');
      expect(page('css/a.css'), 'b');
      expect(page('readme.txt'), isNull);
    });

    test('files without an index leave the pages as they were', () async {
      File('${sandbox.path}/www/index.html')
        ..createSync(recursive: true)
        ..writeAsStringSync('old');
      incoming('a.css', 'b');
      incoming('b.js', 'c');

      expect(await run(xrayPublishScript), contains('no_index'));
      expect(page('index.html'), 'old');
      expect(Directory('${sandbox.path}/www.new').existsSync(), isFalse);
    });

    test('a link does not get onto the site', () async {
      incoming('index.html', 'hello');
      File('${sandbox.path}/server.json').writeAsStringSync('keys');
      Link('${sandbox.path}/www.new/keys')
          .createSync('${sandbox.path}/server.json');

      expect(await run(xrayPublishScript), contains('own_site_files=1'));
      expect(page('keys'), isNull);
    }, skip: Platform.isWindows ? 'links need a privilege on Windows' : null);

    test('the earlier site comes back after a refusal', () async {
      File('${sandbox.path}/Caddyfile').writeAsStringSync('old');
      File('${sandbox.path}/domain').writeAsStringSync('old.example.org\n');
      File('${sandbox.path}/Caddyfile.new').writeAsStringSync('new');

      await run(xrayOwnSiteSwapScript(const ServeOwnSite('new.example.org')));
      expect(File('${sandbox.path}/Caddyfile').readAsStringSync(), 'new');
      expect(
        File('${sandbox.path}/domain').readAsStringSync(),
        'new.example.org\n',
      );

      await run(xrayOwnSiteRestoreScript);
      expect(File('${sandbox.path}/Caddyfile').readAsStringSync(), 'old');
      expect(
        File('${sandbox.path}/domain').readAsStringSync(),
        'old.example.org\n',
      );
    });

    test('a first site refused leaves none behind', () async {
      File('${sandbox.path}/Caddyfile.new').writeAsStringSync('new');

      await run(xrayOwnSiteSwapScript(const ServeOwnSite('new.example.org')));
      await run(xrayOwnSiteRestoreScript);

      expect(File('${sandbox.path}/Caddyfile').existsSync(), isFalse);
    });
  }, skip: posixShell() == null ? 'no POSIX shell here' : null);

  test('a refusal of the certificate is what the write fails with', () async {
    final session = FakeSshSession()
      ..answer(
        'own_site=',
        stdout: 'own_site=limited\nxray_restart=rolled_back\n',
      );

    await expectLater(
      applyXrayServerConfig(
        session,
        DockerContainer.xray,
        '{"inbounds":[]}\n',
        site: const ServeOwnSite('site.example.org'),
      ),
      _fails(ServerFailureReason.xrayOwnSiteLimited),
    );
  });
}

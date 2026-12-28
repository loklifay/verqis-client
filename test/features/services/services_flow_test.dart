import 'dart:async';

import 'package:verqis_client/app/app.dart';
import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/provider_retry.dart';
import 'package:verqis_client/app/router.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/config/server_codec.dart';
import 'package:verqis_client/data/install/dns_configurator.dart';
import 'package:verqis_client/data/platform/platform_providers.dart';
import 'package:verqis_client/data/ssh/ssh_providers.dart';
import 'package:verqis_client/data/ssh/ssh_session_pool.dart';
import 'package:verqis_client/domain/protocol/protocol_config.dart';
import 'package:verqis_client/domain/server/server.dart';
import 'package:verqis_client/domain/service/service_container.dart';
import 'package:verqis_client/features/servers/servers_providers.dart';
import 'package:verqis_client/features/services/service_settings_screen.dart';
import 'package:verqis_client/features/services/upstream_editor.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/features/setup/installing_view.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/toast/toast_queue.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_screen.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_text_field.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';

import '../../data/desktop/test_service.dart';
import '../../data/storage/test_stores.dart';
import '../../data/config/config_fixtures.dart';
import '../../data/install/recording_install_foreground.dart';
import '../../data/ssh/fake_ssh_session.dart';
import '../../data/storage/in_memory_secure_store.dart';
import '../../data/tunnel/fake_tunnel_channel.dart';
import '../../shared/widgets/hold.dart';

void main() {
  late FakeTunnelChannel channel;
  late InMemorySecureStore store;
  late FakeSshSession session;
  late RecordingInstallForeground foreground;
  late ProviderContainer container;
  late int logins;
  SshFailure? loginRefusal;
  Future<void>? loginHeld;

  setUp(() async {
    rootBundle.clear();
    logins = 0;
    loginRefusal = null;
    loginHeld = null;
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    channel = FakeTunnelChannel();
    store = InMemorySecureStore();
    session = FakeSshSession();
    foreground = RecordingInstallForeground();
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    container = ProviderContainer(
      retry: appProviderRetry,
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        ...TestService(channel: channel).overrides,
        ...TestStores(servers: store).overrides,
        installForegroundProvider.overrideWithValue(foreground),
        sshSessionPoolProvider.overrideWithValue(
          SshSessionPool(idle: Duration.zero),
        ),
        sshConnectProvider.overrideWithValue(({
          required String hostName,
          required credentials,
          checkHostKey,
        }) async {
          logins++;
          await loginHeld;
          if (loginRefusal case final refusal?) throw refusal;
          return session;
        }),
      ],
    );
  });

  tearDown(() async {
    container.dispose();
    await channel.dispose();
  });

  Future<void> pumpApp(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 900);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: const VerqisApp()),
    );
    await tester.pumpAndSettle();
  }

  Future<Server> addServer(
    WidgetTester tester, {
    bool withCredentials = true,
    ContainerConfig? service,
  }) async {
    var server = decodeServer(id: 'server-1', json: amneziaServerJson());
    if (withCredentials) {
      server = Server(
        id: server.id,
        name: server.name,
        hostName: server.hostName,
        containers: server.containers,
        defaultContainerName: server.defaultContainerName,
        credentials: const ServerCredentials(
          userName: 'root',
          secretData: 'secret',
        ),
      );
    }
    if (service != null) server = server.withService(service);
    await container.read(serversControllerProvider.notifier).add(server);
    await tester.pumpAndSettle();
    return server;
  }

  Future<void> openServices(WidgetTester tester) async {
    container.read(routerProvider).go('${AppRoutes.services}?id=server-1');
    await tester.pumpAndSettle();
  }

  ContainerConfig amneziaDnsService() => ContainerConfig(
    containerName: ServiceContainer.amneziaDns.wireName,
    protocolConfig: OpaqueProtocolConfig(
      server: const {},
      client: const {},
      protocolName: ServiceContainer.amneziaDns.settingsKey,
    ),
  );

  /// The layout the image writes, forwarding to its default.
  void forwardingResolver() {
    session.containerFiles[AmneziaDns.forwardFile] =
        '${AmneziaDns.edeLine}\n${AmneziaDns.includeLine}\n'
        '${AmneziaDns.forwardIncludeLine}\n';
    session.containerFiles[AmneziaDns.upstreamFile] = forwardingToCloudflare;
  }

  ContainerConfig sftpService({String password = 'kept'}) => ContainerConfig(
    containerName: ServiceContainer.sftp.wireName,
    protocolConfig: OpaqueProtocolConfig(
      server: {'port': '222', 'userName': 'sftp_user', 'password': password},
      client: const {},
      protocolName: ServiceContainer.sftp.settingsKey,
    ),
  );

  ContainerConfig mtProxyService() => ContainerConfig(
    containerName: ServiceContainer.mtProxy.wireName,
    protocolConfig: OpaqueProtocolConfig(
      server: const {'port': '8443'},
      client: const {},
      protocolName: ServiceContainer.mtProxy.settingsKey,
    ),
  );

  group('the list', () {
    testWidgets('every service is offered, installed or not', (tester) async {
      await pumpApp(tester);
      await addServer(tester);
      await openServices(tester);

      expect(find.text('SFTP storage'), findsOneWidget);
      expect(find.text('SOCKS5 proxy'), findsOneWidget);
      expect(find.text('MTProxy for Telegram'), findsOneWidget);
      expect(find.text('Telemt for Telegram'), findsOneWidget);
      expect(find.text('TProxy for Telegram'), findsOneWidget);
      expect(find.text('Website in Tor'), findsOneWidget);
      expect(find.text('AmneziaDNS'), findsOneWidget);
      expect(find.text('None installed'), findsOneWidget);
    });

    testWidgets('an installed service says where it answers', (tester) async {
      await pumpApp(tester);
      await addServer(tester, service: sftpService());
      await openServices(tester);

      expect(find.text('Installed: 1'), findsOneWidget);
      expect(find.text('Port 222'), findsOneWidget);
    });

    testWidgets('streamer mode covers the port and leaves the state', (
      tester,
    ) async {
      await pumpApp(tester);
      await container
          .read(privacyControllerProvider.notifier)
          .setEnabled(enabled: true);
      await addServer(tester, service: sftpService());
      await openServices(tester);

      expect(find.text('Port 222'), findsNothing);
      expect(find.text('Installed: 1'), findsOneWidget);
    });

    testWidgets('without SSH access the screen says so', (tester) async {
      await pumpApp(tester);
      await addServer(tester, withCredentials: false);
      await openServices(tester);

      expect(find.textContaining('needs SSH access'), findsOneWidget);
    });
  });

  group('one service', () {
    testWidgets('a service that is not there offers to install it', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester);
      await openServices(tester);

      await tester.tap(find.text('SFTP storage'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppButton, 'Install'), findsOneWidget);
      expect(
        find.widgetWithText(AppHoldButton, 'Remove the service'),
        findsNothing,
      );
    });

    testWidgets('an installed one offers to reinstall and to remove', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester, service: sftpService());
      await openServices(tester);

      await tester.tap(find.text('SFTP storage'));
      await tester.pumpAndSettle();

      expect(
        find.widgetWithText(AppButton, 'Apply and reinstall'),
        findsOneWidget,
      );
      expect(
        find.widgetWithText(AppHoldButton, 'Remove the service'),
        findsOneWidget,
      );
    });

    testWidgets('a service is taken off the server by a hold', (tester) async {
      await pumpApp(tester);
      await addServer(tester, service: sftpService());
      await openServices(tester);
      await tester.tap(find.text('SFTP storage'));
      await tester.pumpAndSettle();
      List<ContainerConfig>? services() => container
          .read(serversControllerProvider)
          .value
          ?.servers
          .withId('server-1')
          ?.serviceContainers;

      final remove = find.widgetWithText(AppHoldButton, 'Remove the service');
      await tester.ensureVisible(remove);
      await tester.pumpAndSettle();
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(services(), isNotEmpty, reason: 'a tap is not a hold');

      await tester.holdToConfirm(remove);
      await tester.pumpAndSettle();

      expect(services(), isEmpty);
    });

    testWidgets('a service taken off with its screen left is told', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester, service: sftpService());
      await openServices(tester);
      await tester.tap(find.text('SFTP storage'));
      await tester.pumpAndSettle();
      final answered = Completer<void>();
      loginHeld = answered.future;
      final remove = find.widgetWithText(AppHoldButton, 'Remove the service');
      await tester.ensureVisible(remove);
      await tester.holdToConfirm(remove);
      await tester.pump();

      container.read(routerProvider).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byType(ServiceSettingsScreen), findsNothing);
      answered.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('The service has been removed'), findsOneWidget);
      expect(
        container
            .read(serversControllerProvider)
            .value
            ?.servers
            .single
            .serviceContainers,
        isEmpty,
      );
      await tester.pumpAndSettle();
    });

    testWidgets(
      'AmneziaDNS says why its upstream is out of reach, and asks again',
      (tester) async {
        forwardingResolver();
        session.answerEach('echo verqis_dns=ready', [
          'verqis_dns=closed\n',
          'verqis_dns=ready\n',
        ]);
        await pumpApp(tester);
        await addServer(tester, service: amneziaDnsService());
        await openServices(tester);

        await tester.tap(find.text('AmneziaDNS'));
        await tester.pumpAndSettle();

        expect(find.textContaining('port 853 is closed'), findsOneWidget);

        await tester.ensureVisible(
          find.widgetWithText(AppButton, 'Check again'),
        );
        await tester.tap(find.widgetWithText(AppButton, 'Check again'));
        await tester.pumpAndSettle();

        expect(find.textContaining('port 853 is closed'), findsNothing);
        expect(
          find.text('The server reaches them over TLS, and they answer.'),
          findsOneWidget,
        );
      },
    );

    testWidgets('a Telegram proxy asks the server only when told to', (
      tester,
    ) async {
      session.answer(
        'docker inspect',
        stdout:
            'running true\n'
            'socket 0: 00000000:20FB 00000000:0000 0A\n'
            'socket 1: 020011AC:20FB 010200C0:7D1F 01\n'
            'dc 1 open\ndc 2 closed\n',
      );
      await pumpApp(tester);
      await addServer(tester, service: mtProxyService());
      await openServices(tester);

      await tester.tap(find.text('MTProxy for Telegram'));
      await tester.pumpAndSettle();
      expect(session.commands, isEmpty);

      final run = find.widgetWithText(AppButton, 'Check from the server');
      await tester.ensureVisible(run);
      await tester.tap(run);
      await tester.pumpAndSettle();

      expect(find.text('The proxy listens on port 8443'), findsOneWidget);
      expect(
        find.text('The server connects to Telegram: 1 of 2 data centres'),
        findsOneWidget,
      );
      expect(find.text('Addresses with an open connection: 1'), findsOneWidget);
    });

    testWidgets('a stopped Telegram proxy says so and nothing else', (
      tester,
    ) async {
      session.answer('docker inspect', stdout: 'running false\n');
      await pumpApp(tester);
      await addServer(tester, service: mtProxyService());
      await openServices(tester);

      await tester.tap(find.text('MTProxy for Telegram'));
      await tester.pumpAndSettle();
      final run = find.widgetWithText(AppButton, 'Check from the server');
      await tester.ensureVisible(run);
      await tester.tap(run);
      await tester.pumpAndSettle();

      expect(find.textContaining('The container is stopped'), findsOneWidget);
      expect(find.textContaining('listens on port'), findsNothing);
    });

    testWidgets('AmneziaDNS is switched to asking the root servers itself', (
      tester,
    ) async {
      forwardingResolver();
      session.answer('sudo flock', stdout: '$amneziaDnsWritten\n');
      session.answer('-o do-ip6', stdout: 'yes\n');
      session.answer('sudo docker exec', stdout: '$amneziaDnsReady\n');
      await pumpApp(tester);
      await addServer(tester, service: amneziaDnsService());
      await openServices(tester);

      await tester.tap(find.text('AmneziaDNS'));
      await tester.pumpAndSettle();

      final recursion = find.descendant(
        of: find.widgetWithText(AppSwitchTile, 'Recursive mode'),
        matching: find.byType(AppSwitch),
      );
      await tester.ensureVisible(recursion);
      await tester.pumpAndSettle();
      expect(tester.widget<AppSwitch>(recursion).value, isFalse);

      await tester.tap(recursion);
      await tester.pumpAndSettle();
      expect(
        session.containerFiles[AmneziaDns.upstreamFile],
        isNot(contains('forward-zone')),
      );
      expect(tester.widget<AppSwitch>(recursion).value, isTrue);
      expect(
        find.text('The server reaches the root servers, and they answer.'),
        findsOneWidget,
      );
    });

    testWidgets('the mode of AmneziaDNS is told with its screen left', (
      tester,
    ) async {
      forwardingResolver();
      session.answer('sudo flock', stdout: '$amneziaDnsWritten\n');
      session.answer('-o do-ip6', stdout: 'yes\n');
      session.answer('sudo docker exec', stdout: '$amneziaDnsReady\n');
      await pumpApp(tester);
      await addServer(tester, service: amneziaDnsService());
      await openServices(tester);
      await tester.tap(find.text('AmneziaDNS'));
      await tester.pumpAndSettle();
      final recursion = find.descendant(
        of: find.widgetWithText(AppSwitchTile, 'Recursive mode'),
        matching: find.byType(AppSwitch),
      );
      await tester.ensureVisible(recursion);
      await tester.pumpAndSettle();
      final answered = Completer<void>();
      session.hold(RegExp('.'), answered.future);
      await tester.tap(recursion);
      await tester.pump();

      container.read(routerProvider).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byType(ServiceSettingsScreen), findsNothing);
      answered.complete();
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        ['The resolver has the new mode'],
      );
      await tester.pumpAndSettle();
    });

    testWidgets(
      'the upstream resolvers are replaced from a draft in one write',
      (tester) async {
        forwardingResolver();
        await pumpApp(tester);
        await addServer(tester, service: amneziaDnsService());
        await openServices(tester);
        await tester.tap(find.text('AmneziaDNS'));
        await tester.pumpAndSettle();

        expect(find.text('1.1.1.1'), findsOneWidget);
        final change = find.widgetWithText(AppButton, 'Change');
        await tester.ensureVisible(change);
        await tester.tap(change);
        await tester.pumpAndSettle();

        final fields = find.descendant(
          of: find.byType(UpstreamEditor),
          matching: find.byType(AppTextField),
        );
        final add = find.descendant(
          of: find.byType(UpstreamEditor),
          matching: find.widgetWithText(AppButton, 'Add'),
        );
        await tester.enterText(fields.at(0), '9.9.9.9');
        await tester.tap(add);
        await tester.pumpAndSettle();
        expect(
          find.text('Without the name the certificate is not checked'),
          findsOneWidget,
        );

        await tester.enterText(fields.at(2), 'dns.quad9.net');
        await tester.tap(add);
        await tester.pumpAndSettle();
        final delete = find.descendant(
          of: find.byType(UpstreamEditor),
          matching: find.byTooltip('Delete'),
        );
        await tester.tap(delete.first);
        await tester.pumpAndSettle();
        await tester.tap(delete.first);
        await tester.pumpAndSettle();
        expect(
          tester
              .widget<AppIconButton>(
                find.ancestor(
                  of: delete.first,
                  matching: find.byType(AppIconButton),
                ),
              )
              .onPressed,
          isNull,
          reason: 'the last address stays',
        );
        final writesBefore = session.commands
            .where((command) => command.startsWith('sudo flock'))
            .length;

        await tester.tap(find.widgetWithText(AppButton, 'Save'));
        await tester.pumpAndSettle();

        expect(
          session.containerFiles[AmneziaDns.upstreamFile],
          allOf(
            contains('forward-addr: 9.9.9.9@853#dns.quad9.net'),
            contains('forward-tls-upstream: yes'),
            isNot(contains('cloudflare')),
          ),
        );
        expect(
          session.commands.where((command) => command.startsWith('sudo flock')),
          hasLength(writesBefore + 1),
        );
        expect(find.byType(UpstreamEditor), findsNothing);
        expect(find.text('9.9.9.9'), findsOneWidget);
      },
    );

    testWidgets('upstream resolvers are told with their editor closed', (
      tester,
    ) async {
      forwardingResolver();
      await pumpApp(tester);
      await addServer(tester, service: amneziaDnsService());
      await openServices(tester);
      await tester.tap(find.text('AmneziaDNS'));
      await tester.pumpAndSettle();
      final change = find.widgetWithText(AppButton, 'Change');
      await tester.ensureVisible(change);
      await tester.tap(change);
      await tester.pumpAndSettle();
      final editor = find.byType(UpstreamEditor);
      await tester.tap(
        find.descendant(of: editor, matching: find.byTooltip('Delete')).first,
      );
      await tester.pumpAndSettle();
      final answered = Completer<void>();
      session.hold(RegExp('.'), answered.future);
      await tester.tap(find.widgetWithText(AppButton, 'Save'));
      await tester.pump();

      Navigator.of(tester.element(editor)).pop();
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(editor, findsNothing);
      answered.complete();
      for (var frame = 0; frame < 5; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(
        container.read(toastQueueProvider).visible.map((toast) => toast.title),
        [lookupAppLocalizations(const Locale('en')).dnsUpstreamApplied],
      );
      await tester.pumpAndSettle();
    });

    testWidgets('a login the server refuses is tried once and said once', (
      tester,
    ) async {
      loginRefusal = const SshFailure(SshFailureReason.authentication);
      await pumpApp(tester);
      await addServer(tester, service: amneziaDnsService());
      await openServices(tester);
      logins = 0;

      await tester.tap(find.text('AmneziaDNS'));
      await tester.pumpAndSettle();

      expect(logins, 1);
      expect(
        find.text('Could not sign in. Check the login and the password.'),
        findsOneWidget,
      );
      expect(find.text('Recursive mode'), findsNothing);

      final access = find.widgetWithText(AppButton, 'SSH access');
      await tester.ensureVisible(access);
      await tester.tap(access);
      await tester.pumpAndSettle();
      expect(
        container.read(routerProvider).state.uri.toString(),
        '${AppRoutes.serverAccess}?id=server-1',
      );
    });

    testWidgets('a name refused on the AmneziaDNS screen reaches the server', (
      tester,
    ) async {
      forwardingResolver();
      await pumpApp(tester);
      await addServer(tester, service: amneziaDnsService());
      await openServices(tester);

      await tester.tap(find.text('AmneziaDNS'));
      await tester.pumpAndSettle();

      final field = find.byType(AppTextField).last;
      await tester.ensureVisible(field);
      await tester.enterText(field, 'example.ru');
      await tester.tap(find.widgetWithText(AppButton, 'Add'));
      await tester.pumpAndSettle();

      expect(
        session.containerFiles[AmneziaDns.zonesFile],
        contains('local-zone: "example.ru." always_nxdomain'),
      );
    });

    testWidgets('a refused name goes at once and comes back by Undo', (
      tester,
    ) async {
      forwardingResolver();
      session.containerFiles[AmneziaDns.zonesFile] = unboundZones([
        'example.ru',
        'example.org',
      ]);
      await pumpApp(tester);
      await addServer(tester, service: amneziaDnsService());
      await openServices(tester);
      await tester.tap(find.text('AmneziaDNS'));
      await tester.pumpAndSettle();

      final delete = find.descendant(
        of: find.widgetWithText(AppListTile, 'example.ru'),
        matching: find.byTooltip('Delete'),
      );
      await tester.ensureVisible(delete);
      await tester.pumpAndSettle();
      await tester.tap(delete);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        session.containerFiles[AmneziaDns.zonesFile],
        allOf(isNot(contains('"example.ru."')), contains('"example.org."')),
      );
      expect(find.text('Name removed from the list'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Undo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        session.containerFiles[AmneziaDns.zonesFile],
        allOf(contains('"example.ru."'), contains('"example.org."')),
      );
    });

    testWidgets('the stored settings are what the form starts from', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester, service: sftpService(password: 'hunter2'));
      await openServices(tester);

      await tester.tap(find.text('SFTP storage'));
      await tester.pumpAndSettle();

      final fields = tester.widgetList<AppTextField>(find.byType(AppTextField));
      expect(
        fields.map((field) => field.controller?.text),
        containsAll(<String>['222', 'sftp_user', 'hunter2']),
      );
    });

    testWidgets('the Telegram proxy folds its twenty fields into sections', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester);
      await openServices(tester);

      await tester.tap(find.text('Telemt for Telegram'));
      await tester.pumpAndSettle();

      expect(find.text('Basics'), findsOneWidget);
      expect(find.text('Transport'), findsOneWidget);
      expect(find.text('Advanced'), findsOneWidget);
      expect(find.text('Domain to imitate'), findsNothing);
      expect(find.text('Extra secrets'), findsNothing);

      await tester.ensureVisible(find.text('Advanced'));
      await tester.tap(find.text('Advanced'));
      await tester.pumpAndSettle();

      expect(find.text('Extra secrets'), findsOneWidget);
    });

    testWidgets('TProxy is not installed without a domain and an e-mail', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester);
      await openServices(tester);

      await tester.tap(find.text('TProxy for Telegram'));
      await tester.pumpAndSettle();

      AppButton install() =>
          tester.widget<AppButton>(find.widgetWithText(AppButton, 'Install'));
      Finder field(String header) => find.descendant(
        of: find.widgetWithText(AppTextField, header),
        matching: find.byType(TextField),
      );

      expect(install().onPressed, isNull);

      await tester.enterText(field('Domain'), 'proxy.exa_mple.com');
      await tester.enterText(field('E-mail for the certificate'), 'a@b.io');
      await tester.pump();

      expect(find.text('Not a domain name'), findsOneWidget);
      expect(install().onPressed, isNull);

      await tester.enterText(field('Domain'), 'Proxy.Example.com');
      await tester.pump();

      expect(find.text('Not a domain name'), findsNothing);
      expect(install().onPressed, isNotNull);
    });

    testWidgets('TProxy takes a carrier and refuses a worker count past 32', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester);
      await openServices(tester);

      await tester.tap(find.text('TProxy for Telegram'));
      await tester.pumpAndSettle();

      AppButton install() =>
          tester.widget<AppButton>(find.widgetWithText(AppButton, 'Install'));
      Finder field(String header) => find.descendant(
        of: find.widgetWithText(AppTextField, header),
        matching: find.byType(TextField),
      );

      await tester.enterText(field('Domain'), 'proxy.example.com');
      await tester.enterText(field('E-mail for the certificate'), 'a@b.io');
      await tester.ensureVisible(find.text('WebSocket, several connections'));
      await tester.tap(find.text('WebSocket, several connections'));
      await tester.pump();
      expect(install().onPressed, isNotNull);

      await tester.enterText(field('Worker count'), '33');
      await tester.pump();

      expect(find.text('From 1 to 32.'), findsOneWidget);
      expect(install().onPressed, isNull);
    });

    testWidgets('SFTP hands over a line a file manager understands', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester, service: sftpService(password: 'hunter2'));
      await openServices(tester);

      await tester.tap(find.text('SFTP storage'));
      await tester.pumpAndSettle();

      const line = 'sftp://sftp_user:hunter2@203.0.113.10:222';
      expect(find.text(line), findsNothing, reason: 'the password is sealed');

      await tester.tap(find.byTooltip('Show'));
      await tester.pump();

      expect(find.text(line), findsOneWidget);
    });

    testWidgets('a service that is not installed hands over no line', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester);
      await openServices(tester);

      await tester.tap(find.text('SFTP storage'));
      await tester.pumpAndSettle();

      expect(find.textContaining('sftp://'), findsNothing);
    });

    testWidgets('the Tor address is said to come with the container', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester);
      await openServices(tester);

      await tester.tap(find.text('Website in Tor'));
      await tester.pumpAndSettle();

      expect(find.byType(AppTextField), findsNothing);
      expect(
        find.textContaining('appears once the container has started'),
        findsOneWidget,
      );
    });
  });

  group('installing', () {
    testWidgets('the screen names the service it is putting up', (
      tester,
    ) async {
      await pumpApp(tester);
      await addServer(tester);
      await openServices(tester);

      final release = Completer<void>();
      session.hold(RegExp('.'), release.future);

      await tester.tap(find.text('AmneziaDNS'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(AppButton, 'Install'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(InstallingView), findsOneWidget);
      expect(find.text('AmneziaDNS'), findsOneWidget);

      release.complete();
      await tester.pumpAndSettle();
    });
  });
}

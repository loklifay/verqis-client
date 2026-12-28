import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/features/setup/ssh_credentials_fields.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late AppLocalizations l10n;
  late TextEditingController secret;
  late SharedPreferencesWithCache preferences;

  setUp(() async {
    l10n = await AppLocalizations.delegate.load(const Locale('en'));
    secret = TextEditingController();
    // The field covers itself in the streamer mode, which reads stored settings.
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
  });

  tearDown(() => secret.dispose());

  Future<void> pumpFields(WidgetTester tester, {bool stored = false}) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 2000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
        child: MaterialApp(
          theme: buildAppTheme(palette: AppColors.light),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: SingleChildScrollView(
              child: SshCredentialsFields(
                port: TextEditingController(text: '22'),
                user: TextEditingController(text: 'root'),
                secret: secret,
                stored: stored,
                onChanged: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  TextField secretField(WidgetTester tester) =>
      tester.widget<TextField>(find.byType(TextField).last);

  testWidgets('an empty field explains what may go into it', (tester) async {
    await pumpFields(tester);

    expect(find.text(l10n.setupCredentialsSecretHint), findsOneWidget);
  });

  testWidgets('a password leaves the hint alone', (tester) async {
    await pumpFields(tester);

    secret.text = 'hunter2';
    await tester.pumpAndSettle();

    expect(find.text(l10n.setupCredentialsSecretHint), findsOneWidget);
  });

  testWidgets('a pasted key is named where it was pasted', (tester) async {
    await pumpFields(tester);

    secret.text = _ed25519Ppk;
    await tester.pumpAndSettle();

    expect(find.text('Ed25519 · PuTTY 2'), findsOneWidget);
    expect(find.text(l10n.setupCredentialsSecretHint), findsNothing);
  });

  testWidgets('a key behind a passphrase says so before it is asked for', (
    tester,
  ) async {
    await pumpFields(tester);

    secret.text = _ed25519PpkEncrypted;
    await tester.pumpAndSettle();

    expect(
      find.text(l10n.setupCredentialsKeyEncrypted('Ed25519 · PuTTY 2')),
      findsOneWidget,
    );
  });

  testWidgets('a format nothing here reads is refused at the field', (
    tester,
  ) async {
    await pumpFields(tester);

    secret.text = _ed25519Ppk.replaceFirst('File-2', 'File-1');
    await tester.pumpAndSettle();

    expect(
      find.text(l10n.failureSshPrivateKeyFormatUnsupported),
      findsOneWidget,
    );
  });

  testWidgets('a typed password is hidden behind dots', (tester) async {
    await pumpFields(tester);

    await tester.enterText(find.byType(TextField).last, 'hunter2');
    await tester.pumpAndSettle();

    expect(secretField(tester).obscureText, isTrue);
  });

  testWidgets('a pasted key stays readable on its lines', (tester) async {
    await pumpFields(tester);

    secret.text = _ed25519Ppk;
    await tester.pumpAndSettle();

    expect(secretField(tester).obscureText, isFalse);
    expect(secretField(tester).maxLines, 4);
  });

  testWidgets('a key pasted over a password keeps its lines', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async => call.method == 'Clipboard.getData'
          ? <String, Object?>{'text': _ed25519Ppk}
          : null,
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    await pumpFields(tester);
    await tester.enterText(find.byType(TextField).last, 'hunter2');
    await tester.pumpAndSettle();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(secret.text, _ed25519Ppk.trim());
    expect(find.text('Ed25519 · PuTTY 2'), findsOneWidget);
  });

  testWidgets('a stored key is named until it is revealed', (tester) async {
    secret.text = _ed25519Ppk;
    await pumpFields(tester, stored: true);

    expect(find.text('Ed25519 · PuTTY 2'), findsOneWidget);
    expect(find.textContaining('PuTTY-User-Key-File-2'), findsNothing);

    await tester.tap(find.byTooltip(l10n.commonReveal));
    await tester.pumpAndSettle();
    expect(find.textContaining('PuTTY-User-Key-File-2'), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.commonHide));
    await tester.pumpAndSettle();
    expect(find.textContaining('PuTTY-User-Key-File-2'), findsNothing);
  });
}

/// Written by PuTTY, from the `sshd-putty` resources of Apache MINA sshd
/// (Apache-2.0). The encrypted one is the same key.
const String _ed25519Ppk = r'''
PuTTY-User-Key-File-2: ssh-ed25519
Encryption: none
Comment: ed25519-key-20170917
Public-Lines: 2
AAAAC3NzaC1lZDI1NTE5AAAAIN7fuKSIM5TbAX/1I1Ts3tfyo5eEs7JpmKsegHs/
9fIi
Private-Lines: 1
AAAAIADKJJPxsUp7JXLzm1zwk8UswW/lkiwPJ73CbqGvalgP
Private-MAC: 28a22234152feaf1d9a6a10ca0ae3a51b5e6dd52
''';

const String _ed25519PpkEncrypted = r'''
PuTTY-User-Key-File-2: ssh-ed25519
Encryption: aes256-cbc
Comment: ed25519-key-20170917
Public-Lines: 2
AAAAC3NzaC1lZDI1NTE5AAAAIN7fuKSIM5TbAX/1I1Ts3tfyo5eEs7JpmKsegHs/
9fIi
Private-Lines: 1
0cPG5BR80jQcJmHKs6IjpHS3R4/CTnudnJB4BcjaqKlRk0l603GVMDzTxkaICCb8
Private-MAC: 381cff136b2516331ff4511cf382533fc14f0aeb
''';

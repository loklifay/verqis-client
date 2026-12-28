// Not collected by `flutter test`: every foundation component in its states.
// Run `flutter test test/design_gallery.dart --update-goldens` (add
// `--dart-define=DESIGN_THEME=light` for the light palette).
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:verqis_client/app/theme/app_theme.dart';
import 'package:verqis_client/app/theme/tokens/tokens.dart';
import 'package:verqis_client/domain/icons/chosen_icon.dart';
import 'package:verqis_client/features/icons/chosen_icon_view.dart';
import 'package:verqis_client/features/settings/privacy_providers.dart';
import 'package:verqis_client/l10n/app_localizations.dart';
import 'package:verqis_client/shared/icons/app_icons.dart';
import 'package:verqis_client/shared/widgets/app_banner.dart';
import 'package:verqis_client/shared/widgets/app_button.dart';
import 'package:verqis_client/shared/widgets/app_card.dart';
import 'package:verqis_client/shared/widgets/app_chip_field.dart';
import 'package:verqis_client/shared/widgets/app_choice.dart';
import 'package:verqis_client/shared/widgets/app_even_row.dart';
import 'package:verqis_client/shared/widgets/app_expandable_section.dart';
import 'package:verqis_client/shared/widgets/app_glyph_button.dart';
import 'package:verqis_client/shared/widgets/app_section.dart';
import 'package:verqis_client/shared/widgets/app_hint.dart';
import 'package:verqis_client/shared/widgets/app_hold_button.dart';
import 'package:verqis_client/shared/widgets/app_list_tile.dart';
import 'package:verqis_client/shared/widgets/app_selection.dart';
import 'package:verqis_client/shared/widgets/app_selection_bar.dart';
import 'package:verqis_client/shared/widgets/app_stage.dart';
import 'package:verqis_client/shared/widgets/app_status_chain.dart';
import 'package:verqis_client/shared/widgets/message_kind.dart';

import 'design_support.dart';

const double _column = 380;

enum _Kill { always, connected, off }

enum _Way { tunnel, bypass }

enum _Engine { auto, wireguard, xray, awg, none }

class _Sheet extends StatelessWidget {
  const _Sheet({required this.columns});

  final List<List<Widget>> columns;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: context.colors.background,
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, column) in columns.indexed) ...[
            if (index > 0) const SizedBox(width: 24),
            SizedBox(
              width: _column,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (row, block) in column.indexed) ...[
                    if (row > 0) const SizedBox(height: 20),
                    block,
                  ],
                ],
              ),
            ),
          ],
        ],
      ),
    ),
  );
}

class _Caption extends StatelessWidget {
  const _Caption(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(
    text,
    style: context.typography.label.copyWith(color: context.colors.accentText),
  );
}

List<Widget> _choiceTiles() => [
  const _Caption('AppChoiceTiles · two'),
  AppCard(
    padding: EdgeInsets.zero,
    child: AppChoiceTiles<_Way>(
      choices: const [
        AppChoice(
          value: _Way.tunnel,
          title: 'Through the tunnel',
          icon: AppIcons.security,
        ),
        AppChoice(
          value: _Way.bypass,
          title: 'Past the tunnel',
          icon: AppIcons.transport,
        ),
      ],
      value: _Way.tunnel,
      onChanged: (_) {},
    ),
  ),
  const _Caption('AppChoiceTiles · three, one disabled'),
  AppCard(
    padding: EdgeInsets.zero,
    child: AppChoiceTiles<_Kill>(
      choices: const [
        AppChoice(
          value: _Kill.always,
          title: 'Always',
          icon: AppIcons.protocol,
          enabled: false,
        ),
        AppChoice(
          value: _Kill.connected,
          title: 'While connected',
          icon: AppIcons.security,
          description:
              'A broken tunnel blocks traffic instead of letting it '
              'out into the open network',
        ),
        AppChoice(value: _Kill.off, title: 'Off', icon: AppIcons.killSwitch),
      ],
      value: _Kill.connected,
      onChanged: (_) {},
    ),
  ),
  const _Caption('AppToggleTile in an AppToggleGrid'),
  AppCard(
    child: AppToggleGrid(
      children: [
        AppToggleTile(
          icon: AppIcons.iconVideo,
          title: 'YouTube',
          description: 'Video and its previews',
          value: true,
          onChanged: (_) {},
        ),
        AppToggleTile(
          icon: AppIcons.site,
          title: 'Discord',
          description: 'Voice, calls and the client',
          value: false,
          onChanged: (_) {},
        ),
        AppToggleTile(
          icon: AppIcons.share,
          title: 'Telegram',
          value: true,
          onChanged: (_) {},
        ),
        const AppToggleTile(
          icon: AppIcons.server,
          title: 'Unavailable',
          value: false,
          onChanged: null,
        ),
      ],
    ),
  ),
];

List<Widget> _choiceRows() => [
  const _Caption('AppChoiceList · captions, one disabled'),
  AppCard(
    padding: EdgeInsets.zero,
    child: AppChoiceList<_Engine>(
      choices: const [
        AppChoice(
          value: _Engine.auto,
          title: 'Chosen by the server',
          icon: AppIcons.server,
        ),
        AppChoice(
          value: _Engine.wireguard,
          title: 'WireGuard',
          icon: AppIcons.protocol,
          caption: 'No. 1 in the search',
          description:
              'The kernel engine where there is one, the userspace '
              'one elsewhere',
        ),
        AppChoice(
          value: _Engine.xray,
          title: 'XRay',
          icon: AppIcons.transport,
          caption: 'Won’t fit in the link: routing',
          description: 'Only the chosen one says this',
        ),
        AppChoice(
          value: _Engine.awg,
          title: 'AmneziaWG',
          icon: AppIcons.security,
          description: 'Needs the service, which is not installed',
          enabled: false,
        ),
      ],
      value: _Engine.wireguard,
      onChanged: (_) {},
    ),
  ),
  const _Caption('AppChoiceList · a figure at the end of the title'),
  AppCard(
    padding: EdgeInsets.zero,
    child: AppChoiceList<_Engine>(
      choices: const [
        AppChoice(
          value: _Engine.wireguard,
          title: 'Cloudflare',
          caption: '1.1.1.1 · 1.0.0.1',
          figure: '12 ms',
        ),
        AppChoice(
          value: _Engine.xray,
          title: 'A resolver whose name runs past the end of its row',
          caption: '9.9.9.9 · 149.112.112.112',
          figure: '140 ms',
        ),
        AppChoice(
          value: _Engine.awg,
          title: 'AdGuard',
          caption: '94.140.14.14',
          figure: 'No answer',
        ),
      ],
      value: _Engine.wireguard,
      onChanged: (_) {},
    ),
  ),
  const _Caption('AppChoiceRow among other rows'),
  AppCard(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        AppSwitchTile(title: 'A switch row', value: true, onChanged: (_) {}),
        AppChoiceRow<_Engine>(
          choice: const AppChoice(value: _Engine.auto, title: 'Chosen row'),
          selected: true,
          onTap: () {},
        ),
        AppChoiceRow<_Engine>(
          choice: const AppChoice(value: _Engine.none, title: 'Another row'),
          selected: false,
          onTap: () {},
        ),
      ],
    ),
  ),
  const _Caption('AppChoiceRow · a picture takes the colour of the fill'),
  AppCard(
    padding: EdgeInsets.zero,
    child: Column(
      children: [
        AppChoiceRow<_Engine>(
          choice: const AppChoice(
            value: _Engine.auto,
            title: 'Home server',
            caption: 'home.example.org',
            leading: ChosenIconView(
              icon: SymbolIcon(IconSymbol.home),
              size: AppIconSize.md,
            ),
          ),
          selected: true,
          onTap: () {},
        ),
        AppChoiceRow<_Engine>(
          choice: const AppChoice(
            value: _Engine.none,
            title: 'Work server',
            caption: 'work.example.org',
            leading: ChosenIconView(
              icon: SymbolIcon(IconSymbol.work),
              size: AppIconSize.md,
            ),
          ),
          selected: false,
          onTap: () {},
        ),
      ],
    ),
  ),
];

List<Widget> _flushRows() => [
  const _Caption('Rows with flush among padded content of a card'),
  AppCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Builder(
          builder: (context) =>
              Text('Ports 40000-40100', style: context.typography.body),
        ),
        AppSwitchTile(
          title: 'Hop between ports',
          subtitle: 'The port changes every few minutes',
          value: true,
          onChanged: (_) {},
          flush: true,
        ),
        AppCheckboxTile(
          title: 'Bypass DPI as well',
          value: false,
          onChanged: (_) {},
          flush: true,
        ),
        AppSwitchTile(
          title: 'Knock before connecting',
          subtitle: '203.0.113.7:4242',
          subtitlePrivacy: PrivacyCategory.addresses,
          value: false,
          onChanged: (_) {},
          flush: true,
        ),
      ],
    ),
  ),
];

const int _flipFrames = 5;

List<Widget> _toggles() => [
  const _Caption('AppSwitch · off to on, a quarter of motion.sheet apart'),
  AppCard(
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (var frame = 0; frame < _flipFrames; frame++)
          _FlipSample(key: ValueKey('flip-$frame')),
      ],
    ),
  ),
  const _Caption('AppCheckbox · off, on, disabled'),
  AppCard(
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        AppCheckbox(value: false, onChanged: (_) {}, label: null),
        AppCheckbox(value: true, onChanged: (_) {}, label: null),
        const AppCheckbox(value: true, onChanged: null, label: null),
      ],
    ),
  ),
];

List<Widget> _stages() => [
  const _Caption('AppStage · on, with exhibits'),
  AppStage(
    title: 'DPI bypass',
    status: 'Works while the tunnel is up',
    tone: AppStatusTone.good,
    value: true,
    onChanged: (_) {},
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppStageWell.picture(
          onTap: () {},
          picture: Builder(
            builder: (context) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Split the name', style: context.typography.body),
                Text(
                  'The site name leaves in two packets',
                  style: context.typography.label.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        AppEvenRow(
          children: [
            AppStageWell(
              icon: AppIcons.iconVideo,
              title: '2 services',
              onTap: () {},
            ),
            AppStageWell(
              icon: AppIcons.download,
              title: 'zapret2',
              detail: 'Not installed',
              tone: AppStatusTone.warning,
              onTap: () {},
            ),
          ],
        ),
      ],
    ),
  ),
  const _Caption('AppStage · off, folded'),
  AppStage(title: 'DPI bypass', status: 'Off', value: false, onChanged: (_) {}),
  const _Caption('AppStage · a trailing widget'),
  AppStage(
    title: 'Resolver',
    status: 'Answers in 24 ms',
    tone: AppStatusTone.good,
    trailing: AppButton(
      label: 'Measure',
      variant: AppButtonVariant.text,
      onPressed: () {},
    ),
    child: const AppStageWell(
      icon: AppIcons.server,
      title: '1.1.1.1',
      monospace: true,
    ),
  ),
  const _Caption('AppStageWell · a share filled'),
  const AppEvenRow(
    children: [
      AppStageWell(
        icon: AppIcons.quota,
        title: '250 KB of 2 MB',
        detail: 'Tunnel log',
        fill: 250 / 2048,
      ),
      AppStageWell(
        icon: AppIcons.quota,
        title: '1.8 MB of 2 MB',
        detail: 'Nearly full',
        tone: AppStatusTone.warning,
        fill: 0.9,
      ),
    ],
  ),
  const _Caption('AppStageWell · covered values, and wells that copy'),
  const AppStageWell(
    icon: AppIcons.transportWifi,
    title: 'Home-5G',
    titlePrivacy: PrivacyCategory.names,
    detail: '192.168.1.0/24 · 192.168.1.1',
    detailPrivacy: PrivacyCategory.addresses,
    tone: AppStatusTone.good,
  ),
  AppStageWell(
    title: 'socks5h://127.0.0.1:1080',
    monospace: true,
    onTap: () {},
    action: (glyph: AppIcons.copy, hint: 'Copy'),
  ),
  AppStageWell(
    title: 'http://192.168.1.5:1080',
    monospace: true,
    titlePrivacy: PrivacyCategory.addresses,
    onTap: () {},
    action: (glyph: AppIcons.copy, hint: 'Copy'),
  ),
  const _Caption('AppStageWell · sealed secrets, one shown by its eye'),
  AppStageWell(
    title: 'cPrivateKeyOfTheClient0123456789abcdefghij=',
    detail: 'Client private key',
    monospace: true,
    titlePrivacy: PrivacyCategory.secrets,
    sealed: true,
    onTap: () {},
    action: (glyph: AppIcons.copy, hint: 'Copy'),
  ),
  AppStageWell(
    key: const ValueKey('sealed-shown'),
    title: 'pSharedKeyOfThisAccess0123456789abcdefghi=',
    detail: 'Preshared key',
    monospace: true,
    titlePrivacy: PrivacyCategory.secrets,
    sealed: true,
    onTap: () {},
    action: (glyph: AppIcons.copy, hint: 'Copy'),
  ),
  const _Caption('AppStageWell · a picture for its mark'),
  AppStageWell(
    leading: const ChosenIconView(
      icon: SymbolIcon(IconSymbol.home),
      size: AppIconSize.md,
    ),
    title: 'Home server',
    detail: 'Server',
    onTap: () {},
  ),
  const _Caption('AppStatusLine outside a stage, wrapping'),
  const AppStatusLine(
    text: 'Listening on 127.0.0.1:1443, and handing every datacenter on',
    tone: AppStatusTone.good,
  ),
  const _Caption('AppStatusLine · leading somewhere, then over an AppHint'),
  AppStatusLine(text: 'No resolver on the server', onTap: () {}),
  const Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Padding(
        padding: EdgeInsets.symmetric(horizontal: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppStatusLine(
              text: 'The second channel sends copies; no answers come back',
              tone: AppStatusTone.good,
            ),
            AppStatusLine(text: 'Packet size in this session: 1280'),
          ],
        ),
      ),
      AppHint(
        title:
            'Every packet goes both ways, so a network change '
            'does not break the session',
      ),
    ],
  ),
  const _Caption('AppStatusLine · details, folded and unfolded'),
  const AppStatusLine(
    text: 'Names in force partly',
    tone: AppStatusTone.warning,
    details: 'Some rules wait for the next connection.',
  ),
  const AppStatusLine(
    key: ValueKey('unfolded'),
    text: 'The tunnel carries nothing',
    tone: AppStatusTone.warning,
    details: 'Every rule sends its traffic past the tunnel.',
  ),
  const _Caption('AppStage · a bare chain on it, a step named'),
  const AppStage(
    title: 'Path of traffic',
    status: 'Set up · answered 2 min ago',
    tone: AppStatusTone.good,
    child: AppStatusChain.onStage(
      steps: [
        AppStatusStep(icon: AppIcons.devicePhone, title: 'Device'),
        AppStatusStep(
          icon: AppIcons.server,
          title: 'Amsterdam',
          titlePrivacy: PrivacyCategory.names,
          detail: 'Entry',
        ),
        AppStatusStep(
          icon: AppIcons.server,
          title: 'Frankfurt',
          titlePrivacy: PrivacyCategory.names,
          detail: 'Exit',
          tone: AppStatusTone.good,
        ),
        AppStatusStep(icon: AppIcons.site, title: 'Internet'),
      ],
    ),
  ),
  const _Caption('AppStatusChain, unchanged'),
  AppStatusChain(
    label: 'Answering now',
    steps: [
      AppStatusStep(
        icon: AppIcons.security,
        title: 'Tunnel',
        detail: 'Encrypted',
        tone: AppStatusTone.good,
        onTap: () {},
      ),
      const AppStatusStep(
        icon: AppIcons.server,
        title: '1.1.1.1',
        monospace: true,
      ),
    ],
  ),
];

List<Widget> _notes() => [
  const _Caption('AppSection · label, action, footnote'),
  AppSection(
    label: 'Resolvers',
    action: AppButton(
      label: 'Measure',
      variant: AppButtonVariant.text,
      onPressed: () {},
    ),
    footnote: const AppHint(
      title: 'Names decide every connection',
      text:
          'A rule on a name is checked against the name the connection '
          'gave. Until it gives one, the connection follows the rule for '
          'its address.',
      rememberAs: 'gallery-open',
    ),
    child: AppCard(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          AppListTile(title: 'Cloudflare', subtitle: '1.1.1.1', onTap: () {}),
          AppListTile(title: 'Quad9', subtitle: '9.9.9.9', onTap: () {}),
        ],
      ),
    ),
  ),
  const _Caption('AppSection · with and without an action, same rhythm'),
  Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Expanded(
        child: AppSection(
          label: 'Names',
          action: AppButton(
            label: 'Measure',
            icon: AppIcons.measure,
            variant: AppButtonVariant.text,
            onPressed: () {},
          ),
          child: const AppCard(child: Text('Rows')),
        ),
      ),
      const SizedBox(width: 12),
      const Expanded(
        child: AppSection(
          label: 'Ports',
          child: AppCard(child: Text('Rows')),
        ),
      ),
    ],
  ),
  const _Caption('AppHint · folded, and a line without a paragraph'),
  const AppHint(
    title: 'The server keeps no logs',
    text: 'Nothing about connections is written on the server.',
  ),
  const AppHint(title: 'Takes effect on the next connection'),
  const _Caption('AppHint · a covered paragraph, unfolded'),
  const AppHint(
    title: 'Examples',
    text: 'youtube.com\n10.0.0.0/8\n...and 12 more',
    textPrivacy: PrivacyCategory.rules,
  ),
  const _Caption('AppExpandableSection · folded, and unfolded in its card'),
  AppExpandableSection(
    id: 'folded',
    icon: AppIcons.settings,
    title: 'Advanced',
    subtitle: 'Defaults',
    expanded: false,
    onToggle: (_) {},
    child: const SizedBox.shrink(),
  ),
  AppExpandableSection(
    id: 'unfolded',
    icon: AppIcons.more,
    title: 'Other ways',
    subtitle: 'A file, a picture with a QR code and more',
    expanded: true,
    onToggle: (_) {},
    child: AppNavigationTile(
      icon: AppIcons.file,
      title: 'Open a file',
      flush: true,
      onTap: () {},
    ),
  ),
  const _Caption('AppBanner · each kind'),
  const AppBanner(
    kind: AppMessageKind.info,
    title: 'A new version is out',
    message: 'It installs over this one and keeps the settings.',
  ),
  AppBanner(
    kind: AppMessageKind.warning,
    title: 'The file holds keys',
    message: 'The backup carries SSH passwords and private keys of servers.',
    action: AppButton(label: 'Install', onPressed: () {}),
  ),
  const AppBanner(
    kind: AppMessageKind.error,
    title: 'The service does not answer',
    message: 'Reinstalling it brings it back.',
  ),
  const AppBanner(
    kind: AppMessageKind.success,
    message: 'Everything is in place.',
  ),
  const _Caption('AppBanner · a covered detail under the message'),
  const AppBanner(
    kind: AppMessageKind.warning,
    title: 'This config knocks first',
    message: 'Bytes go to these addresses before every connection.',
    detail: '198.51.100.9:1234\n198.51.100.10:4321',
    detailPrivacy: PrivacyCategory.addresses,
  ),
  const _Caption('AppBanner · a hold in place of the action'),
  AppBanner(
    kind: AppMessageKind.warning,
    title: 'A key of this app is left on the machine',
    message: 'It still opens the machine after the password is changed.',
    hold: AppHoldButton(
      label: 'Remove',
      icon: AppIcons.delete,
      onConfirmed: () {},
    ),
  ),
  const AppBanner(
    kind: AppMessageKind.tip,
    title: 'A faster way',
    message: 'Hold the server to move it into a group.',
  ),
  const AppBanner(
    kind: AppMessageKind.important,
    title: 'Read before switching',
    message: 'The strict mode keeps its filters after the app is closed.',
  ),
];

List<Widget> _confirm() => [
  const _Caption('AppHoldButton · idle'),
  AppHoldButton(
    label: 'Hold to delete 2 copies',
    icon: AppIcons.delete,
    onConfirmed: () {},
  ),
  const _Caption('AppHoldButton · held halfway'),
  AppHoldButton(
    key: const ValueKey('held'),
    label: 'Hold to delete 2 copies',
    icon: AppIcons.delete,
    onConfirmed: () {},
  ),
  const _Caption('AppHoldButton · after a short press, and a warning tone'),
  Builder(
    builder: (context) => AppHoldButton(
      key: const ValueKey('tapped'),
      label: 'Hold to reset the section',
      tone: context.colors.warning,
      onConfirmed: () {},
    ),
  ),
  const _Caption('AppHoldButton · working after the hold'),
  const _StillAfterStart(
    child: AppHoldButton(
      label: 'Hold to forget the account',
      icon: AppIcons.delete,
      loading: true,
      onConfirmed: null,
    ),
  ),
  const _Caption('AppHoldButton · disabled'),
  const AppHoldButton(label: 'Hold to delete', onConfirmed: null),
  const _Caption('AppSelectionBar'),
  AppSelectionBar(
    count: 2,
    onSelectAll: () {},
    actions: [
      AppSelectionAction(icon: AppIcons.group, label: 'Move', onPressed: () {}),
      AppSelectionAction(
        icon: AppIcons.delete,
        label: 'Delete',
        danger: true,
        onPressed: () {},
      ),
    ],
    onClose: () {},
  ),
  const _Caption('AppSquareButton · a mark of its own'),
  Align(
    alignment: AlignmentDirectional.centerStart,
    child: AppSquareButton.child(
      label: 'Server icon',
      onPressed: () {},
      child: const ChosenIconView(icon: SymbolIcon(IconSymbol.home)),
    ),
  ),
  const _Caption('AppCard · pressable, no rim'),
  AppCard(onTap: () {}, child: const Text('A card that leads somewhere')),
];

List<Widget> _chipFields() => [
  const _Caption('AppChipField · empty'),
  const _ChipFieldSample(chips: [], hint: 'For example, 100.64.5.0/24'),
  const _Caption('AppChipField · chips wrapping, an IPv6 among them'),
  const _ChipFieldSample(
    chips: ['100.64.5.0/24', '198.18.0.0/15', 'fd12:3456:789a::/48'],
    hint: 'For example, 100.64.5.0/24',
  ),
  const _Caption('AppChipField · a refused entry left typed'),
  const _ChipFieldSample(
    chips: ['10.20.0.0/16'],
    hint: 'For example, 10.20.0.0/16',
    typed: '10.20.5.0/24',
    error: 'Already goes through the VPN',
  ),
];

void main() {
  setUpAll(loadDesignFonts);

  final sheets = <String, (double, List<List<Widget>> Function())>{
    'choice': (
      1180,
      () => [
        _choiceTiles(),
        _choiceRows(),
        [..._flushRows(), ..._toggles()],
      ],
    ),
    'stage': (2340, () => [_stages()]),
    'notes': (2100, () => [_notes()]),
    'confirm': (960, () => [_confirm()]),
    'chips': (560, () => [_chipFields()]),
  };

  for (final MapEntry(key: name, value: (height, columns)) in sheets.entries) {
    testWidgets(name, (tester) async {
      final content = columns();
      tester.view.devicePixelRatio = 2;
      tester.view.physicalSize =
          Size(content.length * (_column + 24) + 8, height) * 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            for (final category in PrivacyCategory.values)
              privacyHidesProvider(category).overrideWithValue(
                category == PrivacyCategory.addresses ||
                    category == PrivacyCategory.rules,
              ),
          ],
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: buildAppTheme(
              palette: designTheme == 'light'
                  ? AppColors.light
                  : AppColors.dark,
            ),
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Material(
              color: Colors.transparent,
              child: _Sheet(columns: content),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      TestGesture? held;
      if (name == 'stage') {
        await tester.tap(
          find.descendant(
            of: find.byKey(const ValueKey('sealed-shown')),
            matching: find.byType(AppGlyphButton),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('unfolded')));
        await tester.pumpAndSettle();
      }
      if (name == 'choice') {
        // Each switch flips a step later than the next, so one picture holds the travel.
        final step = const AppMotion().sheet ~/ (_flipFrames - 1);
        for (var frame = _flipFrames - 1; frame > 0; frame--) {
          await tester.tap(find.byKey(ValueKey('flip-$frame')));
          await tester.pump();
          await tester.pump(step);
        }
      }
      if (name == 'notes') {
        await tester.tap(find.text('Names decide every connection'));
        await tester.tap(find.text('Examples'));
        await tester.pumpAndSettle();
      }
      if (name == 'confirm') {
        await tester.tap(find.byKey(const ValueKey('tapped')));
        await tester.pumpAndSettle();
        held = await tester.startGesture(
          tester.getCenter(find.byKey(const ValueKey('held'))),
        );
        await tester.pump();
        await tester.pump(AppHoldButton.holdDuration ~/ 2);
      }

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('../build/design/gallery/$designTheme-$name.png'),
      );
      await held?.up();
      await tester.pumpAndSettle();
    });
  }
}

class _FlipSample extends StatefulWidget {
  const _FlipSample({super.key});

  @override
  State<_FlipSample> createState() => _FlipSampleState();
}

class _FlipSampleState extends State<_FlipSample> {
  bool _value = false;

  @override
  Widget build(BuildContext context) => AppSwitch(
    value: _value,
    onChanged: (value) => setState(() => _value = value),
    label: null,
  );
}

class _ChipFieldSample extends StatefulWidget {
  const _ChipFieldSample({
    required this.chips,
    required this.hint,
    this.typed = '',
    this.error,
  });

  final List<String> chips;
  final String hint;
  final String typed;
  final String? error;

  @override
  State<_ChipFieldSample> createState() => _ChipFieldSampleState();
}

class _ChipFieldSampleState extends State<_ChipFieldSample> {
  late final TextEditingController _typed = TextEditingController(
    text: widget.typed,
  );

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppChipField(
    chips: widget.chips,
    controller: _typed,
    hint: widget.hint,
    errorText: widget.error,
    monospace: true,
    onSubmitted: (_) {},
    onRemove: (_) {},
  );
}

/// Runs a spinner past its first frame, where it is a dot, then stills it so
/// the sheet settles.
class _StillAfterStart extends StatefulWidget {
  const _StillAfterStart({required this.child});

  final Widget child;

  @override
  State<_StillAfterStart> createState() => _StillAfterStartState();
}

class _StillAfterStartState extends State<_StillAfterStart> {
  Timer? _timer;
  bool _running = true;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      const Duration(milliseconds: 600),
      () => setState(() => _running = false),
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      TickerMode(enabled: _running, child: widget.child);
}

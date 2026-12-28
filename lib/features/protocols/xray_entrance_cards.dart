import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/config/xray_settings.dart';
import '../../domain/protocol/protocol_config.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_text_field.dart';
import '../servers/server_labels.dart';

/// The MASQUE entrance, part of the form «Apply» writes. Beside a main
/// entrance over UDP it asks for a port of its own.
class XrayMasqueCard extends StatefulWidget {
  const XrayMasqueCard({
    required this.settings,
    required this.readOnly,
    required this.onChanged,
    required this.onPortChanged,
    super.key,
  });

  final Map<String, Object?> settings;
  final bool readOnly;
  final ValueChanged<bool> onChanged;
  final ValueChanged<String> onPortChanged;

  @override
  State<XrayMasqueCard> createState() => _XrayMasqueCardState();
}

class _XrayMasqueCardState extends State<XrayMasqueCard> {
  late final TextEditingController _port = TextEditingController(
    text: '${xrayMasquePortOf(widget.settings)}',
  );

  @override
  void dispose() {
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final own = xrayMainTakesUdp(widget.settings);
    final on = xrayFlag(widget.settings, XraySettingKeys.masque);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSwitchTile(
                title: l10n.serverProtocolMasque,
                value: on,
                onChanged: widget.readOnly ? null : widget.onChanged,
              ),
              if (own && on)
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    spacing.lg,
                    0,
                    spacing.lg,
                    spacing.lg,
                  ),
                  child: AppTextField(
                    controller: _port,
                    header: l10n.xrayMasquePortLabel,
                    errorText: xrayMasqueOn(widget.settings)
                        ? null
                        : l10n.xrayMasquePortInvalid,
                    enabled: !widget.readOnly,
                    keyboardType: TextInputType.number,
                    inputFormatters: <TextInputFormatter>[
                      FilteringTextInputFormatter.digitsOnly,
                    ],
                    onChanged: (value) => widget.onPortChanged(value.trim()),
                  ),
                ),
            ],
          ),
        ),
        SizedBox(height: spacing.sm),
        own
            ? AppHint(
                title: l10n.xrayMasqueOwnPort(
                  '${xrayMasquePortOf(widget.settings)}',
                ),
                text: l10n.xrayMasqueOwnPortDetails,
              )
            : AppHint(
                title: l10n.xrayMasqueMessage,
                text: l10n.xrayMasqueMessageDetails,
              ),
      ],
    );
  }
}

/// The XDRIVE entrance: the switch is part of the form, and turning it on
/// before Google has granted anything asks [onConnect] first.
class XrayXdriveCard extends StatelessWidget {
  const XrayXdriveCard({
    required this.settings,
    required this.readOnly,
    required this.onChanged,
    required this.onConnect,
    super.key,
  });

  final Map<String, Object?> settings;
  final bool readOnly;
  final ValueChanged<bool> onChanged;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final grant = xrayXdriveGrant(settings);
    final granted = grant != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppCard(
          padding: EdgeInsets.zero,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppSwitchTile(
                title: l10n.serverProtocolXdrive,
                value: xrayXdriveOn(settings),
                onChanged: readOnly
                    ? null
                    : (on) => on && !granted ? onConnect() : onChanged(on),
              ),
              if (!readOnly)
                AppNavigationTile(
                  icon: AppIcons.iconCloud,
                  title: granted
                      ? l10n.xrayXdriveReissue
                      : l10n.xrayXdriveConnect,
                  subtitle: switch (grant) {
                    XrayGoogleDriveGrant() => l10n.xrayXdriveConnected,
                    XrayS3Grant() => l10n.xrayXdriveS3Connected,
                    null => null,
                  },
                  onTap: onConnect,
                ),
            ],
          ),
        ),
        SizedBox(height: context.spacing.sm),
        AppHint(
          title: l10n.xrayXdriveMessage,
          text: l10n.xrayXdriveMessageDetails,
        ),
      ],
    );
  }
}

/// Which entrance this device connects through first. Saved at once, as the
/// server never reads it.
class XrayEntranceChoice extends StatelessWidget {
  const XrayEntranceChoice({
    required this.client,
    required this.onChanged,
    super.key,
  });

  final XrayClientConfig client;
  final ValueChanged<XrayEntrance> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppSection(
      label: l10n.xrayEntranceFirst,
      footnote: AppHint(title: l10n.xrayEntranceFirstMessage),
      child: AppCard(
        padding: EdgeInsets.zero,
        child: AppChoiceList<XrayEntrance>(
          value: client.chosen,
          onChanged: onChanged,
          choices: [
            for (final entrance in XrayEntrance.values)
              if (client.documentOf(entrance) != null)
                AppChoice(value: entrance, title: entranceName(entrance, l10n)),
          ],
        ),
      ),
    );
  }
}

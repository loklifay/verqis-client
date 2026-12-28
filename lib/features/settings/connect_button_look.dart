import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/platform/platform_providers.dart';
import '../../domain/connection/connection_state.dart';
import '../../domain/settings/connect_button_skin.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/app_glyph_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_pressable.dart';
import '../../shared/widgets/app_segmented.dart';
import '../../shared/widgets/app_sheet.dart';
import '../home/connect_button_face.dart';
import '../home/home_stage.dart';
import '../icons/icon_images_providers.dart';
import '../icons/icon_picker.dart';
import 'connect_button_look_providers.dart';

/// Enough for the inside of the button at two and a half pixels per point.
const int _pictureSide = 448;

String connectButtonSkinName(ConnectButtonSkin skin, AppLocalizations l10n) =>
    switch (skin) {
      ConnectButtonSkin.ring => l10n.connectButtonRing,
      ConnectButtonSkin.disc => l10n.connectButtonDisc,
      ConnectButtonSkin.arc => l10n.connectButtonArc,
      ConnectButtonSkin.ticks => l10n.connectButtonTicks,
      ConnectButtonSkin.tile => l10n.connectButtonTile,
    };

/// The skin and the picture of the connect button, as rows of its card.
class ConnectButtonLook extends ConsumerWidget {
  const ConnectButtonLook({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final picture = ref.watch(connectButtonPictureControllerProvider);
    final opensFiles = ref.watch(deviceTraitsControllerProvider).opensDocuments;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppListTile(
          icon: AppIcons.connect,
          title: l10n.appearanceConnectButtonLook,
          subtitle: connectButtonSkinName(
            ref.watch(connectButtonSkinControllerProvider),
            l10n,
          ),
          flush: true,
          onTap: () => unawaited(
            showAppSheet<void>(
              context: context,
              title: l10n.appearanceConnectButtonLook,
              icon: AppIcons.connect,
              builder: (context) => const _SkinSheet(),
            ),
          ),
        ),
        if (opensFiles || picture != null)
          AppListTile(
            icon: AppIcons.picture,
            title: l10n.appearanceConnectButtonPicture,
            subtitle: l10n.appearanceConnectButtonPictureMessage,
            flush: true,
            onTap: opensFiles ? () => unawaited(_choose(context, ref)) : null,
            trailing: picture == null
                ? null
                : AppGlyphButton(
                    icon: AppIcons.close,
                    color: context.colors.textSecondary,
                    tooltip: l10n.appearanceConnectButtonPictureRemove,
                    onPressed: () => unawaited(
                      ref
                          .read(connectButtonPictureControllerProvider.notifier)
                          .select(null),
                    ),
                  ),
          ),
      ],
    );
  }

  Future<void> _choose(BuildContext context, WidgetRef ref) async {
    final worn = ref.read(connectButtonPictureControllerProvider.notifier);
    final picture = await pickIconPicture(context, ref, side: _pictureSide);
    if (picture != null) await worn.select(picture);
  }
}

class _SkinSheet extends ConsumerStatefulWidget {
  const _SkinSheet();

  @override
  ConsumerState<_SkinSheet> createState() => _SkinSheetState();
}

class _SkinSheetState extends ConsumerState<_SkinSheet> {
  static const int _columns = 3;

  ConnectionStatus _status = ConnectionStatus.connected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final worn = ref.watch(connectButtonSkinControllerProvider);
    final digest = ref.watch(connectButtonPictureControllerProvider)?.digest;
    final picture = digest == null
        ? null
        : ref.watch(
            iconImagesControllerProvider.select(
              (state) => state.value?[digest],
            ),
          );

    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: spacing.lg,
      children: [
        AppIconSegmented<ConnectionStatus>(
          value: _status,
          onSelected: (status, _) => setState(() => _status = status),
          segments: [
            AppIconSegment(
              value: ConnectionStatus.disconnected,
              icon: AppIcons.stateDisconnected,
              label: l10n.homeStateDisconnected,
            ),
            AppIconSegment(
              value: ConnectionStatus.connecting,
              icon: AppIcons.reconnect,
              label: l10n.homeStateConnecting,
            ),
            AppIconSegment(
              value: ConnectionStatus.connected,
              icon: AppIcons.stateConnected,
              label: l10n.homeStateConnected,
            ),
            AppIconSegment(
              value: ConnectionStatus.failed,
              icon: AppIcons.error,
              label: l10n.homeStateError,
            ),
          ],
        ),
        LayoutBuilder(
          builder: (context, constraints) {
            final gaps = spacing.sm * (_columns - 1);
            return Wrap(
              alignment: WrapAlignment.center,
              spacing: spacing.sm,
              runSpacing: spacing.sm,
              children: [
                for (final skin in ConnectButtonSkin.values)
                  SizedBox(
                    width: ((constraints.maxWidth - gaps) / _columns)
                        .floorToDouble(),
                    child: _SkinCell(
                      label: connectButtonSkinName(skin, l10n),
                      selected: skin == worn,
                      onTap: () => unawaited(
                        ref
                            .read(connectButtonSkinControllerProvider.notifier)
                            .select(skin),
                      ),
                      child: ConnectButtonFace(
                        status: _status,
                        skin: skin,
                        picture: picture,
                        elapsed: HomeStage.elapsed,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _SkinCell extends StatelessWidget {
  const _SkinCell({
    required this.label,
    required this.selected,
    required this.onTap,
    required this.child,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final Widget child;

  static const double _preview = 84;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final spacing = context.spacing;

    return Semantics(
      button: true,
      selected: selected,
      child: AppPressable(
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: context.radii.mdAll,
            border: Border.all(
              color: selected ? colors.accentText : Colors.transparent,
              width: 2,
            ),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: spacing.xs,
              vertical: spacing.md,
            ),
            child: Column(
              spacing: spacing.sm,
              children: [
                ExcludeSemantics(
                  child: SizedBox.square(
                    dimension: _preview,
                    child: FittedBox(child: child),
                  ),
                ),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: context.typography.label.copyWith(
                    color: selected ? colors.textPrimary : colors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../core/errors.dart';
import '../../core/result.dart';
import '../../data/icons/icon_picture.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/share/share_providers.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_empty_state.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_text_field.dart';
import 'icon_crop_dialog.dart';
import 'icon_images_providers.dart';
import 'chosen_icon_view.dart';

part 'icon_picker.g.dart';

const String _flagDirectory = 'assets/flags/';

/// Enough for the crop dialog at three device pixels per point.
const int _cropSourceSide = 1280;

/// Read from the asset manifest, so no second list of codes can drift.
@Riverpod(keepAlive: true)
Future<List<String>> flagCountries(Ref ref) async {
  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  final codes = [
    for (final asset in manifest.listAssets())
      if (asset.startsWith(_flagDirectory) && asset.endsWith('.png'))
        asset.substring(_flagDirectory.length, asset.length - '.png'.length),
  ]..sort();
  return codes;
}

/// A picture of the user's own, chosen from a file, cropped and stored [side]
/// pixels across. Null when cancelled or refused, which a toast has said.
Future<PictureIcon?> pickIconPicture(
  BuildContext context,
  WidgetRef ref, {
  int side = iconPictureSide,
}) async {
  final l10n = AppLocalizations.of(context);
  final toasts = ref.read(toastQueueProvider.notifier);
  final pictures = ref.read(iconImagesControllerProvider.notifier);
  final Uint8List source;
  switch (await ref.read(fileExchangeProvider).readImageFile()) {
    case Success(value: final Uint8List picked):
      source = picked;
    case Success():
      return null;
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return null;
  }
  final image = await decodePicture(source, longestSide: _cropSourceSide);
  if (image == null) {
    toasts.failure(const FileFailure(FileFailureReason.notAPicture), l10n);
    return null;
  }
  if (!context.mounted) {
    image.dispose();
    return null;
  }
  final crop = await showIconCropDialog(context, image);
  if (crop == null) return null;
  switch (await pictures.add(source, crop: crop, side: side)) {
    case Failure(:final failure):
      toasts.failure(failure, l10n);
      return null;
    case Success(:final value):
      return value;
  }
}

Future<void> showIconPicker({
  required BuildContext context,
  required String title,
  required ChosenIcon? selected,
  required Future<Result<void>> Function(ChosenIcon icon) onPicked,
  bool flags = true,
  bool pictures = false,
}) => showAppSheet<void>(
  context: context,
  title: title,
  scrolls: false,
  builder: (context) => _IconPicker(
    selected: selected,
    onPicked: onPicked,
    flags: flags,
    pictures: pictures,
  ),
);

class _IconPicker extends ConsumerStatefulWidget {
  const _IconPicker({
    required this.selected,
    required this.onPicked,
    required this.flags,
    required this.pictures,
  });

  final ChosenIcon? selected;
  final Future<Result<void>> Function(ChosenIcon icon) onPicked;
  final bool flags;

  /// A picture of one's own: kept on this device, so only for local records.
  final bool pictures;

  @override
  ConsumerState<_IconPicker> createState() => _IconPickerState();
}

class _IconPickerState extends ConsumerState<_IconPicker> {
  final TextEditingController _search = TextEditingController();

  /// Carries the field, focus and input connection included, between the two
  /// layouts: a field built anew would drop the keyboard that switched them.
  final GlobalKey _searchField = GlobalKey();
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _select(ChosenIcon icon) async {
    final l10n = AppLocalizations.of(context);
    final navigator = Navigator.of(context);
    final toasts = ref.read(toastQueueProvider.notifier);
    final result = await widget.onPicked(icon);
    if (result case Failure(:final failure)) {
      toasts.failure(failure, l10n);
      return;
    }
    if (navigator.canPop()) navigator.pop();
  }

  Future<void> _fromFile() async {
    final picture = await pickIconPicture(context, ref);
    if (picture != null && mounted) await _select(picture);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final selected = widget.selected;
    final countries = ref.watch(flagCountriesProvider);
    final needle = _query.trim().toLowerCase();
    final search = AppTextField(
      key: _searchField,
      controller: _search,
      hint: l10n.iconFlagsSearch,
      prefix: Icon(
        AppIcons.search,
        size: AppIconSize.md,
        color: context.colors.textMuted,
      ),
      onChanged: (value) => setState(() => _query = value),
    );
    final flags = _FlagGrid(
      countries: countries,
      needle: needle,
      selected: selected,
      onSelected: _select,
    );

    // Over a phone keyboard the results take the whole sheet, at full height so its top does not jump.
    if (widget.flags && MediaQuery.viewInsetsOf(context).bottom > 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: EdgeInsets.symmetric(horizontal: spacing.lg),
              child: flags,
            ),
          ),
          SizedBox(height: spacing.md),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: spacing.lg),
            child: search,
          ),
        ],
      );
    }

    return SingleChildScrollView(
      padding: EdgeInsets.symmetric(horizontal: spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.pictures &&
              ref.watch(deviceTraitsControllerProvider).opensDocuments)
            AppListTile(
              title: l10n.iconFromFile,
              icon: AppIcons.picture,
              onTap: _fromFile,
              flush: true,
            ),
          Wrap(
            spacing: spacing.sm,
            runSpacing: spacing.sm,
            children: [
              if (selected case final PictureIcon picture)
                _IconCell(
                  selected: true,
                  onTap: () => _select(picture),
                  child: ChosenIconView(icon: picture),
                ),
              for (final symbol in IconSymbol.values)
                _IconCell(
                  selected: selected == SymbolIcon(symbol),
                  onTap: () => _select(SymbolIcon(symbol)),
                  child: ChosenIconView(
                    icon: SymbolIcon(symbol),
                    color: context.colors.textPrimary,
                  ),
                ),
            ],
          ),
          if (widget.flags) ...[
            SizedBox(height: spacing.lg),
            AppSection(
              label: l10n.iconFlags,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  search,
                  SizedBox(height: spacing.md),
                  flags,
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _FlagGrid extends StatelessWidget {
  const _FlagGrid({
    required this.countries,
    required this.needle,
    required this.selected,
    required this.onSelected,
  });

  final AsyncValue<List<String>> countries;
  final String needle;
  final ChosenIcon? selected;
  final Future<void> Function(ChosenIcon icon) onSelected;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    return switch (countries) {
      AsyncData<List<String>>(:final value)
          when !value.any((country) => country.startsWith(needle)) =>
        AppEmptyState(
          icon: AppIcons.search,
          title: AppLocalizations.of(context).commonNothingFound,
        ),
      AsyncData<List<String>>(:final value) => Wrap(
        spacing: spacing.sm,
        runSpacing: spacing.sm,
        children: [
          for (final country in value)
            if (country.startsWith(needle))
              _IconCell(
                selected: selected == FlagIcon(country),
                onTap: () => onSelected(FlagIcon(country)),
                // Romania and Chad differ by a shade of blue.
                label: country.toUpperCase(),
                child: FlagView(countryCode: country, size: AppIconSize.lg),
              ),
        ],
      ),
      AsyncError() => Text(
        AppLocalizations.of(context).iconFlagsMissing,
        style: context.typography.label.copyWith(
          color: context.colors.textMuted,
        ),
      ),
      _ => const AppBusy(),
    };
  }
}

class _IconCell extends StatelessWidget {
  const _IconCell({
    required this.child,
    required this.selected,
    required this.onTap,
    this.label,
  });

  final Widget child;
  final bool selected;
  final VoidCallback onTap;
  final String? label;

  static const double _size = 48;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;

    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? colors.surfaceRaised : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: context.radii.mdAll,
          side: selected
              ? BorderSide(color: colors.accentText, width: 2)
              : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: _size,
            height: label == null ? _size : _size + 14,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                child,
                if (label case final String code) ...[
                  const SizedBox(height: 2),
                  Text(
                    code,
                    style: context.typography.label.copyWith(
                      color: colors.textMuted,
                      fontSize: 10,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

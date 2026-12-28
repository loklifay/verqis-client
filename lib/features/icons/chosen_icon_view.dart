import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/icons/chosen_icon.dart';
import '../../shared/icons/app_icons.dart';
import 'icon_images_providers.dart';

/// Symbols follow the ambient icon colour unless [color] is given. Flags and
/// pictures keep their own.
class ChosenIconView extends StatelessWidget {
  const ChosenIconView({
    required this.icon,
    this.size = AppIconSize.lg,
    this.color,
    this.fallback,
    super.key,
  });

  final ChosenIcon? icon;
  final double size;
  final Color? color;

  final ChosenIcon? fallback;

  @override
  Widget build(BuildContext context) {
    final resolved = icon ?? fallback ?? ChosenIcon.fallback;
    final foreground =
        color ?? IconTheme.of(context).color ?? context.colors.textPrimary;

    return switch (resolved) {
      SymbolIcon(:final symbol) => Icon(
        _symbolGlyph(symbol),
        size: size,
        color: foreground,
      ),
      FlagIcon(:final countryCode) => FlagView(
        countryCode: countryCode,
        size: size,
        fallbackColor: foreground,
      ),
      PictureIcon(:final digest) => _PictureView(
        digest: digest,
        size: size,
        fallbackColor: foreground,
      ),
    };
  }
}

class FlagView extends StatelessWidget {
  const FlagView({
    required this.countryCode,
    required this.size,
    this.fallbackColor,
    super.key,
  });

  final String countryCode;
  final double size;
  final Color? fallbackColor;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(size * 0.18),
    child: Image.asset(
      'assets/flags/$countryCode.png',
      width: size,
      height: size * 0.6,
      fit: BoxFit.cover,
      filterQuality: FilterQuality.medium,
      // The config may come from a build with more flags.
      errorBuilder: (context, error, stackTrace) => Icon(
        AppIcons.server,
        size: size,
        color: fallbackColor ?? context.colors.textPrimary,
      ),
    ),
  );
}

/// A picture the backup did not bring falls back to the plain server glyph.
class _PictureView extends ConsumerWidget {
  const _PictureView({
    required this.digest,
    required this.size,
    required this.fallbackColor,
  });

  final String digest;
  final double size;
  final Color fallbackColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bytes = ref.watch(
      iconImagesControllerProvider.select((state) => state.value?[digest]),
    );
    if (bytes == null) {
      return Icon(AppIcons.server, size: size, color: fallbackColor);
    }
    final pixels = (size * MediaQuery.devicePixelRatioOf(context)).ceil();
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.18),
      child: Image.memory(
        bytes,
        width: size,
        height: size,
        fit: BoxFit.cover,
        cacheWidth: pixels,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}

IconData _symbolGlyph(IconSymbol symbol) => switch (symbol) {
  IconSymbol.server => AppIcons.server,
  IconSymbol.globe => AppIcons.dns,
  IconSymbol.shield => AppIcons.security,
  IconSymbol.home => AppIcons.iconHome,
  IconSymbol.work => AppIcons.iconWork,
  IconSymbol.cloud => AppIcons.iconCloud,
  IconSymbol.fast => AppIcons.iconFast,
  IconSymbol.play => AppIcons.iconPlay,
  IconSymbol.desktop => AppIcons.themeSystem,
  IconSymbol.mobile => AppIcons.iconMobile,
  IconSymbol.laptop => AppIcons.iconLaptop,
  IconSymbol.tablet => AppIcons.iconTablet,
  IconSymbol.computer => AppIcons.iconComputer,
  IconSymbol.tv => AppIcons.iconTv,
  IconSymbol.console => AppIcons.iconConsole,
  IconSymbol.watch => AppIcons.iconWatch,
  IconSymbol.router => AppIcons.iconRouter,
  IconSymbol.nas => AppIcons.iconNas,
  IconSymbol.printer => AppIcons.iconPrinter,
  IconSymbol.camera => AppIcons.iconCamera,
  IconSymbol.speaker => AppIcons.iconSpeaker,
  IconSymbol.headphones => AppIcons.iconHeadphones,
  IconSymbol.lamp => AppIcons.iconLamp,
  IconSymbol.car => AppIcons.iconCar,
  IconSymbol.rocket => AppIcons.iconRocket,
  IconSymbol.anchor => AppIcons.iconAnchor,
  IconSymbol.compass => AppIcons.iconCompass,
  IconSymbol.satellite => AppIcons.iconSatellite,
  IconSymbol.lock => AppIcons.protocol,
  IconSymbol.star => AppIcons.iconStar,
  IconSymbol.office => AppIcons.iconOffice,
  IconSymbol.study => AppIcons.iconStudy,
  IconSymbol.bank => AppIcons.iconBank,
  IconSymbol.family => AppIcons.iconFamily,
  IconSymbol.video => AppIcons.iconVideo,
  IconSymbol.music => AppIcons.iconMusic,
  IconSymbol.news => AppIcons.iconNews,
  IconSymbol.chat => AppIcons.iconChat,
  IconSymbol.storage => AppIcons.iconStorage,
  IconSymbol.network => AppIcons.iconNetwork,
  IconSymbol.travel => AppIcons.iconTravel,
  IconSymbol.nature => AppIcons.iconNature,
  IconSymbol.night => AppIcons.iconNight,
  IconSymbol.day => AppIcons.iconDay,
  IconSymbol.fire => AppIcons.iconFire,
  IconSymbol.frost => AppIcons.iconFrost,
  IconSymbol.shopping => AppIcons.iconShopping,
  IconSymbol.mail => AppIcons.iconMail,
  IconSymbol.code => AppIcons.iconCode,
  IconSymbol.finance => AppIcons.iconFinance,
  IconSymbol.user => AppIcons.iconUser,
  IconSymbol.child => AppIcons.iconChild,
  IconSymbol.pet => AppIcons.iconPet,
  IconSymbol.guest => AppIcons.iconGuest,
  IconSymbol.heart => AppIcons.iconHeart,
  IconSymbol.robot => AppIcons.iconRobot,
  IconSymbol.coffee => AppIcons.iconCoffee,
  IconSymbol.sport => AppIcons.iconSport,
  IconSymbol.gift => AppIcons.iconGift,
  IconSymbol.trophy => AppIcons.iconTrophy,
};

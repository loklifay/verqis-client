import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../shared/icons/app_icons.dart';
import 'apps_providers.dart';

/// [packageName] is a package on the phone and an executable path on the
/// desktop, and the key the bytes are cached under.
class InstalledAppIcon extends ConsumerWidget {
  const InstalledAppIcon({
    required this.packageName,
    required this.hasIcon,
    this.size = 32,
    super.key,
  });

  final String packageName;
  final bool hasIcon;

  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!hasIcon) return _placeholder(context);

    final bytes = ref.watch(appIconProvider(packageName)).value;
    if (bytes == null) return _placeholder(context);

    return Image.memory(
      bytes,
      width: size,
      height: size,
      filterQuality: FilterQuality.medium,
      errorBuilder: (context, error, stackTrace) => _placeholder(context),
    );
  }

  Widget _placeholder(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: Icon(
      AppIcons.application,
      size: size * 0.625,
      color: context.colors.textMuted,
    ),
  );
}

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../icons/app_icons.dart';

/// [tip] offers a better way of doing the same thing, [important] must not be
/// missed, and the last three report an outcome.
enum AppMessageKind { info, tip, important, success, warning, error }

extension AppMessageKindStyle on AppMessageKind {
  Color color(AppColors colors) => switch (this) {
    AppMessageKind.info => colors.accentText,
    AppMessageKind.tip => colors.success,
    AppMessageKind.important => colors.emphasis,
    AppMessageKind.success => colors.success,
    AppMessageKind.warning => colors.warning,
    AppMessageKind.error => colors.danger,
  };

  IconData get icon => switch (this) {
    AppMessageKind.info => AppIcons.info,
    AppMessageKind.tip => AppIcons.tip,
    AppMessageKind.important => AppIcons.important,
    AppMessageKind.success => AppIcons.success,
    AppMessageKind.warning => AppIcons.warning,
    AppMessageKind.error => AppIcons.error,
  };
}

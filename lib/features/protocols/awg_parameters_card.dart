import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';

/// Values fall under [PrivacyCategory.secrets]: one is a key and the rest are
/// the shape of this server's handshake.
class AwgParametersCard extends StatelessWidget {
  const AwgParametersCard({
    required this.parameters,
    this.previous = const <String, String>{},
    super.key,
  });

  /// Aligns the short names. A column sized for `MaxHandshakeAttempts` would
  /// starve the values on a phone, so a pair too wide for one line stands
  /// name over value.
  static const double _nameMinWidth = 56;

  static const String _absent = '—';

  final List<(String, String)> parameters;

  /// When not empty, changed values are marked with the old one written under.
  final Map<String, String> previous;

  bool _changed(String name, String value) =>
      previous.isNotEmpty && previous[name] != value;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typography = context.typography;
    final spacing = context.spacing;

    return DecoratedBox(
      decoration: BoxDecoration(
        color: colors.surfaceSunken,
        borderRadius: context.radii.mdAll,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: spacing.md,
          vertical: spacing.sm,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (name, value) in parameters)
              Padding(
                padding: EdgeInsets.symmetric(vertical: spacing.xs),
                child: Wrap(
                  spacing: spacing.md,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: _nameMinWidth,
                      ),
                      child: Text(
                        name,
                        style: typography.mono.copyWith(
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        PrivateText(
                          value,
                          category: PrivacyCategory.secrets,
                          selectable: true,
                          style: typography.mono.copyWith(
                            color: _changed(name, value)
                                ? colors.accentText
                                : colors.textPrimary,
                          ),
                        ),
                        if (_changed(name, value))
                          PrivateText(
                            previous[name] ?? _absent,
                            category: PrivacyCategory.secrets,
                            style: typography.mono.copyWith(
                              color: colors.textMuted,
                              decoration: TextDecoration.lineThrough,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

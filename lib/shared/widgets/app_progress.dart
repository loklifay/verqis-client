import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';

class AppProgress extends StatelessWidget {
  const AppProgress({this.value, this.label, super.key});

  final double? value;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final caption = label;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: value,
            minHeight: 6,
            backgroundColor: colors.surfaceRaised,
            color: colors.accentText,
          ),
        ),
        if (caption != null) ...[
          SizedBox(height: context.spacing.sm),
          Text(
            caption,
            style: context.typography.label.copyWith(
              color: colors.textSecondary,
            ),
          ),
        ],
      ],
    );
  }
}

class AppBusy extends StatelessWidget {
  const AppBusy({this.label, super.key});

  final String? label;

  @override
  Widget build(BuildContext context) {
    final caption = label;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: context.colors.accentText,
            ),
          ),
          if (caption != null) ...[
            SizedBox(height: context.spacing.lg),
            Text(
              caption,
              style: context.typography.label.copyWith(
                color: context.colors.textSecondary,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }
}

import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/modal_look.dart';
import '../icons/app_icons.dart';
import 'app_button.dart';
import 'app_even_row.dart';
import 'app_hold_button.dart';
import 'app_pressable.dart';
import 'app_selection.dart' show controlDisabledOpacity;

enum AppAnswerRole { dismiss, alternative, act }

/// One answer a dialog offers, told rather than drawn: the dialog draws it as
/// the modal look asks.
@immutable
final class AppAnswer {
  /// What the dialog is for, red and held when the dialog is about danger.
  const AppAnswer({
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
  }) : role = AppAnswerRole.act;

  const AppAnswer.dismiss({required this.label, required this.onPressed})
    : role = AppAnswerRole.dismiss,
      icon = null,
      loading = false;

  /// Another way through, beside the act.
  const AppAnswer.alternative({
    required this.label,
    required this.onPressed,
    this.icon,
    this.loading = false,
  }) : role = AppAnswerRole.alternative;

  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;
  final bool loading;
  final AppAnswerRole role;
}

/// A dialog's answers in the layout, styles and hold the modal look sets.
class ModalAnswers extends StatelessWidget {
  const ModalAnswers({
    required this.answers,
    required this.danger,
    this.icon,
    super.key,
  });

  final List<AppAnswer> answers;
  final bool danger;

  /// The dialog's own icon, which the act may wear.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    if (answers.isEmpty) return const SizedBox.shrink();
    final look = context.modals;
    final dismiss = [
      for (final answer in answers)
        if (answer.role == AppAnswerRole.dismiss) answer,
    ];
    final alternatives = [
      for (final answer in answers)
        if (answer.role == AppAnswerRole.alternative) answer,
    ];
    final acts = [
      for (final answer in answers)
        if (answer.role == AppAnswerRole.act) answer,
    ];
    final gap = context.spacing.xs;

    if (look.answerLayout == ModalAnswerLayout.bar) {
      return _Bar(
        answers: [...dismiss, ...alternatives, ...acts],
        danger: danger,
      );
    }

    final dismissed = [for (final answer in dismiss) _dismissOf(answer, look)];
    final others = [
      for (final answer in alternatives)
        AppButton(
          label: answer.label,
          icon: answer.icon,
          loading: answer.loading,
          variant: AppButtonVariant.tonal,
          onPressed: answer.onPressed,
        ),
    ];
    final acted = [for (final answer in acts) _actOf(answer, look)];

    switch (look.answerLayout) {
      case ModalAnswerLayout.pair:
        return AppEvenRow(children: [...dismissed, ...others, ...acted]);
      case ModalAnswerLayout.stacked:
        return _Column(gap: gap, children: [...acted, ...others, ...dismissed]);
      case ModalAnswerLayout.cross:
        final way = dismiss.isEmpty ? null : dismiss.first;
        if (acted.isEmpty || way == null) {
          return _Column(
            gap: gap,
            children: [...acted, ...others, ...dismissed],
          );
        }
        return _Column(
          gap: gap,
          children: [
            ...others,
            Row(
              children: [
                AppSquareButton(
                  icon: AppIcons.close,
                  label: way.label,
                  onPressed: way.onPressed,
                ),
                SizedBox(width: context.spacing.sm),
                Expanded(
                  child: _Column(gap: gap, children: acted),
                ),
              ],
            ),
          ],
        );
      case ModalAnswerLayout.bar:
        return const SizedBox.shrink();
    }
  }

  Widget _dismissOf(AppAnswer answer, ModalLook look) => AppButton(
    label: answer.label,
    variant: look.cancelStyle == ModalCancelStyle.text
        ? AppButtonVariant.text
        : AppButtonVariant.tonal,
    onPressed: answer.onPressed,
  );

  Widget _actOf(AppAnswer answer, ModalLook look) {
    final glyph = answer.icon ?? (look.actionIcon ? icon : null);
    if (danger && look.holdDanger) {
      return AppHoldButton(
        label: answer.label,
        icon: glyph,
        loading: answer.loading,
        asks: false,
        onConfirmed: answer.onPressed,
      );
    }
    final soft = look.actionStyle == ModalActionStyle.soft;
    return AppButton(
      label: answer.label,
      icon: glyph,
      loading: answer.loading,
      variant: switch ((danger, soft)) {
        (true, true) => AppButtonVariant.softDanger,
        (true, false) => AppButtonVariant.danger,
        (false, true) => AppButtonVariant.soft,
        (false, false) => AppButtonVariant.filled,
      },
      onPressed: answer.onPressed,
    );
  }
}

class _Column extends StatelessWidget {
  const _Column({required this.gap, required this.children});

  final double gap;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    spacing: gap,
    children: children,
  );
}

/// The answers as words on a strip along the card's foot, split by hairlines.
/// The act is last and bold, red when it is about danger.
class _Bar extends StatelessWidget {
  const _Bar({required this.answers, required this.danger});

  final List<AppAnswer> answers;
  final bool danger;

  static const double _height = 52;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typography = context.typography;
    final line = colors.textMuted.withValues(alpha: 0.25);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SizedBox(height: 1, child: ColoredBox(color: line)),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final (index, answer) in answers.indexed) ...[
                if (index > 0)
                  SizedBox(width: 1, child: ColoredBox(color: line)),
                Expanded(
                  child: Semantics(
                    button: true,
                    enabled: answer.onPressed != null,
                    child: Opacity(
                      opacity: answer.onPressed == null
                          ? controlDisabledOpacity
                          : 1,
                      child: AppPressable(
                        onTap: answer.onPressed,
                        borderRadius: context.radii.smAll,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: _height),
                          child: Center(
                            child: Text(
                              answer.label,
                              textAlign: TextAlign.center,
                              style: typography.body.copyWith(
                                color: switch (answer.role) {
                                  AppAnswerRole.act when danger =>
                                    colors.danger,
                                  AppAnswerRole.act => colors.accentText,
                                  _ => colors.textPrimary,
                                },
                                fontWeight: answer.role == AppAnswerRole.act
                                    ? FontWeight.w600
                                    : null,
                                fontVariations: answer.role == AppAnswerRole.act
                                    ? const [FontVariation('wght', 600)]
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

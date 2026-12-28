import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../domain/settings/privacy.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import 'rule_direction_field.dart';
import 'rule_labels.dart';
import 'traffic_providers.dart';

typedef _NewRuleSource = ({String name, RuleSource source});

Future<_NewRuleSource?> _askForRuleSource(
  BuildContext context, {
  required RuleDirection direction,
}) => showAppSheet<_NewRuleSource>(
  context: context,
  title: AppLocalizations.of(context).splitSourceTitle,
  builder: (context) => _SourceForm(direction: direction),
);

Future<void> showRuleSourceSheet(BuildContext context, WidgetRef ref) async {
  final l10n = AppLocalizations.of(context);
  final policy = ref.read(editedTrafficPolicyProvider) ?? TrafficPolicy.empty;
  // A list that goes where everything else goes changes nothing.
  final asked = await _askForRuleSource(
    context,
    direction: policy.listedDirection,
  );
  if (asked == null || !context.mounted) return;

  final toasts = ref.read(toastQueueProvider.notifier);
  toasts.success(l10n.splitSourceAdded);
  await ref
      .read(trafficPolicyControllerProvider.notifier)
      .addRuleSource(name: asked.name, source: asked.source);
}

class _SourceForm extends ConsumerStatefulWidget {
  const _SourceForm({required this.direction});

  final RuleDirection direction;

  @override
  ConsumerState<_SourceForm> createState() => _SourceFormState();
}

class _SourceFormState extends ConsumerState<_SourceForm> {
  final TextEditingController _name = TextEditingController();
  final TextEditingController _url = TextEditingController();

  late RuleDirection _direction = widget.direction;
  RuleSourceSchedule _schedule = RuleSourceSchedule.daily;
  bool _viaTunnel = false;
  String? _error;
  bool _checking = false;
  ListPreview? _preview;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppTextField(
          controller: _name,
          header: l10n.splitGroupName,
          privacy: PrivacyCategory.rules,
          autofocus: true,
        ),
        SizedBox(height: spacing.lg),
        AppTextField(
          controller: _url,
          header: l10n.splitSourceUrl,
          hint: l10n.splitSourceUrlHint,
          errorText: _error,
          helper: l10n.splitSourceWhatLeaves,
          monospace: true,
          keyboardType: TextInputType.url,
          // The answer belongs to the address it was fetched for.
          onChanged: (_) => setState(() {
            _error = null;
            _preview = null;
          }),
        ),
        SizedBox(height: spacing.sm),
        AppButton(
          label: l10n.splitSourceCheck,
          variant: AppButtonVariant.tonal,
          expand: true,
          loading: _checking,
          onPressed: _checking ? null : _check,
        ),
        if (_preview case final ListPreview preview) ...[
          SizedBox(height: spacing.sm),
          _PreviewLines(preview: preview),
        ],
        SizedBox(height: spacing.lg),
        RuleDirectionField(
          direction: _direction,
          onChanged: (direction) => setState(() => _direction = direction),
        ),
        SizedBox(height: spacing.lg),
        AppSection(
          label: l10n.splitSourceSchedule,
          child: AppChoiceList<RuleSourceSchedule>(
            flush: true,
            choices: [
              for (final schedule in RuleSourceSchedule.values)
                AppChoice(
                  value: schedule,
                  title: sourceScheduleLabel(schedule, l10n),
                ),
            ],
            value: _schedule,
            onChanged: (schedule) => setState(() => _schedule = schedule),
          ),
        ),
        SizedBox(height: spacing.lg),
        AppSwitchTile(
          flush: true,
          title: l10n.splitSourceViaTunnel,
          subtitle: l10n.splitSourceViaTunnelNote,
          value: _viaTunnel,
          onChanged: (value) => setState(() => _viaTunnel = value),
        ),
        SizedBox(height: spacing.xl),
        AppButton(label: l10n.commonAdd, expand: true, onPressed: _submit),
      ],
    );
  }

  /// Worth the second request: a list read as the wrong format shows up as a
  /// few rules and many skipped lines before the category exists.
  Future<void> _check() async {
    final l10n = AppLocalizations.of(context);
    final url = ruleSourceUrl(_url.text);
    if (url == null) {
      setState(() {
        _error = l10n.splitSourceUrlInvalid;
        _preview = null;
      });
      return;
    }

    setState(() {
      _checking = true;
      _preview = null;
    });
    final preview = await previewRuleSource(
      await ref.read(ruleSourceFetchProvider)(url),
      direction: _direction,
      l10n: l10n,
    );
    if (!mounted) return;

    setState(() {
      _checking = false;
      _preview = preview;
    });
  }

  void _submit() {
    final l10n = AppLocalizations.of(context);
    final url = ruleSourceUrl(_url.text);
    if (url == null) {
      setState(() => _error = l10n.splitSourceUrlInvalid);
      return;
    }
    final name = _name.text.trim().isEmpty ? url.host : _name.text.trim();
    Navigator.of(context).pop((
      name: name,
      source: RuleSource(
        url: url.toString(),
        direction: _direction,
        schedule: _schedule,
        viaTunnel: _viaTunnel,
      ),
    ));
  }
}

class _PreviewLines extends StatelessWidget {
  const _PreviewLines({required this.preview});

  final ListPreview preview;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final typography = context.typography;
    final failure = preview.failure;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (failure != null)
          Text(failure, style: typography.label.copyWith(color: colors.warning))
        else ...[
          Text(preview.summary ?? '', style: typography.body),
          if (preview.kinds case final String kinds when kinds.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(top: context.spacing.xs),
              child: Text(
                kinds,
                style: typography.label.copyWith(color: colors.textMuted),
              ),
            ),
        ],
      ],
    );
  }
}

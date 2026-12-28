import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/text/ansi.dart';
import '../../data/install/install_output.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/app_expandable_section.dart';
import '../../shared/widgets/text_panel.dart';
import 'setup_providers.dart';

/// Folded by default: the steps above are what most people read.
class InstallOutputPanel extends ConsumerStatefulWidget {
  const InstallOutputPanel({super.key});

  @override
  ConsumerState<InstallOutputPanel> createState() => _InstallOutputPanelState();
}

class _InstallOutputPanelState extends ConsumerState<InstallOutputPanel> {
  static const String _id = 'install-output';

  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final output = ref.watch(installOutputProvider);

    return AppExpandableSection(
      id: _id,
      icon: AppIcons.logs,
      title: l10n.installOutputTitle,
      subtitle: l10n.installOutputSubtitle,
      expanded: _expanded,
      onToggle: (_) => setState(() => _expanded = !_expanded),
      child: SizedBox(height: 220, child: InstallOutputLines(output: output)),
    );
  }
}

class InstallOutputLines extends ConsumerWidget {
  const InstallOutputLines({required this.output, super.key});

  final InstallOutput output;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return ValueListenableBuilder<List<AnsiLine>>(
      valueListenable: output.lines,
      builder: (context, lines, _) {
        final text = lines.map((line) => line.text).join('\n');
        return TextPanel(
          text: text,
          ansiLines: lines,
          placeholder: lines.isEmpty ? l10n.installOutputEmpty : null,
          privacy: PrivacyCategory.addresses,
          reverse: true,
          topAction: PanelAction(
            icon: AppIcons.copy,
            tooltip: l10n.commonCopy,
            onPressed: lines.isEmpty
                ? null
                : () => unawaited(copyText(ref, l10n, text)),
          ),
        );
      },
    );
  }
}

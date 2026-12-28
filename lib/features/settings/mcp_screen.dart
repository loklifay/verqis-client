import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../app/setting_links.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../core/result.dart';
import '../../data/settings/mcp_setup.dart';
import '../../domain/settings/mcp_access.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/toast/failure_toast.dart';
import '../../shared/toast/toast_queue.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_hold_button.dart';
import '../../shared/widgets/app_list_tile.dart';
import '../../shared/widgets/app_reveal.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_section_columns.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/app_text_dialog.dart';
import '../../shared/widgets/message_kind.dart';
import '../../shared/widgets/setting_anchor.dart';
import 'mcp_providers.dart';
import 'privacy_providers.dart';

String _levelLabel(McpLevel level, AppLocalizations l10n) => switch (level) {
  McpLevel.read => l10n.mcpLevelRead,
  McpLevel.control => l10n.mcpLevelControl,
  McpLevel.settings => l10n.mcpLevelSettings,
};

class McpScreen extends ConsumerStatefulWidget {
  const McpScreen({super.key});

  @override
  ConsumerState<McpScreen> createState() => _McpScreenState();
}

class _McpScreenState extends ConsumerState<McpScreen> {
  /// Ephemeral: the level of the next token, the least until chosen.
  McpLevel _level = McpLevel.read;

  bool _issuing = false;

  /// The only time a secret is on screen, as the document keeps its digest.
  String? _issued;

  /// The token whose revocation is unfolded.
  String? _open;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final access = ref.watch(mcpAccessControllerProvider).value;
    if (access == null) {
      return AppScreen(
        title: l10n.screenMcp,
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    return AppScreen(
      title: l10n.screenMcp,
      wide: true,
      child: AppSectionColumns(
        blocks: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SettingAnchor(
                link: SettingLink.applicationMcpEnable,
                child: _McpStage(access: access),
              ),
              SizedBox(height: context.spacing.sm),
              AppHint(title: l10n.mcpEnableMessage),
              AppHint(
                title: l10n.mcpWarningTitle,
                text: l10n.mcpWarning,
                rememberAs: 'mcp-warning',
              ),
            ],
          ),
          _IssueGroup(
            level: _level,
            issuing: _issuing,
            issued: _issued,
            onLevel: (level) => setState(() => _level = level),
            onIssue: () => unawaited(_issue(l10n)),
            onDone: () => setState(() => _issued = null),
          ),
          _TokensGroup(
            tokens: access.tokens,
            open: _open,
            onTap: (token) =>
                setState(() => _open = _open == token.id ? null : token.id),
          ),
        ],
      ),
    );
  }

  Future<void> _issue(AppLocalizations l10n) async {
    if (_issuing) return;
    final name = await showTextDialog(
      context,
      title: l10n.mcpTokenNew,
      header: l10n.mcpTokenName,
      hint: l10n.mcpTokenNameHint,
    );
    if (name == null || name.isEmpty || !mounted) return;
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() {
      _issuing = true;
      _issued = null;
    });
    final secret = await ref
        .read(mcpAccessControllerProvider.notifier)
        .issue(name: name, level: _level);
    if (!mounted) return;
    setState(() {
      _issuing = false;
      _issued = secret;
    });
    if (secret == null) toasts.warning(l10n.mcpUnreadable);
  }
}

/// Whether agents are let in, and the command they start.
class _McpStage extends ConsumerWidget {
  const _McpStage({required this.access});

  final McpAccess access;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final command = '"${consoleBesideWindow().path}" mcp';
    final (status, tone) = switch (access) {
      McpAccess(enabled: false) => (l10n.mcpStatusOff, AppStatusTone.neutral),
      McpAccess(tokens: []) => (l10n.mcpStatusNoTokens, AppStatusTone.warning),
      _ => (l10n.mcpStatusOn, AppStatusTone.good),
    };

    return AppStage(
      title: l10n.mcpEnable,
      status: status,
      tone: tone,
      value: access.enabled,
      onChanged: (enabled) => unawaited(
        ref
            .read(mcpAccessControllerProvider.notifier)
            .setEnabled(enabled: enabled),
      ),
      child: access.enabled
          ? AppStageWell(
              title: command,
              detail: l10n.mcpCommand,
              monospace: true,
              // The path may run through the user's own folder.
              titlePrivacy: PrivacyCategory.addresses,
              onTap: () => unawaited(copyText(ref, l10n, command)),
              action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
            )
          : null,
    );
  }
}

class _IssueGroup extends ConsumerWidget {
  const _IssueGroup({
    required this.level,
    required this.issuing,
    required this.issued,
    required this.onLevel,
    required this.onIssue,
    required this.onDone,
  });

  final McpLevel level;
  final bool issuing;
  final String? issued;
  final ValueChanged<McpLevel> onLevel;
  final VoidCallback onIssue;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final secret = issued;

    return AppSection(
      label: l10n.mcpTokenNew,
      child: AppCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppChoiceTiles<McpLevel>(
              flush: true,
              choices: [
                AppChoice(
                  value: McpLevel.read,
                  title: l10n.mcpLevelRead,
                  icon: AppIcons.reveal,
                  description: l10n.mcpLevelReadMessage,
                ),
                AppChoice(
                  value: McpLevel.control,
                  title: l10n.mcpLevelControl,
                  icon: AppIcons.connect,
                  description: l10n.mcpLevelControlMessage,
                ),
                AppChoice(
                  value: McpLevel.settings,
                  title: l10n.mcpLevelSettings,
                  icon: AppIcons.settings,
                  description: l10n.mcpLevelSettingsMessage,
                ),
              ],
              value: level,
              onChanged: issuing ? null : onLevel,
            ),
            SizedBox(height: spacing.md),
            AppButton(
              label: l10n.mcpTokenIssue,
              icon: AppIcons.create,
              expand: true,
              loading: issuing,
              onPressed: issuing ? null : onIssue,
            ),
            AppReveal(
              child: secret == null
                  ? null
                  : Padding(
                      padding: EdgeInsets.only(top: spacing.md),
                      child: _Issued(secret: secret, onDone: onDone),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The token and the lines that set up a client with it, each copied by a
/// tap.
class _Issued extends ConsumerWidget {
  const _Issued({required this.secret, required this.onDone});

  final String secret;
  final VoidCallback onDone;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final executable = consoleBesideWindow().path;
    final snippets = [
      (label: l10n.mcpToken, text: secret),
      (
        label: l10n.mcpSetupClaudeCode,
        text: claudeCodeSetup(executable: executable, token: secret),
      ),
      (
        label: l10n.mcpSetupCodex,
        text: codexSetup(executable: executable, token: secret),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        AppBanner(
          kind: AppMessageKind.warning,
          title: l10n.mcpTokenIssuedTitle,
          message: l10n.mcpTokenShownOnce,
        ),
        for (final (:label, :text) in snippets) ...[
          SizedBox(height: spacing.sm),
          AppStageWell(
            title: text,
            detail: label,
            monospace: true,
            titlePrivacy: PrivacyCategory.secrets,
            onTap: () => unawaited(copyText(ref, l10n, text)),
            action: (glyph: AppIcons.copy, hint: l10n.commonCopy),
          ),
        ],
        SizedBox(height: spacing.sm),
        AppButton(
          label: l10n.commonClose,
          variant: AppButtonVariant.text,
          onPressed: onDone,
        ),
      ],
    );
  }
}

class _TokensGroup extends ConsumerWidget {
  const _TokensGroup({
    required this.tokens,
    required this.open,
    required this.onTap,
  });

  final List<McpToken> tokens;
  final String? open;
  final ValueChanged<McpToken> onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppSection(
      label: l10n.mcpTokens,
      child: tokens.isEmpty
          ? AppHint(title: l10n.mcpTokensEmpty)
          : AppCard(
              padding: EdgeInsets.zero,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final token in tokens)
                    _TokenRow(
                      token: token,
                      unfolded: open == token.id,
                      onTap: () => onTap(token),
                    ),
                ],
              ),
            ),
    );
  }
}

/// A revoked token cannot come back: its secret was never kept.
class _TokenRow extends ConsumerStatefulWidget {
  const _TokenRow({
    required this.token,
    required this.unfolded,
    required this.onTap,
  });

  final McpToken token;
  final bool unfolded;
  final VoidCallback onTap;

  @override
  ConsumerState<_TokenRow> createState() => _TokenRowState();
}

class _TokenRowState extends ConsumerState<_TokenRow> {
  bool _revoking = false;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final token = widget.token;
    final unfolded = widget.unfolded;
    final day = DateFormat.yMMMd(Localizations.localeOf(context).toString());

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          expanded: unfolded,
          child: AppListTile(
            title: token.name,
            subtitle: [
              _levelLabel(token.level, l10n),
              l10n.mcpTokenCreated(day.format(token.createdAt.toLocal())),
              switch (token.lastUsedAt) {
                final DateTime used => l10n.mcpTokenUsedAt(
                  day.format(used.toLocal()),
                ),
                null => l10n.mcpTokenNeverUsed,
              },
            ].join(' · '),
            icon: AppIcons.textKey,
            trailing: Icon(
              unfolded ? AppIcons.collapse : AppIcons.expand,
              size: AppIconSize.md,
              color: context.colors.textMuted,
            ),
            onTap: widget.onTap,
          ),
        ),
        AppReveal(
          child: unfolded
              ? Padding(
                  padding: EdgeInsets.fromLTRB(
                    spacing.lg,
                    0,
                    spacing.lg,
                    spacing.lg,
                  ),
                  child: AppHoldButton(
                    label: l10n.mcpTokenRevoke,
                    icon: AppIcons.delete,
                    confirmTitle: l10n.mcpTokenRevokeConfirm(token.name),
                    loading: _revoking,
                    onConfirmed: _revoking
                        ? null
                        : () => unawaited(_revoke(l10n)),
                  ),
                )
              : null,
        ),
      ],
    );
  }

  Future<void> _revoke(AppLocalizations l10n) async {
    final toasts = ref.read(toastQueueProvider.notifier);
    setState(() => _revoking = true);
    final revoked = await ref
        .read(mcpAccessControllerProvider.notifier)
        .revoke(widget.token.id);
    if (mounted) setState(() => _revoking = false);
    if (revoked case Failure(:final failure)) toasts.failure(failure, l10n);
  }
}

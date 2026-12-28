import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/ip/ssh_address.dart';
import '../../app/theme/tokens/tokens.dart';
import '../../data/install/server_mover.dart';
import '../../data/ssh/closed_keys.dart';
import '../../domain/server/server.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_card.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_section.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_stage.dart';
import '../../shared/widgets/message_kind.dart';
import '../setup/passphrase_dialog.dart';
import '../setup/ssh_credentials_fields.dart';
import 'migrate_providers.dart';
import 'server_labels.dart';
import 'missing_server_screen.dart';
import 'servers_providers.dart';

enum _Where { sameMachine, otherMachine }

class MigrateScreen extends ConsumerStatefulWidget {
  const MigrateScreen({required this.serverId, super.key});

  final String serverId;

  @override
  ConsumerState<MigrateScreen> createState() => _MigrateScreenState();
}

class _MigrateScreenState extends ConsumerState<MigrateScreen> {
  final TextEditingController _host = TextEditingController();
  final TextEditingController _user = TextEditingController(text: 'root');
  final TextEditingController _secret = TextEditingController();
  final TextEditingController _port = TextEditingController(text: '22');

  _Where _where = _Where.sameMachine;
  bool _retire = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => ref.read(migrateControllerProvider.notifier).clear(),
    );
  }

  @override
  void dispose() {
    _host.dispose();
    _user.dispose();
    _secret.dispose();
    _port.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final server = ref
        .watch(serversControllerProvider)
        .value
        ?.servers
        .withId(widget.serverId);
    if (server == null) {
      return MissingServerScreen(
        title: l10n.screenServerMove,
        icon: AppIcons.transport,
      );
    }

    final progress = ref.watch(migrateControllerProvider);
    final running = progress is MigrationRunning;
    final other = _where == _Where.otherMachine;

    return AppScreen(
      title: l10n.screenServerMove,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (progress != null) ...[
            _Progress(progress: progress),
            SizedBox(height: spacing.lg),
          ],
          AppHint(
            title: l10n.serverMoveIntro,
            text: l10n.serverMoveIntroDetails,
          ),
          SizedBox(height: spacing.lg),
          AppSection(
            label: l10n.serverMoveTarget,
            child: AppCard(
              padding: EdgeInsets.zero,
              child: AppChoiceTiles<_Where>(
                choices: [
                  AppChoice(
                    value: _Where.sameMachine,
                    title: l10n.serverMoveTargetSame,
                    icon: AppIcons.restart,
                    description: l10n.serverMoveSameMessage,
                  ),
                  AppChoice(
                    value: _Where.otherMachine,
                    title: l10n.serverMoveTargetOther,
                    icon: AppIcons.transport,
                    description: l10n.serverMoveOtherMessage,
                  ),
                ],
                value: _where,
                onChanged: running
                    ? null
                    : (value) => setState(() => _where = value),
              ),
            ),
          ),
          if (other) ...[
            SizedBox(height: spacing.lg),
            AppSection(
              label: l10n.serverMoveNewMachine,
              child: AppCard(
                child: SshCredentialsFields(
                  host: _host,
                  port: _port,
                  user: _user,
                  secret: _secret,
                  enabled: !running,
                  onChanged: () => setState(() {}),
                ),
              ),
            ),
            SizedBox(height: spacing.lg),
            AppCard(
              padding: EdgeInsets.zero,
              child: AppSwitchTile(
                title: l10n.serverMoveRetire,
                value: _retire,
                onChanged: running
                    ? null
                    : (bool value) => setState(() => _retire = value),
              ),
            ),
            SizedBox(height: spacing.sm),
            AppHint(title: l10n.serverMoveRetireMessage),
          ],
          SizedBox(height: spacing.lg),
          if (running)
            AppButton(
              label: l10n.serverMoveCancel,
              variant: AppButtonVariant.tonal,
              // Stopping the old machine is past taking back.
              onPressed: progress.stage == MigrationStage.retiring
                  ? null
                  : () => ref.read(migrateControllerProvider.notifier).cancel(),
            )
          else
            AppButton(
              label: l10n.serverMoveStart,
              icon: AppIcons.transport,
              onPressed: _canStart(server)
                  ? () => unawaited(_start(server))
                  : null,
            ),
        ],
      ),
    );
  }

  bool _canStart(Server server) {
    if (server.credentials == null) return false;
    if (_where == _Where.sameMachine) return true;
    return _host.text.trim().isNotEmpty &&
        _user.text.trim().isNotEmpty &&
        _secret.text.isNotEmpty;
  }

  Future<void> _start(Server server) async {
    final existing = server.credentials;
    if (existing == null) return;
    final l10n = AppLocalizations.of(context);
    final address = parseSshAddress(_host.text);
    final typed = ServerCredentials(
      userName: _user.text.trim(),
      secretData: _secret.text,
      port: address.port ?? int.tryParse(_port.text.trim()) ?? 22,
    );

    final passphrases = _where == _Where.sameMachine
        ? noPassphrases
        : await askKeyPassphrases(context, typed);
    if (passphrases == null || !mounted) return;

    final target = _where == _Where.sameMachine
        ? (
            hostName: server.hostName,
            credentials: existing,
            passphrases: passphrases,
            sameMachine: true,
            retireSource: false,
          )
        : (
            hostName: address.host,
            credentials: typed,
            passphrases: passphrases,
            sameMachine: false,
            retireSource: _retire,
          );

    await ref
        .read(migrateControllerProvider.notifier)
        .run(
          server,
          target,
          title: l10n.screenServerMove,
          stageText: (stage) => migrationStageLabel(l10n, stage),
          failureText: (failure) => failure.localized(l10n),
        );
  }
}

/// The stage under way as a stage of its own, how it ended as a block.
class _Progress extends StatelessWidget {
  const _Progress({required this.progress});

  final MigrationProgress progress;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return switch (progress) {
      MigrationRunning(
        :final stage,
        :final containerName,
        :final done,
        :final total,
      ) =>
        AppStage(
          title: l10n.serverMoveProgress,
          status: migrationStageLabel(l10n, stage),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              AppProgress(
                value: total == 0 ? null : (done / total).clamp(0, 1),
              ),
              if (containerName != null) ...[
                SizedBox(height: context.spacing.md),
                AppStageWell(
                  icon: AppIcons.install,
                  title: containerName,
                  detail: l10n.serverMoveContainer,
                ),
              ],
            ],
          ),
        ),
      MigrationSucceeded(sameMachine: true) => AppBanner(
        kind: AppMessageKind.success,
        title: l10n.serverRebuildDone,
        message: l10n.serverRebuildDoneMessage,
      ),
      MigrationSucceeded(:final sourceRetired) => AppBanner(
        kind: sourceRetired ? AppMessageKind.success : AppMessageKind.warning,
        title: l10n.serverMoveDone,
        message: sourceRetired
            ? l10n.serverMoveDoneRetired
            : l10n.serverMoveDoneRunning,
      ),
      MigrationFailed(:final failure, notRolledBack: final List<String> left) =>
        AppBanner(
          kind: AppMessageKind.error,
          title: failure.localized(l10n),
          message: left.isEmpty
              ? l10n.serverRebuildRolledBack
              : l10n.serverRebuildRollbackFailed(left.join(', ')),
        ),
      MigrationFailed(:final failure, :final sourceIsWhole) => AppBanner(
        kind: AppMessageKind.error,
        title: failure.localized(l10n),
        message: sourceIsWhole
            ? l10n.serverMoveFailedWhole
            : l10n.serverMoveFailedHalf,
      ),
      MigrationCancelled(notRolledBack: final List<String> left) => AppBanner(
        kind: left.isEmpty ? AppMessageKind.info : AppMessageKind.error,
        title: l10n.installCancelled,
        message: left.isEmpty
            ? l10n.serverRebuildRolledBack
            : l10n.serverRebuildRollbackFailed(left.join(', ')),
      ),
      MigrationCancelled(:final sourceIsWhole) => AppBanner(
        kind: AppMessageKind.info,
        title: l10n.installCancelled,
        message: sourceIsWhole
            ? l10n.serverMoveFailedWhole
            : l10n.serverMoveFailedHalf,
      ),
    };
  }
}

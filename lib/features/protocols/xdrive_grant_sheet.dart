import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/config/xray_settings.dart';
import '../../data/platform/link_opener.dart';
import '../../domain/settings/privacy.dart';
import '../../l10n/app_localizations.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/l10n/failure_message.dart';
import '../../shared/share/text_handoff.dart';
import '../../shared/widgets/app_banner.dart';
import '../../shared/widgets/app_button.dart';
import '../../shared/widgets/app_progress.dart';
import '../../shared/widgets/app_screen.dart';
import '../../shared/widgets/app_choice.dart';
import '../../shared/widgets/app_hint.dart';
import '../../shared/widgets/app_selection.dart';
import '../../shared/widgets/app_sheet.dart';
import '../../shared/widgets/app_text_field.dart';
import '../../shared/widgets/message_kind.dart';
import 'xdrive_grant_providers.dart';

/// The grant of the storage chosen, or null when the sheet was left. A
/// [replacing] Google grant is revoked before the new one is asked for.
Future<XrayXdriveGrant?> showXdriveGrantSheet(
  BuildContext context, {
  XrayXdriveGrant? replacing,
}) {
  final l10n = AppLocalizations.of(context);
  return showAppSheet<XrayXdriveGrant>(
    context: context,
    title: replacing == null ? l10n.xrayXdriveConnect : l10n.xrayXdriveReissue,
    builder: (context) => _XdriveGrantSheet(replacing: replacing),
  );
}

enum _Storage { googleDrive, s3 }

class _XdriveGrantSheet extends ConsumerStatefulWidget {
  const _XdriveGrantSheet({required this.replacing});

  final XrayXdriveGrant? replacing;

  @override
  ConsumerState<_XdriveGrantSheet> createState() => _XdriveGrantSheetState();
}

class _XdriveGrantSheetState extends ConsumerState<_XdriveGrantSheet> {
  late _Storage _storage = switch (widget.replacing) {
    XrayS3Grant() => _Storage.s3,
    _ => _Storage.googleDrive,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    ref.listen(xdriveGrantControllerProvider, (_, next) {
      if (next case XdriveGrantDone(:final grant)) {
        Navigator.of(context).pop(grant);
      }
    });
    final awaiting =
        ref.watch(xdriveGrantControllerProvider) is XdriveGrantAwaiting;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppChoiceTiles<_Storage>(
          flush: true,
          choices: [
            AppChoice(
              value: _Storage.googleDrive,
              title: l10n.xrayXdriveStorageGoogle,
              icon: AppIcons.iconCloud,
              enabled: !awaiting,
            ),
            AppChoice(
              value: _Storage.s3,
              title: l10n.xrayXdriveStorageS3,
              icon: AppIcons.iconStorage,
              enabled: !awaiting,
            ),
          ],
          value: _storage,
          onChanged: (storage) => setState(() => _storage = storage),
        ),
        if (widget.replacing case final replacing?) ...[
          SizedBox(height: spacing.md),
          AppBanner(
            kind: AppMessageKind.warning,
            message: switch (replacing) {
              XrayGoogleDriveGrant() => l10n.xrayXdriveReissueMessage,
              XrayS3Grant() => l10n.xrayXdriveS3ReissueMessage,
            },
          ),
        ],
        SizedBox(height: spacing.md),
        switch (_storage) {
          _Storage.googleDrive => _GoogleDriveForm(replacing: widget.replacing),
          _Storage.s3 => _S3Form(replacing: widget.replacing),
        },
      ],
    );
  }
}

class _GoogleDriveForm extends ConsumerStatefulWidget {
  const _GoogleDriveForm({required this.replacing});

  final XrayXdriveGrant? replacing;

  @override
  ConsumerState<_GoogleDriveForm> createState() => _GoogleDriveFormState();
}

class _GoogleDriveFormState extends ConsumerState<_GoogleDriveForm> {
  late final XrayGoogleDriveGrant? _previous = switch (widget.replacing) {
    final XrayGoogleDriveGrant grant => grant,
    _ => null,
  };
  late final TextEditingController _clientId = TextEditingController(
    text: _previous?.clientId,
  );
  late final TextEditingController _clientSecret = TextEditingController(
    text: _previous?.clientSecret,
  );

  @override
  void dispose() {
    _clientId.dispose();
    _clientSecret.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final state = ref.watch(xdriveGrantControllerProvider);
    final awaiting = state is XdriveGrantAwaiting;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppHint(
          title: l10n.xrayXdriveSetupTitle,
          text: l10n.xrayXdriveSetup,
          rememberAs: 'xdrive-google-setup',
        ),
        SizedBox(height: spacing.md),
        AppTextField(
          header: l10n.xrayXdriveClientId,
          literal: true,
          controller: _clientId,
          enabled: !awaiting,
          privacy: PrivacyCategory.secrets,
        ),
        SizedBox(height: spacing.sm),
        AppTextField(
          header: l10n.xrayXdriveClientSecret,
          controller: _clientSecret,
          enabled: !awaiting,
          obscureText: true,
          privacy: PrivacyCategory.secrets,
        ),
        SizedBox(height: spacing.md),
        if (state case XdriveGrantFailed(:final failure)) ...[
          AppBanner(
            kind: AppMessageKind.warning,
            message: failure.localized(l10n),
          ),
          SizedBox(height: spacing.md),
        ],
        if (state case XdriveGrantAwaiting(:final code)) ...[
          _Code(code: code.userCode, page: code.verificationUrl),
          SizedBox(height: spacing.md),
          AppProgress(label: l10n.xrayXdriveWaiting),
        ] else
          AppButton(
            label: l10n.xrayXdriveGetCode,
            expand: true,
            onPressed: () => unawaited(
              ref
                  .read(xdriveGrantControllerProvider.notifier)
                  .start(
                    clientId: _clientId.text.trim(),
                    clientSecret: _clientSecret.text.trim(),
                    replacing: widget.replacing,
                  ),
            ),
          ),
      ],
    );
  }
}

/// The keys start empty on a reissue: the point of one is a new pair.
class _S3Form extends ConsumerStatefulWidget {
  const _S3Form({required this.replacing});

  final XrayXdriveGrant? replacing;

  @override
  ConsumerState<_S3Form> createState() => _S3FormState();
}

class _S3FormState extends ConsumerState<_S3Form> {
  late final XrayS3Grant? _previous = switch (widget.replacing) {
    final XrayS3Grant grant => grant,
    _ => null,
  };
  late final TextEditingController _endpoint = TextEditingController(
    text: _previous?.endpoint,
  );
  late final TextEditingController _region = TextEditingController(
    text: _previous?.region,
  );
  late final TextEditingController _bucket = TextEditingController(
    text: _previous?.bucket,
  );
  late final TextEditingController _accessKey = TextEditingController();
  late final TextEditingController _secretKey = TextEditingController();
  late bool _pathStyle = _previous?.pathStyle ?? true;

  /// Problems are shown once a connect was tried, not while typing.
  Set<XrayS3Problem> _problems = const {};

  @override
  void dispose() {
    _endpoint.dispose();
    _region.dispose();
    _bucket.dispose();
    _accessKey.dispose();
    _secretKey.dispose();
    super.dispose();
  }

  void _connect() {
    final endpoint = _endpoint.text.trim();
    final region = _region.text.trim();
    final bucket = _bucket.text.trim();
    final accessKey = _accessKey.text.trim();
    final secretKey = _secretKey.text.trim();
    final problems = xrayS3Problems(
      endpoint: endpoint,
      region: region,
      bucket: bucket,
      pathStyle: _pathStyle,
      accessKey: accessKey,
      secretKey: secretKey,
    );
    setState(() => _problems = problems);
    if (problems.isNotEmpty) return;
    unawaited(
      ref
          .read(xdriveGrantControllerProvider.notifier)
          .connectS3(
            endpoint: endpoint,
            region: region,
            bucket: bucket,
            pathStyle: _pathStyle,
            accessKey: accessKey,
            secretKey: secretKey,
            replacing: widget.replacing,
          ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final spacing = context.spacing;
    final state = ref.watch(xdriveGrantControllerProvider);
    String? problem(XrayS3Problem which, String message) =>
        _problems.contains(which) ? message : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppHint(
          title: l10n.xrayXdriveS3SetupTitle,
          text: l10n.xrayXdriveS3Setup,
          rememberAs: 'xdrive-s3-setup',
        ),
        SizedBox(height: spacing.md),
        AppTextField(
          header: l10n.xrayXdriveS3Endpoint,
          controller: _endpoint,
          hint: 'https://storage.example.com',
          keyboardType: TextInputType.url,
          monospace: true,
          privacy: PrivacyCategory.addresses,
          errorText: problem(
            XrayS3Problem.endpoint,
            l10n.xrayXdriveS3EndpointInvalid,
          ),
        ),
        SizedBox(height: spacing.sm),
        AppTextField(
          header: l10n.xrayXdriveS3Region,
          controller: _region,
          helper: l10n.xrayXdriveS3RegionHelper,
          monospace: true,
          errorText: problem(
            XrayS3Problem.region,
            l10n.xrayXdriveS3RegionInvalid,
          ),
        ),
        SizedBox(height: spacing.sm),
        AppTextField(
          header: l10n.xrayXdriveS3Bucket,
          controller: _bucket,
          monospace: true,
          errorText: problem(
            XrayS3Problem.bucket,
            l10n.xrayXdriveS3BucketInvalid,
          ),
        ),
        SizedBox(height: spacing.sm),
        AppSwitchTile(
          flush: true,
          title: l10n.xrayXdriveS3PathStyle,
          subtitle: l10n.xrayXdriveS3PathStyleSubtitle,
          value: _pathStyle,
          onChanged: (on) => setState(() => _pathStyle = on),
        ),
        SizedBox(height: spacing.sm),
        AppTextField(
          header: l10n.xrayXdriveS3AccessKey,
          controller: _accessKey,
          monospace: true,
          privacy: PrivacyCategory.secrets,
          errorText: problem(
            XrayS3Problem.accessKey,
            l10n.xrayXdriveS3KeyInvalid,
          ),
        ),
        SizedBox(height: spacing.sm),
        AppTextField(
          header: l10n.xrayXdriveS3SecretKey,
          controller: _secretKey,
          obscureText: true,
          privacy: PrivacyCategory.secrets,
          errorText: problem(
            XrayS3Problem.secretKey,
            l10n.xrayXdriveS3KeyInvalid,
          ),
        ),
        SizedBox(height: spacing.md),
        if (state case XdriveGrantFailed(:final failure)) ...[
          AppBanner(
            kind: AppMessageKind.warning,
            message: failure.localized(l10n),
          ),
          SizedBox(height: spacing.md),
        ],
        AppButton(
          label: l10n.xrayXdriveS3Connect,
          expand: true,
          onPressed: _connect,
        ),
      ],
    );
  }
}

class _Code extends ConsumerWidget {
  const _Code({required this.code, required this.page});

  final String code;
  final Uri page;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    return AppBanner(
      kind: AppMessageKind.important,
      title: code,
      message: l10n.xrayXdriveEnterCode(code),
      action: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppButton(
            label: l10n.xrayXdriveOpenPage,
            onPressed: () => unawaited(ref.read(linkOpenerProvider)(page)),
          ),
          SizedBox(width: context.spacing.xs),
          AppIconButton(
            icon: AppIcons.copy,
            tooltip: l10n.commonCopy,
            onPressed: () => unawaited(copyText(ref, l10n, code)),
          ),
        ],
      ),
    );
  }
}

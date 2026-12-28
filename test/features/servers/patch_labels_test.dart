import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/install/server_patch.dart';
import 'package:verqis_client/domain/server/server_patch.dart';
import 'package:verqis_client/features/servers/patch_labels.dart';
import 'package:verqis_client/l10n/app_localizations.dart';

void main() {
  test('every patch has an icon of its own', () {
    final icons = {for (final id in ServerPatchId.values) patchIcon(id)};

    expect(icons, hasLength(ServerPatchId.values.length));
  });

  test('a restart to come is told from one that happens now', () async {
    final l10n = await AppLocalizations.delegate.load(const Locale('en'));
    String textOf(PatchNotice notice) => patchNoticeText(notice, '', l10n);

    expect(textOf(PatchNotice.containerRestart), contains('will restart'));
    expect(textOf(PatchNotice.restartOnExpiry), contains('runs out'));
  });
}

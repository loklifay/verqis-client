import 'package:material_ui/material_ui.dart';

import '../../app/theme/tokens/tokens.dart';
import '../../data/traffic/program_path.dart';
import '../../shared/icons/app_icons.dart';
import '../../shared/widgets/private_text.dart';
import '../settings/privacy_providers.dart';
import 'installed_app_icon.dart';

/// A program a rule names, by [name] or else its file name, over its whole
/// path. [details] go beneath, [trailing] at the end.
class ProgramRow extends StatelessWidget {
  const ProgramRow({
    required this.path,
    required this.name,
    this.trailing,
    this.grip,
    this.details = const <Widget>[],
    super.key,
  });

  final String path;

  /// Null where the system does not know it, often for a file-dialog path.
  final String? name;

  final List<Widget> details;
  final Widget? trailing;

  final Widget? grip;

  @override
  Widget build(BuildContext context) {
    final spacing = context.spacing;
    final separator = path.lastIndexOf(RegExp(r'[\\/]'));
    final folder = isProgramFolder(path);

    return Padding(
      padding: EdgeInsetsDirectional.fromSTEB(
        grip == null ? spacing.md : 0,
        spacing.sm,
        spacing.md,
        spacing.sm,
      ),
      child: Row(
        children: [
          ?grip,
          if (folder)
            SizedBox.square(
              dimension: 32,
              child: Icon(
                AppIcons.programFolder,
                size: 20,
                color: context.colors.textMuted,
              ),
            )
          else
            InstalledAppIcon(packageName: path, hasIcon: true),
          SizedBox(width: spacing.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PrivateText(
                  name ??
                      (folder
                          ? programFolderName(path)
                          : separator < 0
                          ? path
                          : path.substring(separator + 1)),
                  category: PrivacyCategory.rules,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.typography.body,
                ),
                // Never logged: the path identifies the person.
                PrivateText(
                  path,
                  category: PrivacyCategory.rules,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: context.typography.label.copyWith(
                    color: context.colors.textMuted,
                  ),
                ),
                ...details,
              ],
            ),
          ),
          if (trailing case final Widget trailing) ...[
            SizedBox(width: spacing.sm),
            trailing,
          ],
        ],
      ),
    );
  }
}

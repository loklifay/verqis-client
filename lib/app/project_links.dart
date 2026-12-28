import 'version.dart';

final Uri sourceRepository = Uri.https('github.com', '/loklifay/verqis-client');

final Uri licenceText = sourceRepository.replace(
  path: '${sourceRepository.path}/blob/main/LICENSE',
);

final Uri releaseNotes = sourceRepository.replace(
  path: '${sourceRepository.path}/releases/tag/v$appVersion',
);

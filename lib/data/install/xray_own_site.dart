import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/logging/app_logger.dart';
import '../../domain/protocol/vpn_protocol.dart';
import '../config/xray_settings.dart';
import '../ssh/script_registry.dart';
import '../ssh/ssh_session.dart';
import 'container_startup.dart';
import 'patch_entrypoint.dart';

const AppLogger _logger = AppLogger('install');

/// On the data volume, so the certificate outlives the container.
const String xrayOwnSiteDirectory = '/opt/amnezia/xray/site';
const String xrayOwnSitePages = '$xrayOwnSiteDirectory/www';
const String _config = '$xrayOwnSiteDirectory/Caddyfile';
const String _domain = '$xrayOwnSiteDirectory/domain';
const String _store = '$xrayOwnSiteDirectory/caddy';

/// Off the volume: it names whoever the certificate authority sent.
const String _log = '/tmp/own-site.log';

/// Caddy's side of [domain]: a certificate asked for through REALITY on 443,
/// and the same site for any other name, as REALITY needs an answer to each.
/// RSA, whose chain leaves room for the ML-DSA-65 signature.
String _caddyfileOf(String domain) =>
    '''
{
	admin off
	persist_config off
	https_port ${xrayOwnSiteTarget.split(':').last}
	auto_https disable_redirects
	default_bind ${xrayOwnSiteTarget.split(':').first}
	fallback_sni $domain
	storage file_system $_store
	servers {
		protocols h1 h2
	}
	log {
		output file $_log {
			roll_size 1MiB
			roll_keep 1
		}
	}
}

$domain {
	tls {
		key_type rsa2048
		issuer acme {
			disable_http_challenge
		}
	}
	root * $xrayOwnSitePages
	header -Server
	file_server
	handle_errors {
		header -Server
		respond "" {err.status_code}
	}
}
''';

/// What a write of `server.json` does to the site beside the core.
sealed class XrayOwnSiteStep {
  const XrayOwnSiteStep();
}

final class ServeOwnSite extends XrayOwnSiteStep {
  const ServeOwnSite(this.domain);

  final String domain;
}

/// The pages and the certificate stay for the next time.
final class DropOwnSite extends XrayOwnSiteStep {
  const DropOwnSite();
}

/// Everything [domain] needs before the core turns to it, none of which
/// touches the running one. Refuses a name that leads elsewhere, since the
/// certificate authority would go there.
Future<void> prepareXrayOwnSite(
  SshSession session,
  DockerContainer container, {
  required String domain,
  required String hostName,
  ScriptRegistry scripts = const ScriptRegistry(),
}) async {
  await _requireDomainHere(session, container, domain, hostName);

  await session.uploadTextToContainer(
    container.wireName,
    _caddyfileOf(domain),
    '$_config.new',
  );
  final ready = await session.runScriptInContainer(
    container.wireName,
    _caddyScript,
  );
  if (!ready.output.contains('own_site=ready')) {
    _logger.warning('Caddy did not get into the container');
    throw const ServerFailure(ServerFailureReason.xrayOwnSiteUnsupported);
  }

  final wrapped = await session.readTextFromContainer(
    container.wireName,
    PatchEntrypoint.original,
  );
  await session.uploadTextToContainer(
    container.wireName,
    await scripts.forContainer(ContainerScript.startup, container),
    wrapped.isEmpty ? containerStartupPath : PatchEntrypoint.original,
  );
}

const String _caddyScript =
    '''
command -v caddy > /dev/null 2>&1 || apk add --no-cache caddy > /dev/null 2>&1
if caddy validate --config $_config.new --adapter caddyfile > /dev/null 2>&1
then
  echo own_site=ready
fi
''';

Future<void> _requireDomainHere(
  SshSession session,
  DockerContainer container,
  String domain,
  String hostName,
) async {
  final answer = await session.runScriptInContainer(container.wireName, '''
echo own_site_domain=\$(getent ahosts ${quoteForShell(domain)} | cut -d ' ' -f 1 | sort -u)
echo own_site_host=\$(getent ahosts ${quoteForShell(hostName)} | cut -d ' ' -f 1 | sort -u)
''');
  final local = await session.run(
    r"ip -o addr show scope global | awk '{print $4}' | cut -d / -f 1",
  );
  Set<String> named(String marker) => {
    for (final line in answer.output.split('\n'))
      if (line.trim().startsWith('$marker='))
        ...line.trim().substring(marker.length + 1).split(' '),
  }..remove('');

  final leads = named('own_site_domain');
  final here = {
    hostName,
    ...named('own_site_host'),
    for (final line in local.stdout.split('\n')) line.trim(),
  };
  if (leads.isEmpty || !here.containsAll(leads)) {
    throw const ServerFailure(ServerFailureReason.xrayOwnSiteDomainElsewhere);
  }
}

/// Run in the container before the core restarts on the new document.
String xrayOwnSiteSwapScript(XrayOwnSiteStep step) => switch (step) {
  ServeOwnSite(:final domain) =>
    '''
rm -f $_log $_config.prev $_domain.prev
[ -f $_config ] && cp $_config $_config.prev && cp $_domain $_domain.prev
mkdir -p $xrayOwnSitePages
mv $_config.new $_config
printf '%s\\n' '$domain' > $_domain
''',
  DropOwnSite() =>
    '''
rm -f $_config.prev $_domain.prev
if [ -f $_config ]; then
  mv $_config $_config.prev
  mv $_domain $_domain.prev
fi
''',
};

const String xrayOwnSiteRestoreScript =
    '''
rm -f $_config $_domain
if [ -f $_config.prev ]; then
  mv $_config.prev $_config
  mv $_domain.prev $_domain
fi
''';

/// Waits for the certificate, a first one coming within seconds. Caddy tries
/// again only a minute after a refusal, so the first refusal ends the wait.
/// `issued` asks for one more restart: the core learns the site as it starts.
String xrayOwnSiteReadyScript(String domain) =>
    '''
certificate() {
  ls $_store/certificates/*/$domain/$domain.crt > /dev/null 2>&1
}
said=present
certificate || said=issued
for attempt in \$(seq 90); do
  if certificate && nc -z ${xrayOwnSiteTarget.replaceAll(':', ' ')}; then
    echo own_site=\$said
    exit 0
  fi
  if grep -q 'could not get certificate from issuer' $_log 2> /dev/null; then
    if grep -q rateLimited $_log; then
      echo own_site=limited
    else
      echo own_site=refused
    fi
    exit 0
  fi
  sleep 1
done
echo own_site=silent
''';

ServerFailure xrayOwnSiteFailure(String said) => ServerFailure(switch (said) {
  'limited' => ServerFailureReason.xrayOwnSiteLimited,
  'short' => ServerFailureReason.xrayMldsa65SiteTooShort,
  _ => ServerFailureReason.xrayOwnSiteRefused,
});

/// [settings] for a container made afresh: its domain may still lead to the
/// machine left behind, and what is restored later brings the site along.
Map<String, Object?> withoutXrayOwnSite(Map<String, Object?> settings) => {
  for (final MapEntry(:key, :value) in settings.entries)
    if (key != XraySettingKeys.ownSite) key: value,
};

/// A fact about the machine as it was read, never stored.
@immutable
final class XrayOwnSiteState {
  const XrayOwnSiteState({
    this.certificateUntil,
    this.files = 0,
    this.bytes = 0,
  });

  final DateTime? certificateUntil;

  /// Without any the site answers 404.
  final int files;
  final int bytes;

  /// Caddy renews with a third of the term left, so this close to the end the
  /// domain no longer leads here.
  bool endsUnrenewed(DateTime now) =>
      certificateUntil?.isBefore(now.add(const Duration(days: 7))) ?? false;

  @override
  bool operator ==(Object other) =>
      other is XrayOwnSiteState &&
      other.certificateUntil == certificateUntil &&
      other.files == files &&
      other.bytes == bytes;

  @override
  int get hashCode => Object.hash(certificateUntil, files, bytes);
}

Future<XrayOwnSiteState> readXrayOwnSite(
  SshSession session,
  DockerContainer container,
) async {
  final answer = await session.runScriptInContainer(
    container.wireName,
    _stateScript,
  );
  return _stateOf(answer.output);
}

const String _stateScript =
    '''
certificate=\$(ls $_store/certificates/*/"\$(cat $_domain 2> /dev/null)"/*.crt 2> /dev/null | head -n 1)
[ -n "\$certificate" ] && openssl x509 -in "\$certificate" -noout -enddate -dateopt iso_8601 |
  sed 's/^notAfter=/own_site_until=/'
$_measurePages
''';

const String _measurePages =
    '''
echo own_site_files=\$(find $xrayOwnSitePages -type f 2> /dev/null | wc -l)
echo own_site_bytes=\$(find $xrayOwnSitePages -type f -exec cat {} + 2> /dev/null | wc -c)
''';

XrayOwnSiteState _stateOf(String output) {
  String? said(String marker) => output
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.startsWith('$marker='))
      .map((line) => line.substring(marker.length + 1))
      .firstOrNull;
  return XrayOwnSiteState(
    certificateUntil: DateTime.tryParse(said('own_site_until') ?? ''),
    files: int.tryParse(said('own_site_files') ?? '') ?? 0,
    bytes: int.tryParse(said('own_site_bytes') ?? '') ?? 0,
  );
}

/// What fits beside the keys into the archive a migration carries.
const int _pagesLimit = 6 * 1024 * 1024;

typedef XrayOwnSiteFile = ({String name, List<int> bytes});

/// Puts [files] up in place of the pages that were there: a site packed as one
/// ZIP, or files that lie side by side. Nothing changes unless there is an
/// `index.html` among them, a lone page being taken for one.
Future<XrayOwnSiteState> publishXrayOwnSite(
  SshSession session,
  DockerContainer container,
  List<XrayOwnSiteFile> files,
) async {
  final runtime = await session.runtime();
  final name = container.wireName;
  await session.runScriptInContainer(
    name,
    'rm -rf $_incoming && mkdir -p $_incoming\n',
  );
  for (final (index, file) in files.indexed) {
    final staged = '/tmp/${newLocalId(8)}.tmp';
    await session.uploadFile(staged, file.bytes);
    final done = await session.run(
      runtime.uploadCommand(
        container: name,
        stagedPath: staged,
        remotePath: '$_incoming/${_pageName(file.name, index)}',
        append: false,
      ),
    );
    if (containerUploadMissed(done.output)) {
      throw const ServerFailure(ServerFailureReason.containerMissing);
    }
  }

  final answer = await session.runScriptInContainer(name, xrayPublishScript);
  if (answer.output.contains('own_site_pages=up')) {
    return _stateOf(answer.output);
  }
  throw ServerFailure(
    answer.output.contains('own_site_pages=large')
        ? ServerFailureReason.xrayOwnSiteTooLarge
        : ServerFailureReason.xrayOwnSiteNoIndex,
  );
}

Future<void> removeXrayOwnSitePages(
  SshSession session,
  DockerContainer container,
) => session.runScriptInContainer(
  container.wireName,
  'rm -rf $xrayOwnSitePages\n',
);

const String _incoming = '$xrayOwnSiteDirectory/www.new';

/// Names go into a shell line, and one the shell or Caddy would read otherwise
/// is numbered instead.
String _pageName(String name, int index) =>
    _plainName.hasMatch(name) && !name.startsWith('.') ? name : 'file-$index';

final RegExp _plainName = RegExp(r'^[A-Za-z0-9_.-]{1,120}$');

/// A link inside an archive could put the keys of the server on the site, so
/// only plain files and folders stay.
const String xrayPublishScript =
    '''
cd $_incoming || exit 0
set -- *
if [ "\$#" = 1 ] && head -c 2 "\$1" | grep -q PK; then
  packed=\$(unzip -l "\$1" 2> /dev/null | tail -n 1 | awk '{ print \$1 }')
  if [ "\${packed:-0}" -gt $_pagesLimit ] 2> /dev/null; then
    echo own_site_pages=large
    rm -rf $_incoming
    exit 0
  fi
  mv "\$1" /tmp/own-site.zip
  unzip -q -o /tmp/own-site.zip -d . < /dev/null > /dev/null 2>&1
  rm -f /tmp/own-site.zip
fi
rm -rf __MACOSX
find . ! -type f ! -type d -exec rm -f {} +
if [ ! -e index.html ]; then
  entry=\$(find . -name index.html | awk -F / '{ print NF "\\t" \$0 }' | sort -n | head -n 1 | cut -f 2-)
  if [ -n "\$entry" ]; then
    cd ..
    rm -rf www.folder
    mv "$_incoming/\$(dirname "\$entry")" www.folder
    rm -rf $_incoming
    mv www.folder $_incoming
    cd $_incoming
  fi
fi
set -- *
if [ "\$#" = 1 ] && [ ! -e index.html ]; then
  case "\$1" in *.html | *.htm) mv "\$1" index.html ;; esac
fi
if [ ! -f index.html ]; then
  echo own_site_pages=no_index
elif [ "\$(find . -type f -exec cat {} + | wc -c)" -gt $_pagesLimit ]; then
  echo own_site_pages=large
else
  chmod -R a+rX .
  cd ..
  rm -rf $xrayOwnSitePages
  mv $_incoming $xrayOwnSitePages && echo own_site_pages=up
$_measurePages
fi
rm -rf $_incoming
''';

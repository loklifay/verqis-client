// Builds libengines.aar, the two Go engines of the APK, as one artifact: each
// gomobile library carries a Go runtime.
//
//   dart run tool/build_engines.dart [--force | --check]

import 'dart:io';

import 'awg_engine_patch.dart';
import 'build_lock.dart';
import 'go_toolchain.dart';
import 'gomobile_artifact.dart';
import 'xray_core_patch.dart' show xrayCoreModule;
import 'xray_sources.dart' show prepareXraySources, xrayCoreVersion;

const String javaPackage = 'io.verqis.client.engines';

/// Its Java support classes have to match the Go half every module binds
/// against.
const String mobileVersion = 'v0.0.0-20261210021432-8278c22f72ca';

/// The same version the desktop service is built against.
const String awgEngineVersion = 'v3.1.20261221';

const String enginesArtifact = 'android/libEngines/libengines.aar';

Future<void> main(List<String> arguments) async {
  if (arguments.length > 1 ||
      (arguments.isNotEmpty &&
          !const <String>{'--force', '--check'}.contains(arguments.single))) {
    stderr.writeln(
      'Usage: dart run tool/build_engines.dart [--force | --check]',
    );
    exit(1);
  }

  await holdBuildLock();
  final String go = await findGo();
  final Directory xray = await prepareXraySources(go: go);

  await bindEngines(
    BoundEngines(
      script: 'tool/build_engines.dart',
      javaPackage: javaPackage,
      mobileVersion: mobileVersion,
      workRoot: 'build/engines',
      target: enginesArtifact,
      copies: const <EngineCopy>[prepareAwgEngine],
      modules: <BoundModule>[
        BoundModule(
          directory: xray.path,
          importPath: 'github.com/amnezia-vpn/amnezia-libxray',
          javaPackage: 'libXray',
          engineModule: xrayCoreModule,
          engineVersion: xrayCoreVersion,
        ),
        const BoundModule(
          directory: 'android/awgrouter',
          importPath: 'verqis-awg-router',
          javaPackage: 'awgrouter',
          engineModule: awgEngineModule,
          engineVersion: awgEngineVersion,
          versionSymbol: 'verqis-awg-router.Version',
        ),
      ],
    ),
    go: go,
    force: arguments.contains('--force'),
    check: arguments.contains('--check'),
  );
}

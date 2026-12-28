import 'dart:io';

import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:native_toolchain_c/native_toolchain_c.dart';

const String _vendored = 'third_party/zxing-cpp/src';

void main(List<String> args) async {
  await build(args, (input, output) async {
    if (!input.config.buildCodeAssets) return;

    final OS os = input.config.code.targetOS;
    final bool msvc = os == OS.windows;
    final bool apple = os == OS.iOS || os == OS.macOS;
    final List<String> compileFlags = msvc
        ? const ['/utf-8']
        : const [
            '-fvisibility=hidden',
            '-ffunction-sections',
            '-fdata-sections',
          ];

    // C, not C++: its tables narrow -1 into `char`, which is unsigned on ARM.
    await CBuilder.library(
      name: 'zueci',
      assetName: null,
      sources: ['$_vendored/libzueci/zueci.c'],
      defines: const {'ZUECI_EMBED_NO_TO_ECI': null},
      flags: compileFlags,
      linkModePreference: LinkModePreference.static,
      optimizationLevel: OptimizationLevel.o2,
    ).run(input: input, output: output);

    final Directory vendored = Directory.fromUri(
      input.packageRoot.resolve('$_vendored/'),
    );
    await CBuilder.library(
      name: 'zxing_qr',
      assetName: 'zxing_qr.dart',
      sources: [
        'src/zxing_qr.cpp',
        for (final entity in vendored.listSync(recursive: true))
          if (entity is File && entity.path.endsWith('.cpp')) entity.path,
      ],
      includes: [_vendored],
      libraries: const ['zueci'],
      language: Language.cpp,
      std: 'c++20',
      cppLinkStdLib: os == OS.android ? 'c++_static' : null,
      defines: const {'ZXING_INTERNAL': null},
      flags: [
        ...compileFlags,
        if (msvc) ...const ['/EHsc', '/DNOMINMAX'],
        if (apple) '-Wl,-dead_strip',
        // The static libc++ would otherwise export, and so keep, all of itself.
        if (!msvc && !apple) ...const [
          '-Wl,--gc-sections',
          '-Wl,--exclude-libs,ALL',
        ],
        // APS2 relocation packing needs API 23, the app's floor is 26.
        if (os == OS.android) '-Wl,--pack-dyn-relocs=android',
      ],
      optimizationLevel: OptimizationLevel.o2,
    ).run(input: input, output: output);
  });
}

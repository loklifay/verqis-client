import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/build_installer.dart';
import '../../tool/installer_window.dart';
import '../../tool/pe_machine.dart';
import '../../tool/windows_arch.dart';

typedef _Wxl = ({
  String? culture,
  String? language,
  List<({String id, String value})> strings,
});

_Wxl _parseWxl(String text) {
  final String body = text.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  final RegExpMatch? root = RegExp(r'<WixLocalization\b[^>]*>')
      .firstMatch(body);
  final String head = root?.group(0) ?? '';
  return (
    culture: RegExp(r'\bCulture="([^"]*)"').firstMatch(head)?[1],
    language: RegExp(r'\bLanguage="([^"]*)"').firstMatch(head)?[1],
    strings: <({String id, String value})>[
      for (final RegExpMatch match in RegExp(
        r'<String Id="(\w+)" Value="([^"]*)"\s*/>',
      ).allMatches(body))
        (id: match[1] ?? '', value: match[2] ?? ''),
    ],
  );
}

List<String> _parameters(String value) => <String>[
  for (final RegExpMatch match in RegExp(r'\[(\w+)\]').allMatches(value))
    match[1] ?? '',
]..sort();

/// The language id each strings file is laid down under, the English one at the
/// root of the payload.
Map<String, String> _payloadLanguages(String bundle) => <String, String>{
  for (final RegExpMatch match in RegExp(
    r'<Payload Name="(?:(\d+)\\)?strings\.wxl" '
    r'SourceFile="ba\\strings\\([\w-]+\.wxl)"',
  ).allMatches(bundle))
    match[2] ?? '': match[1] ?? '1033',
};

/// Every way a strings file departs from the English one or from the language
/// it is laid down as, by file name.
List<String> _catalogProblems(
  Map<String, String> files,
  Map<String, String> payloads,
) {
  final String? englishText = files['en-us.wxl'];
  if (englishText == null) return const <String>['no en-us.wxl'];
  final _Wxl english = _parseWxl(englishText);
  final Map<String, String> asked = <String, String>{
    for (final entry in english.strings) entry.id: entry.value,
  };
  final problems = <String>[];
  for (final MapEntry<String, String> file in files.entries) {
    final _Wxl wxl = _parseWxl(file.value);
    final String stem = file.key.replaceAll('.wxl', '');
    final int declared = RegExp('<String\\b')
        .allMatches(
          file.value.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), ''),
        )
        .length;
    if (declared != wxl.strings.length) {
      problems.add('${file.key}: ${declared - wxl.strings.length} unreadable');
    }
    if (wxl.culture != stem) {
      problems.add('${file.key}: culture ${wxl.culture}');
    }
    if (wxl.language != payloads[file.key]) {
      problems.add(
        '${file.key}: language ${wxl.language}, laid as ${payloads[file.key]}',
      );
    }
    final ids = <String>{};
    for (final entry in wxl.strings) {
      if (!ids.add(entry.id)) problems.add('${file.key}: ${entry.id} twice');
      final String? original = asked[entry.id];
      if (original == null) {
        problems.add('${file.key}: ${entry.id} is not in English');
      } else if (_parameters(entry.value).join() !=
          _parameters(original).join()) {
        problems.add('${file.key}: ${entry.id} changes the parameters');
      }
    }
    for (final String id in asked.keys.where((id) => !ids.contains(id))) {
      problems.add('${file.key}: $id is missing');
    }
  }
  return problems;
}

void main() {
  // The build number tells two installers of one release apart.
  test('the build number rides in the third number', () {
    expect(
      installerVersion(<String>['name: verqis_client', 'version: 0.1.0+1']),
      '0.1.1',
    );
    expect(installerVersion(<String>['version: 1.2.3+4']), '1.2.304');
    expect(installerVersion(<String>['version: 1.2.3']), '1.2.300');
  });

  test('a later release always reads as a larger number', () {
    int? third(String version) {
      final rendered = installerVersion(<String>['version: $version']);
      return rendered == null ? null : int.tryParse(rendered.split('.').last);
    }

    expect(third('0.1.0+1'), lessThan(third('0.1.0+2') ?? 0));
    expect(third('0.1.0+99'), lessThan(third('0.1.1') ?? 0));
    expect(third('0.1.1+99'), lessThan(third('0.1.2') ?? 0));
  });

  test('three numbers and nothing else', () {
    expect(installerVersion(<String>['version: 1.2']), isNull);
    expect(installerVersion(<String>['version: 1.2.3-beta']), isNull);
    expect(installerVersion(<String>['version: ']), isNull);
  });

  test('numbers that do not fit the field are refused', () {
    expect(installerVersion(<String>['version: 0.1.0+100']), isNull);
    expect(installerVersion(<String>['version: 0.1.656']), isNull);
    expect(installerVersion(<String>['version: 0.1.655+99']), '0.1.65599');
  });

  // Windows Installer holds 255 in the first field, so a year rides as two digits.
  test('a calendar version fits the fields Windows Installer has', () {
    expect(installerVersion(<String>['version: 2026.9.8+1']), '26.9.801');
    expect(installerVersion(<String>['version: 2026.12.31+99']), '26.12.3199');
    expect(installerVersion(<String>['version: 2027.1.1+1']), '27.1.101');
  });

  test('the calendar keeps its order in the fields it is folded into', () {
    int? third(String version) {
      final rendered = installerVersion(<String>['version: $version']);
      return rendered == null ? null : int.tryParse(rendered.split('.').last);
    }

    expect(third('2026.9.8+1'), lessThan(third('2026.9.8+2') ?? 0));
    expect(third('2026.9.8+99'), lessThan(third('2026.9.9+1') ?? 0));
  });

  test('a pubspec without a version says so instead of guessing', () {
    expect(installerVersion(<String>['name: verqis_client']), isNull);
  });

  group('what the release folder may hold', () {
    const generated = '''
list(APPEND FLUTTER_PLUGIN_LIST
  flutter_secure_storage_windows
  share_plus
)

list(APPEND FLUTTER_FFI_PLUGIN_LIST
  jni
)
''';

    test('the plugins linked are the ones `pub get` wrote down', () {
      expect(linkedPlugins(generated), <String>{
        'flutter_secure_storage_windows',
        'share_plus',
      });
    });

    // The folder only accumulates, so the library of an unlinked plugin is stale.
    test('a plugin no longer linked is left from an older build', () {
      expect(
        staleLibraries(
          <String>[
            'share_plus_plugin.dll',
            'tray_manager_plugin.dll',
            'flutter_windows.dll',
          ],
          linkedPlugins(generated),
          WindowsArch.x64,
        ),
        <String>['tray_manager_plugin.dll'],
      );
    });

    test('of the Visual C++ runtime only the three imported ones ship', () {
      expect(
        staleLibraries(
          <String>[
            'msvcp140.dll',
            'VCRUNTIME140.dll',
            'vcruntime140_1.dll',
            'msvcp140_atomic_wait.dll',
            'concrt140.dll',
          ],
          const <String>{},
          WindowsArch.x64,
        ),
        <String>['concrt140.dll', 'msvcp140_atomic_wait.dll'],
      );
    });

    test(
      'a native arm64 interface ships without the x64 exception library',
      () {
        expect(
          staleLibraries(
            <String>['msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll'],
            const <String>{},
            WindowsArch.arm64,
          ),
          <String>['vcruntime140_1.dll'],
        );
      },
    );

    // A lower version loses to the installed copy, which the upgrade then removes.
    test('an executable from an older build is refused by name', () {
      expect(
        outdatedExecutables(<String, String?>{
          'verqis_client.exe': '2026.10.16.1',
          'bin/verqis.exe': '2026.10.10.6',
          'verqis-service.exe': null,
        }, '2026.10.16.1'),
        <String>[
          'bin/verqis.exe (2026.10.10.6)',
          'verqis-service.exe (no version)',
        ],
      );
    });

    test('the package leaves out what the archive leaves out', () {
      final package = File('windows/installer/Package.wxs').readAsStringSync();
      for (final name in unshippedFiles) {
        expect(package, contains('<Exclude Files="$name" />'));
      }
    });
  });

  test('a second build of one version upgrades the first', () {
    final package = File('windows/installer/Package.wxs').readAsStringSync();
    final upgrade = RegExp('<MajorUpgrade[^>]*>').firstMatch(package)?.group(0);

    expect(upgrade, contains('AllowSameVersionUpgrades="yes"'));
  });

  group('the machines of what the package takes', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('installer'));

    tearDown(() => root.deleteSync(recursive: true));

    void image(String path, WindowsArch arch) {
      final data = ByteData(0x90)
        ..setUint16(0, 0x4d5a)
        ..setUint32(0x3c, 0x80, Endian.little)
        ..setUint32(0x80, 0x50450000)
        ..setUint16(0x84, arch.machine, Endian.little);
      File('${root.path}/$path')
        ..createSync(recursive: true)
        ..writeAsBytesSync(data.buffer.asUint8List());
    }

    List<String> complaints() => machineComplaints(
      packedMachines('${root.path}/release', '${root.path}/service'),
      WindowsArch.arm64,
      interface: WindowsArch.x64,
    );

    void emulated() {
      for (final name in requiredFiles(WindowsArch.x64)) {
        image('release/$name', WindowsArch.x64);
      }
      for (final name in serviceFiles) {
        if (name.endsWith('.cat') || name.endsWith('.inf')) {
          File('${root.path}/service/$name')
            ..createSync(recursive: true)
            ..writeAsStringSync('text');
        } else {
          image('service/$name', WindowsArch.arm64);
        }
      }
    }

    test('come from the service over the copies in the bundle', () {
      emulated();
      image('release/verqis-service.exe', WindowsArch.x64);
      image('release/dartjni.dll', WindowsArch.arm64);

      expect(complaints(), isEmpty);
    });

    test('name a driver of another architecture and a service not there', () {
      emulated();
      image('service/wintun.dll', WindowsArch.x64);
      File('${root.path}/service/verqis-service.exe').deleteSync();

      expect(
        complaints(),
        unorderedEquals([
          'verqis-service.exe is missing',
          'wintun.dll is built for x64, not arm64',
        ]),
      );
    });
  });

  group('the installer window', () {
    Set<String> ids(String path) =>
        RegExp(r'<String Id="(\w+)"')
            .allMatches(File(path).readAsStringSync())
            .map((match) => match[1])
            .nonNulls
            .toSet();

    final english = ids('$windowSource/strings/en-us.wxl');

    final strings = <String, String>{
      for (final file in Directory('$windowSource/strings').listSync())
        if (file is File && file.path.endsWith('.wxl'))
          file.uri.pathSegments.last: file.readAsStringSync(),
    };

    test('every language carries the same strings', () {
      expect(english, isNotEmpty);
      expect(strings, hasLength(19));
      expect(
        _catalogProblems(
          strings,
          _payloadLanguages(
            File('$installerDirectory/Bundle.wxs').readAsStringSync(),
          ),
        ),
        isEmpty,
      );
    });

    test('the languages laid down are the ones the window lists', () {
      final catalog = File('$windowSource/src/languages.cpp')
          .readAsStringSync();
      final listed = RegExp(r'\{L"[^"]*", (\d+), L"')
          .allMatches(catalog)
          .map((match) => match[1])
          .nonNulls
          .toSet();
      final laid = _payloadLanguages(
        File('$installerDirectory/Bundle.wxs').readAsStringSync(),
      ).values.toSet();
      expect(listed, hasLength(19));
      expect(laid, listed);
    });

    group('a strings file that departs from the English one', () {
      const english = '''
<!-- the strings -->
<WixLocalization Culture="en-us" Language="1033" xmlns="x">
  <String Id="Caption" Value="[WixBundleName] Setup" />
  <String Id="Close" Value="Close" />
</WixLocalization>
''';
      const german = '''
<WixLocalization Culture="de-de" Language="1031" xmlns="x">
  <String Id="Caption" Value="Installation von [WixBundleName]" />
  <String Id="Close" Value="Schließen" />
</WixLocalization>
''';
      const payloads = <String, String>{
        'en-us.wxl': '1033',
        'de-de.wxl': '1031',
      };

      List<String> problemsOf(Map<String, String> files) =>
          _catalogProblems(files, payloads);

      test('is named for a lost string', () {
        expect(
          problemsOf(<String, String>{
            'en-us.wxl': english,
            'de-de.wxl': german.replaceAll(
              '  <String Id="Close" Value="Schließen" />\n',
              '',
            ),
          }),
          <String>['de-de.wxl: Close is missing'],
        );
      });

      test('is named for a lost parameter', () {
        expect(
          problemsOf(<String, String>{
            'en-us.wxl': english,
            'de-de.wxl': german.replaceAll('[WixBundleName]', 'Verqis'),
          }),
          <String>['de-de.wxl: Caption changes the parameters'],
        );
      });

      test('is named for a repeated or an unknown string', () {
        expect(
          problemsOf(<String, String>{
            'en-us.wxl': english,
            'de-de.wxl': german.replaceAll(
              '</WixLocalization>',
              '<String Id="Close" Value="Zu" />\n'
                  '<String Id="Extra" Value="Mehr" />\n</WixLocalization>',
            ),
          }),
          <String>[
            'de-de.wxl: Close twice',
            'de-de.wxl: Extra is not in English',
          ],
        );
      });

      test('is named for a language other than the one it is laid as', () {
        expect(
          problemsOf(<String, String>{
            'en-us.wxl': english,
            'de-de.wxl': german.replaceAll('1031', '1049'),
          }),
          <String>['de-de.wxl: language 1049, laid as 1031'],
        );
        expect(
          _catalogProblems(
            <String, String>{'en-us.wxl': english, 'de-de.wxl': german},
            <String, String>{'en-us.wxl': '1031', 'de-de.wxl': '1033'},
          ),
          <String>[
            'en-us.wxl: language 1033, laid as 1031',
            'de-de.wxl: language 1031, laid as 1033',
          ],
        );
      });

      test('is read through a comment and a string it cannot parse', () {
        expect(
          problemsOf(<String, String>{
            'en-us.wxl': english,
            'de-de.wxl': '<!-- <String Id="Gone" Value="x" /> -->\n$german'
                .replaceAll(
                  '</WixLocalization>',
                  '<String Id="Odd"\n Value="y" />\n</WixLocalization>',
                ),
          }),
          <String>['de-de.wxl: 1 unreadable'],
        );
      });

      test('is checked against its own file name', () {
        expect(
          problemsOf(<String, String>{
            'en-us.wxl': english,
            'de-de.wxl': german.replaceAll('de-de', 'ru-ru'),
          }),
          <String>['de-de.wxl: culture ru-ru'],
        );
      });
    });

    // A missing id draws as itself, in English, in the middle of the window.
    test('every string the window asks for exists', () {
      final asked = <String>{};
      for (final file in Directory('$windowSource/src').listSync()) {
        if (file is! File || !file.path.endsWith('.cpp')) continue;
        final source = file.readAsStringSync();
        final patterns = file.path.endsWith('status.cpp')
            ? <RegExp>[RegExp(r'L"(Status\w+)"')]
            : <RegExp>[
                RegExp(r'Text\(L"(\w+)"\)'),
                RegExp(
                  r'L"((?:Status|Button|Success|Failure|Progress|Modify|'
                  r'Install|Step|Footer|Confirm|Help)\w+)"',
                ),
              ];
        for (final pattern in patterns) {
          asked.addAll(pattern.allMatches(source).map((m) => m[1]).nonNulls);
        }
      }
      expect(asked, isNotEmpty);
      expect(asked.difference(english), isEmpty);
    });

    test('the bundle lays down every language the window has', () {
      final bundle = File('$installerDirectory/Bundle.wxs').readAsStringSync();
      final laid = RegExp(r'SourceFile="ba\\strings\\([\w-]+\.wxl)"')
          .allMatches(bundle)
          .map((match) => match[1])
          .nonNulls
          .toSet();
      final present = Directory('$windowSource/strings')
          .listSync()
          .map((file) => file.uri.pathSegments.last)
          .toSet();
      expect(laid, present);
    });

    test('every native package is pinned to a digest', () {
      expect(wixNativeDigests.keys.toSet(), wixNativePackages.keys.toSet());
      for (final digest in wixNativeDigests.values) {
        expect(digest, matches(RegExp(r'^[0-9a-f]{64}$')));
      }
    });

    test(
      'a package is fetched from the flat container by its lower-case id',
      () {
        expect(
          nugetPackageUri('WixToolset.DUtil', '7.0.0').toString(),
          'https://api.nuget.org/v3-flatcontainer/wixtoolset.dutil/7.0.0/'
          'wixtoolset.dutil.7.0.0.nupkg',
        );
      },
    );
  });
}

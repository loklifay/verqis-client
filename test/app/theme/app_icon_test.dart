import 'dart:io';

import 'package:verqis_client/app/theme/app_icon.dart';
import 'package:verqis_client/app/theme/icon_gradient.dart';
import 'package:flutter_test/flutter_test.dart';

/// A mark is spelled in four places no compiler compares: the enum, the
/// palettes, the generated resources and the manifest aliases.
void main() {
  const String resources = 'android/app/src/main/res';
  const String manifestPath = 'android/app/src/main/AndroidManifest.xml';
  const String pluginPath =
      'android/app/src/main/kotlin/io/verqis/client/flutter/SystemPlugin.kt';

  final manifest = File(manifestPath).readAsStringSync();
  final plugin = File(pluginPath).readAsStringSync();

  test('every mark but the two plain ones names a palette', () {
    final named = <String>{
      for (final mark in AppIconMark.values)
        if (mark != AppIconMark.silhouette && mark != AppIconMark.legacy)
          mark.name,
    };
    expect(named, iconGradientPresets.keys.toSet());
    expect(AppIconMark.silhouette.gradient, isNull);
    expect(AppIconMark.legacy.gradient, isNull);
  });

  test('a foreground is carried once however many marks share it', () {
    final foregrounds = launcherForegrounds();
    expect(foregrounds.toSet(), hasLength(foregrounds.length));

    for (final mark in AppIconMark.values) {
      for (final backdrop in AppIconBackdrop.values) {
        expect(
          foregrounds,
          contains(launcherForeground(mark, backdrop)),
          reason: launcherIcon(mark, backdrop),
        );
      }
    }
    expect(
      launcherForeground(AppIconMark.silhouette, AppIconBackdrop.dark),
      isNot(launcherForeground(AppIconMark.silhouette, AppIconBackdrop.light)),
    );
    expect(
      launcherForeground(AppIconMark.ocean, AppIconBackdrop.dark),
      launcherForeground(AppIconMark.ocean, AppIconBackdrop.light),
    );
  });

  test('every foreground the marks name is on disk', () {
    for (final foreground in launcherForegrounds()) {
      expect(
        File(
          '$resources/mipmap-xxxhdpi/ic_launcher_${foreground}_foreground'
          '.webp',
        ).existsSync(),
        isTrue,
        reason: foreground,
      );
    }
  });

  test('every mark and backdrop has the adaptive icon it names', () {
    final backgrounds = File('$resources/values/ic_launcher_background.xml')
        .readAsStringSync();

    for (final backdrop in AppIconBackdrop.values) {
      expect(
        backgrounds,
        contains('ic_launcher_background_${backdrop.name}'),
        reason: backdrop.name,
      );
    }

    for (final mark in AppIconMark.values) {
      for (final backdrop in AppIconBackdrop.values) {
        final icon = launcherIcon(mark, backdrop);
        final xml = File('$resources/mipmap-anydpi/$icon.xml');
        expect(xml.existsSync(), isTrue, reason: icon);

        final body = xml.readAsStringSync();
        expect(
          body,
          contains('@color/ic_launcher_background_${backdrop.name}'),
          reason: icon,
        );
        expect(
          body,
          contains(
            '@mipmap/ic_launcher_${launcherForeground(mark, backdrop)}_'
            'foreground',
          ),
          reason: icon,
        );
      }
    }
  });

  test('nothing is shipped that no mark names', () {
    final wanted = <String>{
      'ic_launcher_monochrome.webp',
      for (final foreground in launcherForegrounds())
        'ic_launcher_${foreground}_foreground.webp',
    };
    final found = Directory('$resources/mipmap-xxxhdpi')
        .listSync()
        .map((entry) => entry.uri.pathSegments.last)
        .where((name) => name.startsWith('ic_launcher'))
        .toSet();
    expect(found, wanted);
  });

  test('the manifest declares an alias for every mark and backdrop', () {
    for (final mark in AppIconMark.values) {
      for (final backdrop in AppIconBackdrop.values) {
        final alias = launcherAlias(mark, backdrop);
        expect(alias, startsWith(launcherAliasPrefix), reason: alias);
        expect(
          manifest,
          contains('android:name="io.verqis.client.$alias"'),
          reason: alias,
        );
        expect(
          manifest,
          contains('android:icon="@mipmap/${launcherIcon(mark, backdrop)}"'),
          reason: alias,
        );
      }
    }

    // Exactly one alias is enabled, or the launcher lists the app twice.
    expect('android:enabled="true"'.allMatches(manifest).length, 1);
    final enabled = RegExp(
      r'android:name="io[.]verqis[.]client[.](\w+)"[^>]*android:enabled="true"',
    ).firstMatch(manifest);
    expect(
      enabled?.group(1),
      launcherAlias(defaultAppIconMark, defaultAppIconBackdrop),
    );
    expect(
      manifest,
      contains(
        'android:icon="@mipmap/'
        '${launcherIcon(defaultAppIconMark, defaultAppIconBackdrop)}"',
      ),
    );
  });

  test("every alias but the silhouette's names a colour for the mark", () {
    final aliases = RegExp(
      r'<activity-alias\s+android:name="io[.]verqis[.]client[.](\w+)"'
      r'.*?</activity-alias>',
      dotAll: true,
    ).allMatches(manifest);
    final coloured = <String>{
      for (final alias in aliases)
        if (RegExp(
          r'android:name="io[.]verqis[.]client[.]markColor"\s+'
          r'android:value="#[0-9A-F]{6}"',
        ).hasMatch(alias.group(0) ?? ''))
          alias.group(1) ?? '',
    };
    expect(coloured, <String>{
      for (final mark in AppIconMark.values)
        if (mark != AppIconMark.silhouette)
          for (final backdrop in AppIconBackdrop.values)
            launcherAlias(mark, backdrop),
    });
  });

  /// The manifest resolves a relative alias against the Gradle namespace, so
  /// only the name after the package is compared.
  test('the plugin looks for the aliases the manifest declares', () {
    expect(plugin, contains('LAUNCHER_ALIAS_PREFIX = "$launcherAliasPrefix"'));
    expect(
      plugin,
      isNot(contains(r'${context.packageName}.$LAUNCHER_ALIAS_PREFIX')),
    );
  });

  group('the setting', () {
    test('reads back what it wrote', () {
      final settings = AppMarkSettings(
        mark: AppIconMark.aurora,
        backdrop: AppIconBackdrop.light,
        custom: IconGradient(const <int>[0x112233, 0x445566, 0x778899]),
        useCustom: true,
      );
      expect(AppMarkSettings.decode(settings.encode()), settings);
    });

    test('a palette that was kept but is not worn survives the trip', () {
      final settings = AppMarkSettings(
        custom: IconGradient(const <int>[0x112233, 0x445566]),
      );
      final decoded = AppMarkSettings.decode(settings.encode());
      expect(decoded.custom, settings.custom);
      expect(decoded.useCustom, isFalse);
      expect(decoded.palette, defaultAppIconMark.gradient);
    });

    test('nonsense falls back rather than throwing', () {
      expect(AppMarkSettings.decode(null), const AppMarkSettings());
      expect(AppMarkSettings.decode('{'), const AppMarkSettings());
      expect(AppMarkSettings.decode('[]'), const AppMarkSettings());
      expect(
        AppMarkSettings.decode('{"mark":"teal","backdrop":"beige"}'),
        const AppMarkSettings(),
      );
      expect(
        AppMarkSettings.decode('{"custom":"nope","useCustom":true}').useCustom,
        isFalse,
      );
    });

    test('what a mark is painted with follows the choice', () {
      const silhouette = AppMarkSettings(mark: AppIconMark.silhouette);
      expect(silhouette.palette, isNull);
      expect(silhouette.isSilhouette, isTrue);
      expect(silhouette.isArtwork, isFalse);

      const preset = AppMarkSettings(mark: AppIconMark.fire);
      expect(preset.palette, iconGradientPresets['fire']);

      final own = AppMarkSettings(
        mark: AppIconMark.fire,
        custom: IconGradient(const <int>[0x000001, 0x000002]),
        useCustom: true,
      );
      expect(own.palette, own.custom);
      expect(own.isArtwork, isFalse);
      expect(own.isSilhouette, isFalse);
    });
  });
}

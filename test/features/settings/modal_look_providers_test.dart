import 'package:verqis_client/app/preferences.dart';
import 'package:verqis_client/app/theme/theme_providers.dart';
import 'package:verqis_client/domain/settings/modal_look.dart';
import 'package:verqis_client/features/settings/modal_look_providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  late ProviderContainer container;

  Future<ProviderContainer> build() async {
    final preferences = await SharedPreferencesWithCache.create(
      cacheOptions: const SharedPreferencesWithCacheOptions(
        allowList: appPreferenceKeys,
      ),
    );
    return ProviderContainer(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
    );
  }

  setUp(() async {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
    container = await build();
  });

  tearDown(() => container.dispose());

  group('the look of modals', () {
    test('a new installation docks them with the tone on top', () {
      expect(container.read(modalLookControllerProvider), const ModalLook());
      expect(const ModalLook().skin, ModalSkin.dock);
      expect(const ModalLook().toneOnTop, isTrue);
    });

    test('every choice survives a restart of the container', () async {
      final look = container.read(modalLookControllerProvider.notifier);
      await look.setSkin(ModalSkin.halo);
      await look.setToneOnTop(false);
      await look.setToneSource(ModalToneSource.meaning);
      await look.setScrim(ModalScrim.strong);
      await look.setTitleIcon(false);
      await look.setAnswerLayout(ModalAnswerLayout.bar);
      await look.setCancelStyle(ModalCancelStyle.button);
      await look.setActionStyle(ModalActionStyle.soft);
      await look.setActionIcon(false);
      await look.setHoldDanger(false);
      await look.setDockFullWidth(true);
      await look.setDockToBottom(true);
      await look.setDockSubject(false);
      await look.setGlassBlur(GlassBlur.light);
      await look.setGlassSurface(GlassSurface.clear);
      await look.setRowLift(false);
      await look.setHaloGlow(HaloGlow.quiet);
      await look.setHaloBadge(HaloBadge.accent);
      container.dispose();

      container = await build();
      expect(
        container.read(modalLookControllerProvider),
        const ModalLook(
          skin: ModalSkin.halo,
          toneOnTop: false,
          toneSource: ModalToneSource.meaning,
          scrim: ModalScrim.strong,
          titleIcon: false,
          answerLayout: ModalAnswerLayout.bar,
          cancelStyle: ModalCancelStyle.button,
          actionStyle: ModalActionStyle.soft,
          actionIcon: false,
          holdDanger: false,
          dockFullWidth: true,
          dockToBottom: true,
          dockSubject: false,
          glassBlur: GlassBlur.light,
          glassSurface: GlassSurface.clear,
          rowLift: false,
          haloGlow: HaloGlow.quiet,
          haloBadge: HaloBadge.accent,
        ),
      );
    });

    test('the look is reset with the settings', () {
      expect(
        resettablePreferenceKeys.containsAll(modalLookPreferenceKeys),
        isTrue,
      );
    });
  });
}

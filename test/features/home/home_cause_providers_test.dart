import 'package:verqis_client/features/home/home_cause_providers.dart';
import 'package:flutter_test/flutter_test.dart';

HomeWarning? _shown(Set<HomeWarning> held, {Set<HomeWarning>? relevant}) =>
    visibleCause(
      HomeWarnings(held: held, relevant: relevant ?? held),
      due: HomeWarning.values.toSet(),
    );

void main() {
  group('the one cause on the home screen', () {
    test('is nothing while nothing holds', () {
      expect(_shown(const {}), isNull);
    });

    test('is the network rather than the silence it causes', () {
      expect(
        _shown(const {HomeWarning.offline, HomeWarning.silence}),
        HomeWarning.offline,
      );
      expect(
        _shown(const {HomeWarning.portal, HomeWarning.unanswered}),
        HomeWarning.portal,
      );
      expect(
        _shown(const {HomeWarning.offline, HomeWarning.starved}),
        HomeWarning.offline,
      );
    });

    test('is the VPN that takes the traffic rather than the silence', () {
      expect(
        _shown(const {HomeWarning.foreignTunnel, HomeWarning.silence}),
        HomeWarning.foreignTunnel,
      );
    });

    test('is the service rather than what only the service can report', () {
      expect(
        _shown(const {
          HomeWarning.service,
          HomeWarning.killSwitchFailed,
          HomeWarning.foreignTunnel,
          HomeWarning.startGuard,
          HomeWarning.unsaved,
        }),
        HomeWarning.service,
      );
    });

    test('names the unsaved settings last', () {
      expect(
        _shown(const {HomeWarning.unsaved, HomeWarning.proxyInUse}),
        HomeWarning.proxyInUse,
      );
      expect(_shown(const {HomeWarning.unsaved}), HomeWarning.unsaved);
    });

    test('keeps a consequence quiet behind a cause that is not shown', () {
      expect(
        _shown(
          const {HomeWarning.offline, HomeWarning.silence},
          relevant: const {HomeWarning.silence},
        ),
        isNull,
      );
    });

    test('leaves out what has nothing to explain', () {
      expect(
        _shown(
          const {HomeWarning.foreignTunnel, HomeWarning.startGuard},
          relevant: const {HomeWarning.startGuard},
        ),
        HomeWarning.startGuard,
      );
    });

    test('leaves out what has not held long enough', () {
      expect(
        visibleCause(
          const HomeWarnings(
            held: {HomeWarning.portal, HomeWarning.startGuard},
            relevant: {HomeWarning.portal, HomeWarning.startGuard},
          ),
          due: const {HomeWarning.startGuard},
        ),
        HomeWarning.startGuard,
      );
    });
  });
}

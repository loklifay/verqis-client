import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/traffic/resolver_comparison.dart';

const ResolverSide _public = ResolverSide(
  status: ResolverStatus.answered,
  resolver: '1.1.1.1',
  addresses: ['104.16.0.1', '2606:4700::1'],
);

ResolverVerdict _verdict(
  ResolverSide network, {
  ResolverSide tunnel = _public,
}) => ResolverComparison(tunnel: tunnel, network: network).verdict;

void main() {
  group('what the network said against the tunnel', () {
    test('a shared address is the same answer', () {
      expect(
        _verdict(
          const ResolverSide(
            status: ResolverStatus.answered,
            addresses: ['104.16.0.1'],
          ),
        ),
        ResolverVerdict.same,
      );
    });

    /// A CDN hands each network its nearest node.
    test('public addresses apart are told apart from a block', () {
      expect(
        _verdict(
          const ResolverSide(
            status: ResolverStatus.answered,
            addresses: ['151.101.1.1'],
          ),
        ),
        ResolverVerdict.differentPublic,
      );
    });

    test('no such name where the tunnel resolves it is a block', () {
      expect(
        _verdict(
          const ResolverSide(
            status: ResolverStatus.answered,
            rcode: rcodeNameError,
          ),
        ),
        ResolverVerdict.networkBlocks,
      );
    });

    test('a refusal or an empty answer is a block too', () {
      expect(
        _verdict(const ResolverSide(status: ResolverStatus.answered, rcode: 5)),
        ResolverVerdict.networkBlocks,
      );
      expect(
        _verdict(const ResolverSide(status: ResolverStatus.answered)),
        ResolverVerdict.networkBlocks,
      );
    });

    test('a failing server is told apart from a block', () {
      for (final side in const [
        ResolverSide(
          status: ResolverStatus.answered,
          rcode: rcodeServerFailure,
          rcodeA: rcodeServerFailure,
          rcodeAaaa: rcodeServerFailure,
        ),
        ResolverSide(
          status: ResolverStatus.answered,
          rcodeA: rcodeServerFailure,
          rcodeAaaa: rcodeSuccess,
        ),
      ]) {
        expect(_verdict(side), ResolverVerdict.networkFails);
      }
    });

    test('an answer cut short blocks nothing by what it lacks', () {
      const cut = ResolverSide(
        status: ResolverStatus.answered,
        truncated: true,
      );

      expect(_verdict(cut), ResolverVerdict.truncated);
      expect(_verdict(_public, tunnel: cut), ResolverVerdict.truncated);
    });

    test('the addresses of an answer cut short still count', () {
      expect(
        _verdict(
          const ResolverSide(
            status: ResolverStatus.answered,
            addresses: ['104.16.0.1'],
            truncated: true,
          ),
        ),
        ResolverVerdict.same,
      );
    });

    test('a sinkhole or a private stub page is a replaced answer', () {
      for (final stub in ['0.0.0.0', '10.10.34.36', '127.0.0.1', '::']) {
        expect(
          _verdict(
            ResolverSide(status: ResolverStatus.answered, addresses: [stub]),
          ),
          ResolverVerdict.networkSpoofs,
          reason: stub,
        );
      }
    });

    /// A name of the local network resolves to a private address on both.
    test('a private address on both sides is not a replacement', () {
      const local = ResolverSide(
        status: ResolverStatus.answered,
        addresses: ['192.168.1.10'],
      );

      expect(_verdict(local, tunnel: local), ResolverVerdict.same);
    });

    test('silence about a name the tunnel resolves is said apart', () {
      expect(
        _verdict(const ResolverSide(status: ResolverStatus.silent)),
        ResolverVerdict.networkSilent,
      );
    });

    test('a network that named no resolver was not asked', () {
      expect(
        _verdict(const ResolverSide(status: ResolverStatus.none)),
        ResolverVerdict.networkUnasked,
      );
      expect(
        _verdict(const ResolverSide(status: ResolverStatus.failed)),
        ResolverVerdict.networkUnasked,
      );
    });
  });

  group('when the tunnel has nothing to compare with', () {
    test('a silent tunnel resolver decides nothing', () {
      expect(
        _verdict(
          _public,
          tunnel: const ResolverSide(status: ResolverStatus.silent),
        ),
        ResolverVerdict.tunnelSilent,
      );
    });

    test('a name neither side knows is the same answer', () {
      const nowhere = ResolverSide(
        status: ResolverStatus.answered,
        rcode: rcodeNameError,
      );

      expect(_verdict(nowhere, tunnel: nowhere), ResolverVerdict.same);
    });

    test('an address only the network gives is told apart from two', () {
      for (final tunnel in const [
        ResolverSide(status: ResolverStatus.answered, rcode: rcodeNameError),
        ResolverSide(status: ResolverStatus.answered),
      ]) {
        expect(_verdict(_public, tunnel: tunnel), ResolverVerdict.tunnelEmpty);
      }
    });

    test('silence of the network is never the same answer', () {
      expect(
        _verdict(
          const ResolverSide(status: ResolverStatus.silent),
          tunnel: const ResolverSide(
            status: ResolverStatus.answered,
            rcode: rcodeNameError,
          ),
        ),
        ResolverVerdict.networkSilent,
      );
    });
  });

  group('one family against the other', () {
    test('a refusal of one family beside a success is incomplete', () {
      const side = ResolverSide(
        status: ResolverStatus.answered,
        addresses: ['2001:db8::7'],
        rcodeA: rcodeServerFailure,
        rcodeAaaa: rcodeSuccess,
      );

      expect(side.incomplete, (
        family: AddressFamily.ipv4,
        rcode: rcodeServerFailure,
      ));
    });

    test('silence of one family beside a success is incomplete', () {
      const side = ResolverSide(
        status: ResolverStatus.answered,
        addresses: ['198.51.100.7'],
        rcodeA: rcodeSuccess,
      );

      expect(side.incomplete, (family: AddressFamily.ipv6, rcode: null));
    });

    test('both families alike or no codes at all are complete', () {
      for (final side in const [
        ResolverSide(
          status: ResolverStatus.answered,
          rcodeA: rcodeSuccess,
          rcodeAaaa: rcodeSuccess,
        ),
        ResolverSide(
          status: ResolverStatus.answered,
          rcode: rcodeServerFailure,
          rcodeA: rcodeServerFailure,
          rcodeAaaa: rcodeServerFailure,
        ),
        ResolverSide(status: ResolverStatus.answered),
        ResolverSide(status: ResolverStatus.silent),
      ]) {
        expect(side.incomplete, isNull);
      }
    });
  });
}

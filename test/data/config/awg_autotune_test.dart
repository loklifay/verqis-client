import 'dart:math';

import 'package:verqis_client/data/config/awg_autotune.dart';
import 'package:verqis_client/data/config/awg_generator.dart';
import 'package:verqis_client/data/config/awg_mimicry.dart';
import 'package:verqis_client/data/config/awg_overhead.dart';
import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/domain/protocol/vpn_protocol.dart';
import 'package:flutter_test/flutter_test.dart';

const AwgOverhead _cheap = AwgOverhead(perPacket: 12, perHandshake: 100);
const AwgOverhead _dear = AwgOverhead(perPacket: 40, perHandshake: 900);

CandidateMeasurement _measured({
  Duration? rise = const Duration(seconds: 10),
  bool held = true,
  List<double> speeds = const <double>[],
  AwgOverhead overhead = _cheap,
}) => CandidateMeasurement(
  rise: rise,
  held: held,
  speeds: speeds,
  overhead: overhead,
);

TuningResult _result(
  CandidateMeasurement measurement, {
  CandidateKind kind = CandidateKind.preset,
  AwgPreset preset = AwgPreset.balanced,
}) => TuningResult(
  candidate: TuningCandidate(
    settings: const <String, Object?>{},
    kind: kind,
    preset: kind == CandidateKind.preset ? preset : null,
  ),
  measurement: measurement,
);

/// A 3.1 set with signature packets, as the default criteria demand.
Map<String, Object?> _full() => <String, Object?>{
  ConfigKeys.junkPacketCount: '4',
  ConfigKeys.junkPacketMinSize: '10',
  ConfigKeys.junkPacketMaxSize: '50',
  ConfigKeys.headerProtectionKey:
      'MPp5aDTY9YkMw3qsx/V7pgV034uLTiFEMDZcuVoTeUM=',
  ConfigKeys.contentPaddingAddition: '10-100',
  ConfigKeys.specialJunk1: '<b 0xbeef>',
};

void main() {
  group('what is allowed to compete', () {
    test('a set below the floor does not', () {
      const criteria = TuningCriteria();
      final plain = _full()
        ..remove(ConfigKeys.headerProtectionKey)
        ..remove(ConfigKeys.contentPaddingAddition)
        ..remove(ConfigKeys.specialJunk1);

      expect(criteria.admits(plain), isFalse);
    });

    test(
      'a set without signature packets does not, while they are required',
      () {
        const criteria = TuningCriteria();
        final unsigned = _full()..remove(ConfigKeys.specialJunk1);

        expect(criteria.admits(unsigned), isFalse);
        expect(
          const TuningCriteria(requireSignature: false).admits(unsigned),
          isTrue,
        );
      },
    );

    test('a set that carries everything does', () {
      expect(const TuningCriteria().admits(_full()), isTrue);
    });
  });

  group('which of two measurements is better', () {
    test('one that came up beats one that did not', () {
      expect(
        compareMeasurements(_measured(), _measured(rise: null, held: false)),
        isNegative,
      );
    });

    test('holding beats not holding, whatever the speed', () {
      final flapped = _measured(held: false, speeds: const [90]);
      final steady = _measured(speeds: const [40]);

      expect(compareMeasurements(steady, flapped), isNegative);
    });

    test('a second of rise is not a difference', () {
      final quick = _measured(rise: const Duration(seconds: 10));
      final slower = _measured(rise: const Duration(seconds: 11));

      expect(compareMeasurements(quick, slower), isZero);
    });

    test('ten seconds of rise is', () {
      final quick = _measured(rise: const Duration(seconds: 10));
      final slower = _measured(rise: const Duration(seconds: 20));

      expect(compareMeasurements(quick, slower), isNegative);
    });

    test('a speed within a tenth is the same speed', () {
      expect(
        compareMeasurements(
          _measured(speeds: const [90]),
          _measured(speeds: const [85]),
        ),
        isZero,
      );
    });

    /// Nine runs of one set measured 40.7 to 95.3 Mbit/s.
    test('overlapping spreads are not a difference', () {
      final wide = _measured(speeds: const [40.7, 72.6, 95.3]);
      final narrow = _measured(speeds: const [55, 60, 66]);

      expect(compareMeasurements(wide, narrow), isZero);
    });

    test('spreads that do not overlap are', () {
      final fast = _measured(speeds: const [88, 90, 95]);
      final slow = _measured(speeds: const [40, 44, 48]);

      expect(compareMeasurements(fast, slow), isNegative);
    });

    test('the cheaper set wins when nothing else separates them', () {
      expect(
        compareMeasurements(
          _measured(overhead: _cheap),
          _measured(overhead: _dear),
        ),
        isNegative,
      );
    });
  });

  group('what the run amounts to', () {
    test('the winner is decided by the measurements alone', () {
      final results = <TuningResult>[
        _result(_measured(rise: const Duration(seconds: 30))),
        _result(
          _measured(rise: const Duration(seconds: 4)),
          preset: AwgPreset.speed,
        ),
        _result(_measured(rise: null, held: false)),
      ];

      final outcome = chooseWinner(results);

      expect(outcome.decided, isTrue);
      expect(outcome.winner!.candidate.preset, AwgPreset.speed);
      expect(
        chooseWinner(results.reversed.toList()).winner!.candidate.preset,
        AwgPreset.speed,
      );
    });

    test('nothing that came up is not a winner', () {
      final outcome = chooseWinner(<TuningResult>[
        _result(_measured(rise: null, held: false)),
        _result(_measured(rise: null, held: false)),
      ]);

      expect(outcome.decided, isFalse);
      expect(outcome.refusal, TuningRefusal.noneRose);
    });

    test('two that cannot be told apart produce no winner', () {
      final outcome = chooseWinner(<TuningResult>[
        _result(_measured(speeds: const [90])),
        _result(_measured(speeds: const [88]), preset: AwgPreset.speed),
      ]);

      expect(outcome.decided, isFalse);
      expect(outcome.refusal, TuningRefusal.tooCloseToCall);
    });

    test('the set already running winning is said so, not applied', () {
      final outcome = chooseWinner(<TuningResult>[
        _result(_measured(speeds: const [90]), kind: CandidateKind.current),
        _result(_measured(speeds: const [40]), preset: AwgPreset.speed),
      ]);

      expect(outcome.decided, isFalse);
      expect(outcome.refusal, TuningRefusal.currentIsBest);
    });

    test('an empty run is not a winner either', () {
      expect(chooseWinner(const <TuningResult>[]).decided, isFalse);
    });
  });

  group('the first stage', () {
    test('is the four presets and whatever is running now', () async {
      final plan = await planPresets(
        current: _full(),
        criteria: const TuningCriteria(),
        container: DockerContainer.awg2,
        random: Random(7),
      );

      expect(plan, hasLength(AwgPreset.values.length + 1));
      expect(plan.first.kind, CandidateKind.current);
      expect(
        plan.skip(1).map((candidate) => candidate.preset),
        AwgPreset.values,
      );
      for (final candidate in plan.skip(1)) {
        expect(const TuningCriteria().admits(candidate.settings), isTrue);
      }
    });

    /// The older container has no line for half of a 3.1 set.
    test(
      'the older container offers nothing to compare against a 3.1 floor',
      () async {
        final plan = await planPresets(
          current: _full(),
          criteria: const TuningCriteria(),
          container: DockerContainer.awg,
          random: Random(7),
        );

        expect(
          plan.where((candidate) => candidate.kind == CandidateKind.preset),
          isEmpty,
        );
        expect(plan.length, lessThan(2));
      },
    );

    test(
      'a set running below the floor does not compete with itself',
      () async {
        final plan = await planPresets(
          current: const <String, Object?>{ConfigKeys.junkPacketCount: '4'},
          criteria: const TuningCriteria(),
          container: DockerContainer.awg2,
          random: Random(7),
        );

        expect(
          plan.where((candidate) => candidate.kind == CandidateKind.current),
          isEmpty,
        );
      },
    );
  });

  group('the second stage', () {
    test('moves one parameter at a time and leaves the rest alone', () async {
      final winner = await generateAwgObfuscation(
        const AwgGenerationRequest(mimicry: AwgMimicry.dnsQuery),
        random: Random(3),
      );

      final plan = await planDescent(
        winner: winner,
        criteria: const TuningCriteria(),
        container: DockerContainer.awg2,
        random: Random(3),
      );

      expect(plan, isNotEmpty);
      for (final candidate in plan) {
        final moved = <String>[
          for (final key in ConfigKeys.awgProtocolKeys)
            if (candidate.settings[key] != winner[key]) key,
        ];
        expect(moved, isNotEmpty, reason: 'a candidate equal to the winner');
        switch (candidate.kind) {
          case CandidateKind.junkCount:
            expect(moved, [ConfigKeys.junkPacketCount]);
          case CandidateKind.junkSize:
            expect(moved.toSet(), {
              ConfigKeys.junkPacketMinSize,
              ConfigKeys.junkPacketMaxSize,
            });
          case CandidateKind.padding:
            expect(moved, [ConfigKeys.contentPaddingAddition]);
          case CandidateKind.timings:
            expect(
              moved.toSet(),
              awgTimingsOf(AwgPreset.balanced).keys.toSet()
                ..removeWhere((key) => candidate.settings[key] == winner[key]),
            );
          case CandidateKind.mimicry:
            expect(moved.every((key) => key.startsWith('I')), isTrue);
          case CandidateKind.current || CandidateKind.preset:
            fail('the descent produced a first-stage candidate');
        }
      }
    });

    test('every candidate still clears the floor', () async {
      final winner = await generateAwgObfuscation(
        const AwgGenerationRequest(mimicry: AwgMimicry.dnsQuery),
        random: Random(11),
      );

      final plan = await planDescent(
        winner: winner,
        criteria: const TuningCriteria(),
        container: DockerContainer.awg2,
        random: Random(11),
      );

      for (final candidate in plan) {
        expect(const TuningCriteria().admits(candidate.settings), isTrue);
      }
    });
  });

  group('what a run is told to look for', () {
    test('survives being written down and read back', () {
      const criteria = TuningCriteria(
        minVersion: AwgVersion.v15,
        requireSignature: false,
        holdWindow: Duration(minutes: 3),
      );

      expect(TuningCriteria.decode(criteria.encode()), criteria);
    });

    test('nothing remembered is the defaults', () {
      expect(TuningCriteria.decode(null), const TuningCriteria());
      expect(TuningCriteria.decode('nonsense'), const TuningCriteria());
    });
  });
}

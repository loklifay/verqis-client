import '../../domain/traffic/dpi_strategy.dart';

/// Walked in order, cheapest first, starting with no strategy at all. A
/// candidate the router refuses fails the whole search.
const List<DpiStrategy> dpiProbeCandidates = [
  DpiStrategy.none,

  DpiStrategy(
    tls: DpiStream(split: ['midsld']),
    http: DpiStream(split: ['method+2']),
  ),
  DpiStrategy(
    tls: DpiStream(split: ['1']),
    http: DpiStream(split: ['method+2']),
  ),
  DpiStrategy(
    tls: DpiStream(split: ['2']),
    http: DpiStream(split: ['method+2']),
  ),
  DpiStrategy(
    tls: DpiStream(split: ['host+1']),
    http: DpiStream(split: ['method+2']),
  ),
  DpiStrategy(
    tls: DpiStream(split: ['endhost']),
    http: DpiStream(split: ['method+2']),
  ),

  DpiStrategy(
    tls: DpiStream(split: ['1'], records: ['midsld']),
    http: DpiStream(split: ['method+2']),
  ),
  DpiStrategy(
    tls: DpiStream(split: ['midsld'], records: ['midsld']),
    http: DpiStream(split: ['method+2']),
  ),

  DpiStrategy(
    tls: DpiStream(split: ['1', 'midsld'], disorder: true),
    http: DpiStream(split: ['method+2'], disorder: true),
  ),
  DpiStrategy(
    tls: DpiStream(split: ['1', 'midsld'], disorder: true, outOfBand: true),
    http: DpiStream(split: ['method+2'], disorder: true),
  ),

  // A whitelisted decoy suppresses the freeze. Four hops reach a near server.
  DpiStrategy(
    tls: DpiStream(split: ['-1'], fake: true, fakeName: whitelistedFakeName),
    http: DpiStream(split: ['-1'], fake: true, fakeName: whitelistedFakeName),
  ),
  DpiStrategy(
    tls: DpiStream(
      split: ['-1'],
      fake: true,
      fakeHops: 4,
      fakeName: whitelistedFakeName,
    ),
    http: DpiStream(
      split: ['-1'],
      fake: true,
      fakeHops: 4,
      fakeName: whitelistedFakeName,
    ),
  ),
  // A mobile network that passes only domestic services passes a domestic name.
  DpiStrategy(
    tls: DpiStream(split: ['-1'], fake: true, fakeName: domesticFakeName),
    http: DpiStream(split: ['-1'], fake: true, fakeName: domesticFakeName),
  ),
  DpiStrategy(
    tls: DpiStream(split: ['-1'], fake: true, fakeName: 'ya.ru'),
    http: DpiStream(split: ['-1'], fake: true, fakeName: 'ya.ru'),
  ),
  // The decoy seen three times, ranked below single decoys for its timeouts.
  DpiStrategy(
    tls: DpiStream(
      split: ['-1'],
      fake: true,
      fakeName: whitelistedFakeName,
      fakeRepeats: 2,
    ),
    http: DpiStream(split: ['-1'], fake: true, fakeName: whitelistedFakeName),
  ),
  // A scrambled decoy, for a box that blocks by list.
  DpiStrategy(
    tls: DpiStream(split: ['-1'], fake: true),
    http: DpiStream(split: ['-1'], fake: true),
  ),

  // A record version the box does not expect but the server ignores.
  DpiStrategy(
    tls: DpiStream(split: ['midsld'], tlsMinor: 2),
    http: DpiStream(split: ['method+2']),
  ),
  // disoob, for a box that reads urgent data inline.
  DpiStrategy(
    tls: DpiStream(split: ['1', 'midsld'], outOfBandData: true, disorder: true),
    http: DpiStream(split: ['method+2'], outOfBandData: true, disorder: true),
  ),
  // Combinations, for a box that needs two mechanisms at once.
  DpiStrategy(
    tls: DpiStream(
      split: ['host+14', '-1'],
      fake: true,
      fakeName: whitelistedFakeName,
      disorder: true,
    ),
    http: DpiStream(split: ['method+2'], disorder: true),
  ),
  DpiStrategy(
    tls: DpiStream(
      split: ['-1'],
      records: ['midsld'],
      fake: true,
      fakeName: whitelistedFakeName,
    ),
    http: DpiStream(split: ['method+2']),
  ),
  // Positions by number alone, for a handshake with no name to aim at (ECH).
  DpiStrategy(
    tls: DpiStream(split: ['1'], records: ['1']),
    http: DpiStream(split: ['method+2']),
  ),
  DpiStrategy(
    tls: DpiStream(
      split: ['1', 'sld', 'midsld', 'endhost', '-1'],
      disorder: true,
    ),
    http: DpiStream(split: ['method+2'], disorder: true),
  ),
];

/// Per candidate: the handshake (up to five seconds for a blocked one to hang)
/// plus reading the body far enough to see whether it freezes past 16 KB.
const Duration dpiProbeTimeout = Duration(seconds: 10);

/// Per address of a name: a QUIC server answers its Initial in one round
/// trip, and a client resends the Initial within this.
const Duration dpiProbeQuicTimeout = Duration(seconds: 4);

/// Each name is tried this many times: a box behind a balancer answers one way
/// and then the other, and a set that opened a name once may not the next time.
const int dpiProbeRounds = 3;

/// Past this a search takes longer than anybody waits for it.
const int dpiProbeNamesLimit = 5;

/// A name is tried on at most this many addresses, each with the timeout of
/// its own: `dpiprobe.TargetsAtMost` of both engines.
const int dpiProbeAddressesAtMost = 3;

/// A name silent on every address is asked twice more, with version 2 and
/// with a reserved prelude.
const int _quicQuestionsAtMost = dpiProbeAddressesAtMost + 2;

/// The longest both engines ask about the QUIC of one name.
Duration dpiProbeQuicAtMost(Duration timeout) => timeout * _quicQuestionsAtMost;

/// What a search keeps of its budget to ask the QUIC of [names] names,
/// [concurrency] at a time.
Duration dpiProbeQuicReserve(int names, {required int concurrency}) =>
    dpiProbeQuicAtMost(dpiProbeQuicTimeout) *
    ((names + concurrency - 1) ~/ concurrency);

/// The whole of a search on the router, QUIC included: room for one lane to
/// walk a censored name whose handshakes hang to their 5 s cut, 165 s.
const Duration dpiProbeBudget = Duration(seconds: 180);

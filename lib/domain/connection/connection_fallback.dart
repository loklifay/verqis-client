import 'package:meta/meta.dart';

import 'connection_variant.dart';

/// Each is a platform fact or a meaningful silence, never a guess.
enum VariantFailure {
  /// The WireGuard family never completed a handshake: typically a filtered UDP
  /// port.
  noHandshake,

  /// Bytes went out and none came back: typically a blocked XRay.
  noAnswer,

  /// Not raised, or down on its own before anything could be judged.
  refused,

  /// Up and down again too soon to count, or two half-working variants would
  /// alternate forever.
  flapped,

  /// An XRay way in over TCP held, and a request padded past 24 KB stalled or
  /// was cut inside its answer: the filter that lets a handshake and a short
  /// page through and freezes the bytes after them.
  frozen,

  /// Left by hand before it was judged.
  skipped,
}

@immutable
final class TriedVariant {
  const TriedVariant(this.variant, this.failure);

  final ConnectionVariant variant;
  final VariantFailure failure;
}

/// Not part of `ConnectionStatus`, where every phase would mean «connecting».
enum FallbackPhase {
  /// None asked for, or one ended in a tunnel that holds.
  idle,

  /// A subscription's servers are measured before the first way in.
  picking,

  trying,

  /// The pause grows: hammering the ways in a loop is a pattern in itself.
  waiting,

  /// No internet, the chain spends no variant on it.
  offline,

  exhausted,
}

/// The subscription of the active server asked again once a walk ran out.
enum SubscriptionRefetch {
  asking,

  /// Answered without a server added or moved, or with nothing to walk again.
  nothingNew,

  failed,
}

@immutable
final class FallbackState {
  const FallbackState({
    this.phase = FallbackPhase.idle,
    this.variants = const <ConnectionVariant>[],
    this.attempt = 0,
    this.tried = const <TriedVariant>[],
    this.leftSilent,
    this.refetch,
    this.skippable = false,
  });

  static const FallbackState idle = FallbackState();

  final FallbackPhase phase;

  /// In trying order.
  final List<ConnectionVariant> variants;

  /// The one being tried, or next.
  final int attempt;

  /// Oldest first.
  final List<TriedVariant> tried;

  /// The way in a held session went silent on, when that is why this chain
  /// runs: its first attempt is then already a fallback.
  final ConnectionVariant? leftSilent;

  /// Only once the walk ran out.
  final SubscriptionRefetch? refetch;

  /// The current way in keeps silent and another one follows it.
  final bool skippable;

  bool get hasNext => attempt + 1 < variants.length;

  /// The first attempt of a chain is a fallback only after a silent way in.
  bool get isFallingBack => tried.isNotEmpty || leftSilent != null;

  bool get isRunning =>
      phase == FallbackPhase.picking ||
      phase == FallbackPhase.trying ||
      phase == FallbackPhase.waiting ||
      phase == FallbackPhase.offline;

  ConnectionVariant? get current =>
      attempt < variants.length ? variants[attempt] : null;

  /// One-based.
  int get position => attempt + 1;

  int get total => variants.length;

  /// Null before any was judged.
  VariantFailure? get lastFailure => tried.isEmpty ? null : tried.last.failure;

  /// [skippable] belongs to one moment of an attempt and is not carried over.
  FallbackState copyWith({
    FallbackPhase? phase,
    List<ConnectionVariant>? variants,
    int? attempt,
    List<TriedVariant>? tried,
    SubscriptionRefetch? refetch,
    bool skippable = false,
  }) => FallbackState(
    phase: phase ?? this.phase,
    variants: variants ?? this.variants,
    attempt: attempt ?? this.attempt,
    tried: tried ?? this.tried,
    leftSilent: leftSilent,
    refetch: refetch ?? this.refetch,
    skippable: skippable,
  );
}

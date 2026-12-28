// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'control_routes_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Runs on another isolate, which a widget test cannot wait for.

@ProviderFor(controlReviewer)
final controlReviewerProvider = ControlReviewerProvider._();

/// Runs on another isolate, which a widget test cannot wait for.

final class ControlReviewerProvider
    extends
        $FunctionalProvider<ControlReviewer, ControlReviewer, ControlReviewer>
    with $Provider<ControlReviewer> {
  /// Runs on another isolate, which a widget test cannot wait for.
  ControlReviewerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'controlReviewerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$controlReviewerHash();

  @$internal
  @override
  $ProviderElement<ControlReviewer> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ControlReviewer create(Ref ref) {
    return controlReviewer(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ControlReviewer value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ControlReviewer>(value),
    );
  }
}

String _$controlReviewerHash() => r'2c7ceff45b30438ed90cfb22e8f91a1132e2c244';

/// The policies a fetched list is checked under, each a column of the control
/// names. A profile without rules of its own follows the standard one.

@ProviderFor(controlledPoliciesNow)
final controlledPoliciesNowProvider = ControlledPoliciesNowProvider._();

/// The policies a fetched list is checked under, each a column of the control
/// names. A profile without rules of its own follows the standard one.

final class ControlledPoliciesNowProvider
    extends
        $FunctionalProvider<
          List<ControlledPolicy>,
          List<ControlledPolicy>,
          List<ControlledPolicy>
        >
    with $Provider<List<ControlledPolicy>> {
  /// The policies a fetched list is checked under, each a column of the control
  /// names. A profile without rules of its own follows the standard one.
  ControlledPoliciesNowProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'controlledPoliciesNowProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$controlledPoliciesNowHash();

  @$internal
  @override
  $ProviderElement<List<ControlledPolicy>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  List<ControlledPolicy> create(Ref ref) {
    return controlledPoliciesNow(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<ControlledPolicy> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<ControlledPolicy>>(value),
    );
  }
}

String _$controlledPoliciesNowHash() =>
    r'0bde2da30b9f8f054ba588cde5bb5ac485ef9cd8';

/// Where the control names go by the rules in force.

@ProviderFor(controlRoutesNow)
final controlRoutesNowProvider = ControlRoutesNowProvider._();

/// Where the control names go by the rules in force.

final class ControlRoutesNowProvider
    extends
        $FunctionalProvider<
          AsyncValue<List<ControlCheck>>,
          List<ControlCheck>,
          FutureOr<List<ControlCheck>>
        >
    with
        $FutureModifier<List<ControlCheck>>,
        $FutureProvider<List<ControlCheck>> {
  /// Where the control names go by the rules in force.
  ControlRoutesNowProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'controlRoutesNowProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$controlRoutesNowHash();

  @$internal
  @override
  $FutureProviderElement<List<ControlCheck>> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<List<ControlCheck>> create(Ref ref) {
    return controlRoutesNow(ref);
  }
}

String _$controlRoutesNowHash() => r'a3e1e08cc6ef17033dc129faa95e0584060d3cf5';

/// The update the category [groupId] is kept from, judged by the rules as they
/// are now. Null where nothing is held.

@ProviderFor(heldUpdateReview)
final heldUpdateReviewProvider = HeldUpdateReviewFamily._();

/// The update the category [groupId] is kept from, judged by the rules as they
/// are now. Null where nothing is held.

final class HeldUpdateReviewProvider
    extends
        $FunctionalProvider<
          AsyncValue<HeldReview?>,
          HeldReview?,
          FutureOr<HeldReview?>
        >
    with $FutureModifier<HeldReview?>, $FutureProvider<HeldReview?> {
  /// The update the category [groupId] is kept from, judged by the rules as they
  /// are now. Null where nothing is held.
  HeldUpdateReviewProvider._({
    required HeldUpdateReviewFamily super.from,
    required String super.argument,
  }) : super(
         retry: null,
         name: r'heldUpdateReviewProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$heldUpdateReviewHash();

  @override
  String toString() {
    return r'heldUpdateReviewProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<HeldReview?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<HeldReview?> create(Ref ref) {
    final argument = this.argument as String;
    return heldUpdateReview(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is HeldUpdateReviewProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$heldUpdateReviewHash() => r'452244bf066fe62e6fdfc14261ff9bbf66e12365';

/// The update the category [groupId] is kept from, judged by the rules as they
/// are now. Null where nothing is held.

final class HeldUpdateReviewFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<HeldReview?>, String> {
  HeldUpdateReviewFamily._()
    : super(
        retry: null,
        name: r'heldUpdateReviewProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// The update the category [groupId] is kept from, judged by the rules as they
  /// are now. Null where nothing is held.

  HeldUpdateReviewProvider call(String groupId) =>
      HeldUpdateReviewProvider._(argument: groupId, from: this);

  @override
  String toString() => r'heldUpdateReviewProvider';
}

/// The held updates of the categories the policies still have, the longest
/// waiting first.

@ProviderFor(heldUpdates)
final heldUpdatesProvider = HeldUpdatesProvider._();

/// The held updates of the categories the policies still have, the longest
/// waiting first.

final class HeldUpdatesProvider
    extends
        $FunctionalProvider<
          List<HeldCategory>,
          List<HeldCategory>,
          List<HeldCategory>
        >
    with $Provider<List<HeldCategory>> {
  /// The held updates of the categories the policies still have, the longest
  /// waiting first.
  HeldUpdatesProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'heldUpdatesProvider',
        isAutoDispose: true,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$heldUpdatesHash();

  @$internal
  @override
  $ProviderElement<List<HeldCategory>> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  List<HeldCategory> create(Ref ref) {
    return heldUpdates(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(List<HeldCategory> value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<List<HeldCategory>>(value),
    );
  }
}

String _$heldUpdatesHash() => r'7d4ffa475c40c9d0110b55a2ed11dbeabe8463ba';

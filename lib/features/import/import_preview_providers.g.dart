// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'import_preview_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Null when the core builds the server, or could not be asked.

@ProviderFor(importRefusal)
final importRefusalProvider = ImportRefusalFamily._();

/// Null when the core builds the server, or could not be asked.

final class ImportRefusalProvider
    extends
        $FunctionalProvider<
          AsyncValue<ConfigFailure?>,
          ConfigFailure?,
          FutureOr<ConfigFailure?>
        >
    with $FutureModifier<ConfigFailure?>, $FutureProvider<ConfigFailure?> {
  /// Null when the core builds the server, or could not be asked.
  ImportRefusalProvider._({
    required ImportRefusalFamily super.from,
    required Server super.argument,
  }) : super(
         retry: null,
         name: r'importRefusalProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$importRefusalHash();

  @override
  String toString() {
    return r'importRefusalProvider'
        ''
        '($argument)';
  }

  @$internal
  @override
  $FutureProviderElement<ConfigFailure?> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<ConfigFailure?> create(Ref ref) {
    final argument = this.argument as Server;
    return importRefusal(ref, argument);
  }

  @override
  bool operator ==(Object other) {
    return other is ImportRefusalProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$importRefusalHash() => r'd6fc36966f83e44ccf967761e811f804b21292ad';

/// Null when the core builds the server, or could not be asked.

final class ImportRefusalFamily extends $Family
    with $FunctionalFamilyOverride<FutureOr<ConfigFailure?>, Server> {
  ImportRefusalFamily._()
    : super(
        retry: null,
        name: r'importRefusalProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Null when the core builds the server, or could not be asked.

  ImportRefusalProvider call(Server server) =>
      ImportRefusalProvider._(argument: server, from: this);

  @override
  String toString() => r'importRefusalProvider';
}

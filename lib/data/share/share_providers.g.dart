// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'share_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// A television answers the save picker with a stub, so there a file goes to
/// Downloads. The traits are read before the first frame.

@ProviderFor(fileExchange)
final fileExchangeProvider = FileExchangeProvider._();

/// A television answers the save picker with a stub, so there a file goes to
/// Downloads. The traits are read before the first frame.

final class FileExchangeProvider
    extends $FunctionalProvider<FileExchange, FileExchange, FileExchange>
    with $Provider<FileExchange> {
  /// A television answers the save picker with a stub, so there a file goes to
  /// Downloads. The traits are read before the first frame.
  FileExchangeProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'fileExchangeProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$fileExchangeHash();

  @$internal
  @override
  $ProviderElement<FileExchange> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  FileExchange create(Ref ref) {
    return fileExchange(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(FileExchange value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<FileExchange>(value),
    );
  }
}

String _$fileExchangeHash() => r'c033301fee2733a0a412879be7f7142c6728474e';

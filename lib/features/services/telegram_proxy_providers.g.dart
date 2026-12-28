// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'telegram_proxy_providers.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Watched only once asked: every check costs an SSH session.

@ProviderFor(telegramProxyCheck)
final telegramProxyCheckProvider = TelegramProxyCheckFamily._();

/// Watched only once asked: every check costs an SSH session.

final class TelegramProxyCheckProvider
    extends
        $FunctionalProvider<
          AsyncValue<TelegramProxyCheck>,
          TelegramProxyCheck,
          FutureOr<TelegramProxyCheck>
        >
    with
        $FutureModifier<TelegramProxyCheck>,
        $FutureProvider<TelegramProxyCheck> {
  /// Watched only once asked: every check costs an SSH session.
  TelegramProxyCheckProvider._({
    required TelegramProxyCheckFamily super.from,
    required (String, ServiceContainer) super.argument,
  }) : super(
         retry: null,
         name: r'telegramProxyCheckProvider',
         isAutoDispose: true,
         dependencies: null,
         $allTransitiveDependencies: null,
       );

  @override
  String debugGetCreateSourceHash() => _$telegramProxyCheckHash();

  @override
  String toString() {
    return r'telegramProxyCheckProvider'
        ''
        '$argument';
  }

  @$internal
  @override
  $FutureProviderElement<TelegramProxyCheck> $createElement(
    $ProviderPointer pointer,
  ) => $FutureProviderElement(pointer);

  @override
  FutureOr<TelegramProxyCheck> create(Ref ref) {
    final argument = this.argument as (String, ServiceContainer);
    return telegramProxyCheck(ref, argument.$1, argument.$2);
  }

  @override
  bool operator ==(Object other) {
    return other is TelegramProxyCheckProvider && other.argument == argument;
  }

  @override
  int get hashCode {
    return argument.hashCode;
  }
}

String _$telegramProxyCheckHash() =>
    r'e7775f50afee845b6fd0d3823a498ba7fb04e8b8';

/// Watched only once asked: every check costs an SSH session.

final class TelegramProxyCheckFamily extends $Family
    with
        $FunctionalFamilyOverride<
          FutureOr<TelegramProxyCheck>,
          (String, ServiceContainer)
        > {
  TelegramProxyCheckFamily._()
    : super(
        retry: null,
        name: r'telegramProxyCheckProvider',
        dependencies: null,
        $allTransitiveDependencies: null,
        isAutoDispose: true,
      );

  /// Watched only once asked: every check costs an SSH session.

  TelegramProxyCheckProvider call(String serverId, ServiceContainer service) =>
      TelegramProxyCheckProvider._(argument: (serverId, service), from: this);

  @override
  String toString() => r'telegramProxyCheckProvider';
}

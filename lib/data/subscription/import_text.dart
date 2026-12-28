import 'dart:isolate';

import 'package:meta/meta.dart';

import '../../core/errors.dart';
import '../../core/https_url.dart';
import '../../core/result.dart';
import '../../core/text/base64_text.dart';
import '../../domain/server/server.dart';
import '../../domain/server/subscription.dart';
import '../config/config_import.dart';
import 'incy_link.dart';
import 'subscription_body.dart';
import 'subscription_link.dart';

/// What a pasted or scanned text turned out to be.
sealed class TextImport {
  const TextImport();
}

@immutable
final class SubscriptionImport extends TextImport {
  const SubscriptionImport({
    required this.address,
    this.name,
    this.serverResolvers = const [],
  });

  final String address;
  final String? name;
  final List<String> serverResolvers;
}

@immutable
final class ConfigImport extends TextImport {
  const ConfigImport(this.config);

  final ImportedConfig config;
}

/// Several servers at once, with throwaway ids.
@immutable
final class ServersImport extends TextImport {
  const ServersImport({required this.servers, required this.skipped});

  final List<Server> servers;
  final List<SkippedNode> skipped;
}

/// An Amnezia subscription key: it signs in to the portal and is not a config.
@immutable
final class PremiumKeyImport extends TextImport {
  const PremiumKeyImport(this.key);

  final String key;
}

/// An `https` address, an `incy://` link or another client's link to a
/// subscription, one config, or several links.
Future<Result<TextImport>> readImportText(String text) async {
  if (unwrapSubscriptionLink(text) case (:final address, :final name)) {
    return Result.success(
      SubscriptionImport(
        address: address,
        name: name,
        serverResolvers: subscriptionResolversOf(text),
      ),
    );
  }
  if (!isIncyLink(text)) return _read(text);
  return switch (await readIncyLink(text)) {
    IncySubscription(:final address, :final name) => Result.success(
      SubscriptionImport(address: address, name: name),
    ),
    IncyImport(:final data) => _read(data, encoded: true),
    null => const Result.failure(ConfigFailure(ConfigFailureReason.malformed)),
  };
}

/// [encoded] data may be base64 of what it carries, a `.conf` included.
Future<Result<TextImport>> _read(String text, {bool encoded = false}) async {
  final trimmed = text.trim();
  if (!trimmed.contains('\n') && httpsUrl(trimmed) != null) {
    return Result.success(SubscriptionImport(address: trimmed));
  }
  Result<TextImport>? failed;
  for (final candidate in [text, if (encoded) ?base64Text(trimmed)]) {
    final read = await _readConfigsApart(candidate);
    if (read is Success<TextImport>) return read;
    failed ??= read;
  }
  return failed ??
      const Result.failure(ConfigFailure(ConfigFailureReason.malformed));
}

Future<Result<TextImport>> _readConfigsApart(String text) async =>
    text.length < parsedApartFrom
    ? _readConfigs(text)
    : Isolate.run(() => _readConfigs(text));

/// One config keeps the preview and its warning. Several go by the
/// subscription's reader, since the config reader would take the first alone.
Result<TextImport> _readConfigs(String text) {
  final parsed = parseSubscription(text);
  final servers = ServersImport(
    servers: [for (final server in parsed.servers) server.server],
    skipped: parsed.skipped,
  );
  if (parsed.servers.length > 1) return Result.success(servers);
  // The config reader would take a placeholder entry for the one server.
  if (parsed.meta.notice != null) {
    return parsed.servers.isEmpty
        ? Result.failure(emptySubscription(parsed))
        : Result.success(servers);
  }
  if (parsed.meta.refusal != null && parsed.servers.isEmpty) {
    return Result.failure(emptySubscription(parsed));
  }
  return switch (importConfigFromText(text)) {
    Success(:final value) => Result.success(ConfigImport(value)),
    Failure(
      failure: ConfigFailure(
        reason: ConfigFailureReason.subscriptionNotSupported,
      ),
    )
        when _isVpnLink(text) =>
      Result.success(PremiumKeyImport(text.trim())),
    Failure(:final failure) when parsed.servers.isEmpty => Result.failure(
      failure,
    ),
    Failure() => Result.success(servers),
  };
}

bool _isVpnLink(String text) => text.trim().toLowerCase().startsWith('vpn://');

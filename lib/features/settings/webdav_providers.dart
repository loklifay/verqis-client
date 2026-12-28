import 'dart:typed_data';

import 'package:riverpod_annotation/riverpod_annotation.dart';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../../core/result.dart';
import '../../data/backup/webdav_account.dart';
import '../../data/backup/webdav_client.dart';
import '../../data/platform/platform_providers.dart';
import '../../data/storage/storage_providers.dart';

part 'webdav_providers.g.dart';

const AppLogger _logger = AppLogger('webdav');

@Riverpod(keepAlive: true)
WebDavClient webDavClient(Ref ref) => HttpWebDavClient(
  localNetworkGranted: () async {
    try {
      return await ref.read(systemChannelProvider).localNetworkGranted();
    } on AppFailure catch (failure) {
      _logger.failure('The local network permission was not read', failure);
      return true;
    }
  },
);

/// A copy as it was downloaded, [writtenAt] null where the storage gave no date.
typedef StoredCopy = ({
  Uint8List bytes,
  WebDavAccount account,
  DateTime? writtenAt,
});

/// Null while none is connected.
@Riverpod(keepAlive: true)
class WebDavAccountController extends _$WebDavAccountController {
  @override
  Future<WebDavAccount?> build() async {
    final repository = await ref.watch(webDavAccountRepositoryProvider.future);
    switch (await repository.load()) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.failure('The stored WebDAV account is unreadable', failure);
        return null;
    }
  }

  /// Kept only once the storage has taken a folder from it.
  Future<Result<void>> connect(WebDavAccount account) async {
    final checked = await ref.read(webDavClientProvider).check(account);
    if (checked case Failure()) return checked;
    final repository = await ref.read(webDavAccountRepositoryProvider.future);
    final saved = await repository.save(account);
    if (saved case Success()) state = AsyncData(account);
    return saved;
  }

  Future<Result<void>> forget() async {
    final repository = await ref.read(webDavAccountRepositoryProvider.future);
    final forgotten = await repository.forget();
    if (forgotten case Success()) state = const AsyncData(null);
    return forgotten;
  }

  /// When the copy in the storage was written, where it is not the one this
  /// device last uploaded or restored. Null where there is nothing to ask
  /// about: no copy, a known one, or a storage that did not say.
  Future<DateTime?> unknownCopy() async {
    final account = await future;
    if (account == null) return null;
    final written = await _writtenAt(account);
    if (written == null) return null;
    final repository = await ref.read(webDavAccountRepositoryProvider.future);
    switch (await repository.knownCopy()) {
      case Success(:final value):
        return value != null && value.isAtSameMomentAs(written)
            ? null
            : written;
      case Failure(:final failure):
        _logger.failure('The known WebDAV copy is unreadable', failure);
        return written;
    }
  }

  /// A date the storage would not give afterwards leaves no copy known, so the
  /// next upload asks.
  Future<Result<void>> upload(Uint8List backup) async {
    final account = await future;
    if (account == null) return _notConnected;
    final uploaded = await ref
        .read(webDavClientProvider)
        .upload(account, backup);
    if (uploaded case Failure()) return uploaded;
    await _remember(account, await _writtenAt(account));
    return uploaded;
  }

  /// The date is asked first: a copy replaced in between is then not taken
  /// for the one downloaded.
  Future<Result<StoredCopy>> download() async {
    final account = await future;
    if (account == null) return _notConnected;
    final writtenAt = await _writtenAt(account);
    return switch (await ref.read(webDavClientProvider).download(account)) {
      Success(:final value) => Success((
        bytes: value,
        account: account,
        writtenAt: writtenAt,
      )),
      Failure(:final failure) => Result.failure(failure),
    };
  }

  /// [copy] was restored here, so replacing it loses nothing unseen.
  Future<void> restored(StoredCopy copy) async {
    if (copy.writtenAt case final DateTime writtenAt) {
      await _remember(copy.account, writtenAt);
    }
  }

  Future<DateTime?> _writtenAt(WebDavAccount account) async {
    switch (await ref.read(webDavClientProvider).lastUpload(account)) {
      case Success(:final value):
        return value;
      case Failure(:final failure):
        _logger.failure('The storage gave no date of its copy', failure);
        return null;
    }
  }

  Future<void> _remember(WebDavAccount account, DateTime? writtenAt) async {
    final repository = await ref.read(webDavAccountRepositoryProvider.future);
    if (await repository.rememberCopy(account, writtenAt) case Failure(
      :final failure,
    )) {
      _logger.failure('The WebDAV copy was not remembered', failure);
    }
  }

  /// Answered, not asserted: a provider outlives the screen.
  static const Result<Never> _notConnected = Result.failure(
    WebDavFailure(WebDavFailureReason.folderMissing),
  );
}

/// Asked each time the screen opens: another device may have uploaded since.
/// Null without storage. A failure is kept, or it would be retried unseen.
@riverpod
Future<Result<DateTime?>?> webDavLastUpload(Ref ref) async {
  final account = await ref.watch(webDavAccountControllerProvider.future);
  if (account == null) return null;
  return ref.read(webDavClientProvider).lastUpload(account);
}

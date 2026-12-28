import 'dart:async';
import 'dart:convert';

import '../../core/errors.dart';
import '../../core/logging/app_logger.dart';
import '../config/json_read.dart';
import 'service_protocol.dart';
import 'service_socket.dart';

const AppLogger _logger = AppLogger('service');

/// [newer] is a service past this window: an installer replaced both files
/// under a running window, whose own code is the old one.
enum ServiceStatus { unavailable, outdated, newer, ready }

typedef _ServiceSocketFactory = Future<ServiceSocket> Function();

typedef ServiceCall = Future<Map<String, Object?>> Function(
  String method, [
  Map<String, Object?>? params,
]);

/// Calls are answered in turn, so one without a deadline blocks every later
/// one. A start can need tens of seconds to create a wintun adapter.
const Duration _defaultStartDeadline = Duration(seconds: 60);
const Duration _defaultCallDeadline = Duration(seconds: 10);

/// JSON-RPC over two sockets, one for calls and one for pushed events: a pipe
/// handle allows a single outstanding operation.
final class ServiceClient {
  ServiceClient([
    this._openSocket = LineServiceSocket.connect,
    this._retryDelay = const Duration(seconds: 3),
    this._callDeadline = _defaultCallDeadline,
    this._startDeadline = _defaultStartDeadline,
  ]) {
    unawaited(probe());
  }

  final _ServiceSocketFactory _openSocket;
  final Duration _retryDelay;
  final Duration _callDeadline;
  final Duration _startDeadline;

  final StreamController<ServiceStatus> _statuses =
      StreamController<ServiceStatus>.broadcast();
  final StreamController<ServiceNotification> _notifications =
      StreamController<ServiceNotification>.broadcast();
  final StreamController<int> _callConnections =
      StreamController<int>.broadcast();

  ServiceSocket? _calls;
  ServiceSocket? _events;
  Timer? _retry;
  Duration? _nextRetry;
  Future<void> _queue = Future<void>.value();
  Future<void>? _connecting;
  int _lastId = 0;
  bool _closed = false;

  bool _statisticsWanted = false;

  /// What the open events connection brings. Null while the answer to a change
  /// is out and after it was lost, when the service may have made the change.
  bool? _statisticsSubscribed = false;

  /// The service's number for the open events connection, by which the call
  /// connection changes what it brings. Null from an older service, whose
  /// wish takes a fresh events connection.
  int? _subscription;

  /// One swap of the events connection at a time.
  Future<void> _swaps = Future<void>.value();

  /// A swap that failed comes back by itself: the window asks again only when
  /// its wish changes.
  Timer? _swapRetry;
  Duration? _nextSwapRetry;

  /// What the open events connection brings while a swap is on its way. A
  /// state in it is either older than the one the new connection starts with
  /// or comes on the new one too, so a swap that succeeds drops the states.
  List<ServiceNotification>? _held;

  /// The numbers of what a swap delivered from the connection it replaced: the
  /// service sends a broadcast to both once the new one has subscribed.
  Set<int> _deliveredBeforeSwap = <int>{};

  ServiceStatus _status = ServiceStatus.unavailable;

  int _callConnection = 0;

  /// Moves with every [_drop], so work begun on one pair of connections does
  /// not act on the pair that replaced it.
  int _pair = 0;

  String? _release;
  String? _platform;
  bool _answersDnsRecords = false;
  bool _matchesCategories = false;
  bool _asksNetworkResolver = false;
  bool _checksQuic = false;
  bool _triesKillSwitch = false;
  bool _answered = false;

  ServiceStatus get status => _status;

  /// Null until the service has answered.
  String? get release => _release;

  /// The release asset the service installs, null until it has answered and
  /// where it installs none.
  String? get platform => _platform;

  /// Whether the service answers the recorded names of a config itself. An
  /// older one drops them without a word.
  bool get answersDnsRecords => _answersDnsRecords;

  /// Whether the service matches `geosite` rules for the WireGuard family. An
  /// older one drops them without a word.
  bool get matchesCategories => _matchesCategories;

  /// Whether a resolver rule may name the network's own resolver. An older
  /// service drops such a rule without a word.
  bool get asksNetworkResolver => _asksNetworkResolver;

  /// Whether the service checks a resolver over DNS-over-QUIC. An older one
  /// answers as a session that cannot ask.
  bool get checksQuic => _checksQuic;

  /// Whether the service tries the strict kill switch and takes it back by
  /// itself, even after dying under it.
  bool get triesKillSwitch => _triesKillSwitch;

  /// Whether [release] and [platform] carry what the service said.
  bool get answered => _answered;

  /// Starts with the current status, so nothing published between reading
  /// [status] and subscribing is missed.
  Stream<ServiceStatus> get statuses => Stream<ServiceStatus>.multi((listener) {
    listener.add(_status);
    listener.addStream(_statuses.stream).whenComplete(listener.close);
  });

  Stream<ServiceNotification> get notifications => _notifications.stream;

  /// Moves with every call connection the client opens. What the service ties
  /// to a connection, such as the ports open to the local network, goes with
  /// it, though the status may stay ready.
  Stream<int> get callConnections => Stream<int>.multi((listener) {
    listener.add(_callConnection);
    listener.addStream(_callConnections.stream).whenComplete(listener.close);
  });

  Future<void> probe() async {
    try {
      await _connect();
    } on AppFailure {
      // The status already says so, a missing service is not an error.
    } catch (error, stackTrace) {
      _logger.warning('Could not reach the service', error, stackTrace);
    }
  }

  /// A call whose [overtaken] answers true by the time its turn comes is not
  /// sent, and answers empty.
  Future<Map<String, Object?>> call(
    String method, [
    Map<String, Object?>? params,
    bool Function()? overtaken,
  ]) async {
    await _connect();
    return _exchangeInTurn(method, params, overtaken);
  }

  /// On a connection of its own, so a slow answer does not hold up the shared
  /// queue. Past [deadline], or once [until] completes, the connection is
  /// dropped, which ends the call on the service too, and it answers empty.
  Future<Map<String, Object?>> callAside(
    String method,
    Map<String, Object?>? params, {
    required Duration deadline,
    Future<void>? until,
  }) => _aside(
    (call) => call(method, params),
    deadline: deadline,
    until: until?.then((_) => const <String, Object?>{}),
  );

  /// [calls] one after another on one connection of its own, for what the
  /// service keeps per connection, such as an upload in pieces.
  Future<T> callsAside<T>(
    Future<T> Function(ServiceCall call) calls, {
    required Duration deadline,
  }) => _aside(calls, deadline: deadline);

  /// [deadline] and [until] count from the call, so a connection that opens
  /// after either is closed unwritten.
  Future<T> _aside<T>(
    Future<T> Function(ServiceCall call) calls, {
    required Duration deadline,
    Future<T>? until,
  }) async {
    var over = false;
    ServiceSocket? socket;
    Future<T> run() async {
      await _connect();
      final opened = await _openSocket();
      if (over) {
        await opened.close();
        throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
      }
      socket = opened;
      await _checkProtocolOn(opened);
      var id = 0;
      return calls(
        (method, [params]) => _answerOn(opened, ++id, method, params),
      );
    }

    try {
      return await Future.any([run(), ?until]).timeout(
        deadline,
        onTimeout: () =>
            throw const TunnelFailure(TunnelFailureReason.serviceUnavailable),
      );
    } finally {
      over = true;
      await socket?.close();
    }
  }

  /// Told on the call connection, so the events one keeps what it still
  /// holds. An older service is told on a fresh events connection, as a pipe
  /// handle carries one operation at a time. The last word wins.
  Future<void> wantStatistics({required bool wanted}) {
    if (_statisticsWanted == wanted && _statisticsSubscribed == wanted) {
      return _swaps;
    }
    _statisticsWanted = wanted;
    return _swaps = _swaps.then((_) => _applyWish());
  }

  Future<void> _applyWish() =>
      _subscription == null ? _reopenEvents() : _changeStatistics();

  Future<void> _changeStatistics() async {
    final current = _events;
    final subscription = _subscription;
    final wanted = _statisticsWanted;
    if (current == null ||
        subscription == null ||
        _closed ||
        _statisticsSubscribed == wanted) {
      return;
    }
    _statisticsSubscribed = null;
    try {
      await _exchangeInTurn(
        ServiceProtocol.methodSubscriptionStatistics,
        <String, Object?>{'subscription': subscription, 'statistics': wanted},
      );
    } on Object catch (error) {
      _logger.debug('The service was not told about the samples: $error');
      _retrySwapLater();
      return;
    }
    // A reconnection meanwhile subscribed with the wish as it stood then.
    if (!identical(_events, current)) return;
    _statisticsSubscribed = wanted;
    _nextSwapRetry = null;
  }

  void _retrySwapLater() {
    if (_closed || _swapRetry != null) return;
    final (delay, next) = _backOff(_nextSwapRetry);
    _nextSwapRetry = next;
    _swapRetry = Timer(delay, () {
      _swapRetry = null;
      _swaps = _swaps.then((_) => _applyWish());
    });
  }

  /// The open connection keeps being read until the service has confirmed the
  /// new one, so a failed swap costs the samples. The service sends the current
  /// state before it confirms.
  Future<void> _reopenEvents() async {
    final current = _events;
    final wanted = _statisticsWanted;
    if (current == null || _closed || _statisticsSubscribed == wanted) return;
    final pair = _pair;
    final held = _held = <ServiceNotification>[];
    var swapped = false;
    try {
      ServiceSocket? events;
      final (List<ServiceNotification>, int?) subscribed;
      try {
        events = await _openChecked();
        if (_closed || !identical(_events, current)) {
          await events.close();
          return;
        }
        subscribed = await _subscribedOn(events, wanted: wanted);
      } on Object catch (error) {
        await events?.close();
        _logger.debug('The service was not told about the samples: $error');
        _retrySwapLater();
        return;
      }
      if (_closed || !identical(_events, current)) {
        await events.close();
        return;
      }
      final (early, subscription) = subscribed;
      _events = events;
      _statisticsSubscribed = wanted;
      _subscription = subscription;
      _nextSwapRetry = null;
      swapped = true;
      unawaited(current.close());
      held.removeWhere(
        (notification) => notification.method == ServiceProtocol.notifyState,
      );
      _deliveredBeforeSwap = {
        for (final notification in held) ?notification.seq,
      };
      for (final notification in [
        ...held,
        ...early.where((notification) => !_deliveredAlready(notification)),
      ]) {
        if (!_notifications.isClosed) _notifications.add(notification);
      }
      unawaited(_listen(events));
    } finally {
      if (identical(_held, held)) _held = null;
      // What a dropped connection brought is older than what the next one told.
      if (!swapped && pair == _pair) {
        for (final notification in held) {
          if (!_notifications.isClosed) _notifications.add(notification);
        }
      }
    }
  }

  bool _deliveredAlready(ServiceNotification notification) {
    final seq = notification.seq;
    return seq != null && _deliveredBeforeSwap.remove(seq);
  }

  /// Reads [events] up to the service's answer to the subscription, keeping
  /// what it pushed before that for once the swap is done.
  Future<(List<ServiceNotification>, int?)> _confirmedOn(
    ServiceSocket events,
  ) async {
    final early = <ServiceNotification>[];
    while (true) {
      final line = await events.read();
      if (line == null) {
        throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
      }
      switch (decodeServiceMessage(line)) {
        case ServiceResponse(id: 0, :final error, :final result):
          if (error != null) throw error.failure;
          return (early, subscriptionOf(result ?? const <String, Object?>{}));
        case final ServiceNotification notification:
          early.add(notification);
        case _:
          _logger.debug('An answer to nothing arrived on the events socket');
      }
    }
  }

  Future<(List<ServiceNotification>, int?)> _subscribedOn(
    ServiceSocket events, {
    required bool wanted,
  }) =>
      () async {
        await _subscribeOn(events, wanted: wanted);
        return _confirmedOn(events);
      }().timeout(
        _callDeadline,
        onTimeout: () =>
            throw const TunnelFailure(TunnelFailureReason.serviceUnavailable),
      );

  Future<void> _subscribeOn(ServiceSocket events, {required bool wanted}) =>
      events.write(
        encodeServiceRequest(
          0,
          ServiceProtocol.methodSubscribe,
          <String, Object?>{'statistics': wanted},
        ),
      );

  Future<void> dispose() async {
    _closed = true;
    _retry?.cancel();
    _swapRetry?.cancel();
    await _drop();
    await _statuses.close();
    await _notifications.close();
    await _callConnections.close();
  }

  Future<void> _connect() {
    if (_status == ServiceStatus.ready) return Future<void>.value();
    return _connecting ??= _openBoth().whenComplete(() => _connecting = null);
  }

  Future<void> _openBoth() async {
    try {
      final (calls, version) = await _openVersioned();
      if (_closed) await calls.close();
      _stopIfDisposed();
      _calls = calls;
      _openedCalls();
      _release = readString(version, 'service');
      _platform = readString(version, 'platform');
      _answersDnsRecords = readBool(version, 'dnsRecords') ?? false;
      _matchesCategories = readBool(version, 'categories') ?? false;
      _asksNetworkResolver = readBool(version, 'networkResolver') ?? false;
      _checksQuic = readBool(version, 'quicCheck') ?? false;
      _triesKillSwitch = readBool(version, 'killSwitchTrial') ?? false;
      _answered = true;

      final events = await _openChecked();
      final wanted = _statisticsWanted;
      final (List<ServiceNotification>, int?) subscribed;
      try {
        _stopIfDisposed();
        subscribed = await _subscribedOn(events, wanted: wanted);
        _stopIfDisposed();
      } on Object {
        await events.close();
        rethrow;
      }
      final (early, subscription) = subscribed;
      _events = events;
      _statisticsSubscribed = wanted;
      _subscription = subscription;
      _deliveredBeforeSwap = <int>{};
      for (final notification in early) {
        if (!_notifications.isClosed) _notifications.add(notification);
      }
      unawaited(_listen(events));

      _retry?.cancel();
      _retry = null;
      _nextRetry = null;
      _publish(ServiceStatus.ready);
      if (_statisticsWanted != wanted) {
        _swaps = _swaps.then((_) => _applyWish());
      }
    } catch (_) {
      await _drop(switch (_status) {
        ServiceStatus.outdated || ServiceStatus.newer => _status,
        _ => ServiceStatus.unavailable,
      });
      rethrow;
    }
  }

  Future<void> _refuseAnotherProtocol(Map<String, Object?> version) async {
    final protocol = version['protocol'];
    if (protocol == ServiceProtocol.version) return;
    final mismatch = protocol is int && protocol > ServiceProtocol.version
        ? ServiceStatus.newer
        : ServiceStatus.outdated;
    // Warn once: the probe repeats every few seconds and would flood it.
    final message = 'The service speaks protocol $protocol';
    if (_status == mismatch) {
      _logger.debug(message);
    } else {
      _logger.warning(message);
    }
    await _drop(mismatch);
    throw TunnelFailure(
      mismatch == ServiceStatus.newer
          ? TunnelFailureReason.applicationOutdated
          : TunnelFailureReason.serviceOutdated,
    );
  }

  /// Asked its protocol before anything else: an installer may have replaced
  /// the service since the connection that was asked last.
  Future<ServiceSocket> _openChecked() async => (await _openVersioned()).$1;

  Future<(ServiceSocket, Map<String, Object?>)> _openVersioned() async {
    final socket = await _openSocket();
    try {
      _stopIfDisposed();
      return (socket, await _checkProtocolOn(socket));
    } on Object {
      await socket.close();
      rethrow;
    }
  }

  Future<Map<String, Object?>> _checkProtocolOn(ServiceSocket socket) async {
    final version =
        await _answerOn(
          socket,
          ++_lastId,
          ServiceProtocol.methodVersion,
          null,
        ).timeout(
          _callDeadline,
          onTimeout: () =>
              throw const TunnelFailure(TunnelFailureReason.serviceUnavailable),
        );
    await _refuseAnotherProtocol(version);
    return version;
  }

  /// A socket opened after [dispose] would never be closed.
  void _stopIfDisposed() {
    if (!_closed) return;
    throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
  }

  /// A replaced socket still delivers what was already written into it.
  Future<void> _listen(ServiceSocket socket) async {
    while (identical(socket, _events)) {
      final line = await socket.read();
      if (!identical(socket, _events)) return;
      if (line == null) {
        await _drop();
        return;
      }
      final message = decodeServiceMessage(line);
      if (message is! ServiceNotification || _deliveredAlready(message)) {
        continue;
      }
      final held = _held;
      if (held != null) {
        held.add(message);
      } else if (!_notifications.isClosed) {
        _notifications.add(message);
      }
    }
  }

  /// The deadline is here, not on [call], so a stuck read is dropped and the
  /// queue moves on. Only the call socket goes: the events socket still says
  /// whether the service is there.
  Future<Map<String, Object?>> _exchange(
    String method,
    Map<String, Object?>? params,
  ) {
    final socket = _calls;
    if (socket == null) {
      throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
    }
    // The end of a socket replaced after a deadline is not this connection's.
    return _answerOn(
      socket,
      ++_lastId,
      method,
      params,
      onUnwritable: () => _replaceCalls(socket),
      onEnd: () => identical(socket, _calls) ? _drop() : Future<void>.value(),
    ).timeout(
      method == ServiceProtocol.methodStart ? _startDeadline : _callDeadline,
      onTimeout: () async {
        _logger.warning('The service did not answer $method');
        await _replaceCalls(socket);
        throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
      },
    );
  }

  /// A stuck answer would arrive on the next call, and a socket that took no
  /// write takes none later, so either is replaced rather than used on. The
  /// call itself is not repeated: the service may have acted on part of it.
  Future<void> _replaceCalls(ServiceSocket broken) async {
    final current = identical(_calls, broken);
    if (current) _calls = null;
    await broken.close();
    if (!current || _closed || _status != ServiceStatus.ready) return;
    final pair = _pair;
    try {
      final opened = await _openChecked();
      // A reconnection may have opened its own meanwhile, or the client closed.
      if (_closed || pair != _pair || _calls != null) {
        await opened.close();
        return;
      }
      _calls = opened;
      _openedCalls();
    } on Object {
      if (pair == _pair) await _drop();
    }
  }

  Future<Map<String, Object?>> _answerOn(
    ServiceSocket socket,
    int id,
    String method,
    Map<String, Object?>? params, {
    Future<void> Function()? onUnwritable,
    Future<void> Function()? onEnd,
  }) async {
    final request = encodeServiceRequest(id, method, params);
    if (utf8.encode(request).length >= ServiceProtocol.maxMessageBytes) {
      _logger.warning('$method is longer than the service reads; not sent');
      throw const TunnelFailure(TunnelFailureReason.requestTooLarge);
    }
    try {
      await socket.write(request);
    } on TunnelFailure {
      await onUnwritable?.call();
      rethrow;
    }

    while (true) {
      final line = await socket.read();
      if (line == null) {
        await onEnd?.call();
        throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
      }
      switch (decodeServiceMessage(line)) {
        case ServiceResponse(id: final answered, :final error, :final result)
            when answered == id:
          if (error != null) throw error.failure;
          return result ?? const <String, Object?>{};
        case final ServiceNotification notification:
          if (!_notifications.isClosed) _notifications.add(notification);
        case _:
          _logger.debug('An answer to nothing arrived on the call socket');
      }
    }
  }

  /// Refused where its turn comes on another pair of connections: the service
  /// behind that one may have been replaced since the call was made.
  Future<Map<String, Object?>> _exchangeInTurn(
    String method,
    Map<String, Object?>? params, [
    bool Function()? overtaken,
  ]) {
    final pair = _pair;
    return _enqueue(() async {
      if (overtaken?.call() ?? false) return const <String, Object?>{};
      if (pair != _pair) {
        throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
      }
      return _exchange(method, params);
    });
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  Future<void> _drop([ServiceStatus status = ServiceStatus.unavailable]) async {
    final closing = <ServiceSocket>[?_calls, ?_events];
    _pair++;
    _calls = null;
    _events = null;
    _subscription = null;
    _held = null;
    for (final socket in closing) {
      await socket.close();
    }
    _publish(status);
    if (!_closed && _retry == null) _scheduleRetry();
  }

  void _scheduleRetry() {
    final (delay, next) = _backOff(_nextRetry);
    _nextRetry = next;
    _retry = Timer(delay, () {
      _retry = null;
      unawaited(probe());
    });
  }

  /// The delay to wait now and the one after it, doubling up to ten times the
  /// first: each probe spawns an isolate.
  (Duration, Duration) _backOff(Duration? next) {
    final delay = next ?? _retryDelay;
    final doubled = delay * 2;
    final ceiling = _retryDelay * 10;
    return (delay, doubled > ceiling ? ceiling : doubled);
  }

  void _openedCalls() {
    _callConnection++;
    if (!_callConnections.isClosed) _callConnections.add(_callConnection);
  }

  void _publish(ServiceStatus status) {
    if (_status == status) return;
    _status = status;
    if (!_statuses.isClosed) _statuses.add(status);
  }
}

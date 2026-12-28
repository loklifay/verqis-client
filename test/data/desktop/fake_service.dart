import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';

import 'package:verqis_client/core/digest.dart';
import 'package:verqis_client/core/errors.dart';
import 'package:verqis_client/data/desktop/service_protocol.dart';
import 'package:verqis_client/data/desktop/service_socket.dart';

/// A service that answers over sockets the way the real one does over a pipe.
final class FakeService {
  FakeService({
    this.protocol = ServiceProtocol.version,
    this.serviceVersion = '20261206-120000',
    this.platform = 'windows-x64',
    this.dnsRecords = true,
    this.categories = true,
    this.networkResolver = true,
    this.quicCheck = true,
    this.killSwitchTrial = true,
    this.changesStatistics = true,
  });

  final int protocol;
  final String serviceVersion;

  /// False is a service from before `subscription.statistics`: it answers a
  /// subscription without its number.
  final bool changesStatistics;

  /// The release asset the service installs, null is one that installs none.
  final String? platform;

  /// False is a service from before the names a config answers itself.
  final bool dnsRecords;
  final bool categories;
  final bool networkResolver;

  /// False is a service with no DNS-over-QUIC in its check of a resolver.
  final bool quicCheck;

  /// False is a service with nobody to start it again after it dies.
  final bool killSwitchTrial;

  final List<FakeServiceSocket> sockets = <FakeServiceSocket>[];

  /// Every request the service received, in order, decoded.
  final List<Map<String, Object?>> requests = <Map<String, Object?>>[];

  /// Set to make the next call, other than the question of its protocol each
  /// connection opens with, answer with this error instead of a result.
  ServiceError? nextError;

  /// Takes the request and says nothing back, like an open pipe to a stuck service.
  bool silent = false;

  /// Methods taken and never answered, as a call still running on the service.
  final Set<String> unanswered = <String>{};

  /// The next socket refuses writes: a pipe gone before the subscription came.
  bool refuseNextWrite = false;

  /// The next subscription is taken and its socket ends before the answer.
  bool endNextSubscription = false;

  /// The next subscription is answered with an error.
  bool refuseNextSubscription = false;

  bool running = true;

  int _numbers = 0;
  int _subscriptions = 0;

  /// Whether the last subscription asked for the statistics samples.
  bool wantsStatistics = false;

  /// The state the service reports to whoever asks or subscribes.
  Map<String, Object?> state = <String, Object?>{
    'state': 'disconnected',
    'connectedForMillis': 0,
  };

  /// What `splittunnel.status` answers, by default a clean machine.
  Map<String, Object?> splitTunnel = <String, Object?>{
    'installed': false,
    'active': false,
  };

  /// What `splittunnel.programs` answers, empty is a service that read nothing.
  Map<String, Object?> programs = <String, Object?>{'programs': <Object?>[]};

  /// What `traffic.apps` answers: counting just started.
  Map<String, Object?> appTraffic = <String, Object?>{
    'sinceMillis': 0,
    'programs': <Object?>[],
  };

  /// What `telegram.relay.status` answers, a fresh service holds no port.
  Map<String, Object?> telegramRelay = <String, Object?>{'state': 'off'};

  /// What `proxy.guest.admit` and `proxy.guest.revoke` answer: no port that
  /// takes guests.
  Map<String, Object?> proxyGuest = <String, Object?>{'taken': false};

  /// What `proxy.addresses` answers: a machine on no network.
  Map<String, Object?> proxyAddresses = <String, Object?>{
    'addresses': <Object?>[],
  };

  /// What `telegram.check` answers.
  Map<String, Object?> telegramCheck = <String, Object?>{
    'datacenters': <Object?>[],
  };

  /// What `log` answers: the tail of the journal, already redacted.
  List<String> log = <String>[];

  /// What `geo.status` answers, empty until somebody downloads the tables.
  Map<String, Object?> geoTables = <String, Object?>{};

  /// The bytes each `geo.upload.chunk` brought, by upload, in order.
  final Map<int, BytesBuilder> uploads = <int, BytesBuilder>{};

  /// What `geo.extra.status` answers, empty is a service holding none.
  Map<String, Object?> extraTables = <String, Object?>{};

  /// What `geo.extra.install` answers instead of the digest of what it took.
  String? extraDigest;

  /// The rule lists the service keeps, null is a service from before them,
  /// which knows none of their methods.
  Set<String>? ruleLists = <String>{};

  /// What an install named by [field] was handed, put together.
  Uint8List uploaded(Map<String, Object?> params, String field) =>
      uploads[params[field]! as int]!.toBytes();

  /// What `xray.validate` answers: nothing refused.
  Map<String, Object?> validation = <String, Object?>{};

  /// What `dpi.status` answers, by default a machine without zapret2.
  Map<String, Object?> dpiEngine = <String, Object?>{
    'component': 'absent',
    'version': '1.0.5.2',
  };

  /// What `server.resolve` answers.
  Map<String, Object?> serverAddresses = <String, Object?>{
    'addresses': <Object?>['203.0.113.7'],
  };

  /// What `server.reach` answers: nothing opens and nothing was greeted.
  Map<String, Object?> serverReach = const <String, Object?>{};

  /// What `xray.probe` answers: nobody behind the entrance.
  Map<String, Object?> xrayProbe = <String, Object?>{
    'answers': <Object?>[
      <String, Object?>{'answered': false},
    ],
  };

  /// What `tunnel.reconfigure` answers: a session that took nothing.
  Map<String, Object?> reconfigure = <String, Object?>{'applied': false};

  /// What `network.servers` answers: a session that took them.
  Map<String, Object?> networkServers = <String, Object?>{'taken': true};

  /// What `resolver.probe` answers: a session that cannot ask.
  Map<String, Object?> resolverProbe = <String, Object?>{};
  Map<String, Object?> resolverCheck = <String, Object?>{};

  /// What `route.explain` answers: an engine that named no verdict.
  Map<String, Object?> routeExplanation = <String, Object?>{};

  /// What `port.holder` answers: nobody listens.
  Map<String, Object?> portHolder = <String, Object?>{};

  /// What `resolver.compare` answers: a session that cannot ask.
  Map<String, Object?> resolverComparison = <String, Object?>{};

  /// What `dpi.probe` answers: the router's shape, by index.
  Map<String, Object?> dpiProbe = <String, Object?>{'results': <Object?>[]};

  /// What `dpi.probe.quic` answers.
  Map<String, Object?> dpiProbeQuic = <String, Object?>{'ok': true};

  Future<ServiceSocket> connect() async {
    if (!running) {
      throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
    }
    final socket = FakeServiceSocket(_onRequest, refusing: refuseNextWrite);
    refuseNextWrite = false;
    sockets.add(socket);
    return socket;
  }

  final StreamController<void> _heard = StreamController<void>.broadcast(
    sync: true,
  );

  /// Completes once [method] has arrived and a socket has subscribed: a
  /// notification sent before both reaches nobody.
  Future<void> heard(String method) async {
    bool both() =>
        requests.any((request) => request['method'] == method) &&
        sockets.any((socket) => socket.subscribed);
    if (both()) return;
    await _heard.stream.firstWhere((_) => both());
  }

  final List<(FakeServiceSocket, Object?)> _held =
      <(FakeServiceSocket, Object?)>[];

  /// Answers what [unanswered] held, as the service finishing those calls.
  void release() {
    unanswered.clear();
    for (final (socket, id) in _held) {
      socket.push(
        jsonEncode(<String, Object?>{
          'jsonrpc': '2.0',
          'id': id,
          'result': <String, Object?>{},
        }),
      );
    }
    _held.clear();
  }

  /// Pushes a notification to every socket that subscribed, under one number,
  /// as the service does.
  void notify(String method, Map<String, Object?> params) {
    final line = jsonEncode(<String, Object?>{
      'jsonrpc': '2.0',
      'method': method,
      'params': params,
      'seq': ++_numbers,
    });
    for (final socket in sockets.where((socket) => socket.subscribed)) {
      socket.push(line);
    }
  }

  /// The service goes away: every socket reads its end of stream.
  void die() {
    running = false;
    for (final socket in sockets) {
      socket.die();
    }
  }

  void _onRequest(FakeServiceSocket socket, String line) {
    final request = jsonDecode(line) as Map<String, Object?>;
    requests.add(request);

    final method = request['method'];
    final params = request['params'];
    if (method == ServiceProtocol.methodGeoUploadChunk &&
        params is Map<String, Object?>) {
      uploads[params['upload']! as int]!.add(
        base64Decode(params['data']! as String),
      );
    }
    if (method == ServiceProtocol.methodSubscribe) {
      socket.subscribed = true;
      socket.subscription ??= ++_subscriptions;
      final wanted = params is Map<String, Object?>
          ? params['statistics']
          : null;
      // Absent is «send them», which is what the service does with it.
      wantsStatistics = wanted is bool ? wanted : true;
    }
    _heard.add(null);
    if (method == ServiceProtocol.methodSubscribe && endNextSubscription) {
      endNextSubscription = false;
      socket.die();
      return;
    }

    if (silent) return;
    if (unanswered.contains(method)) {
      _held.add((socket, request['id']));
      return;
    }

    // The service sends the state from inside the handler, before its answer.
    if (method == ServiceProtocol.methodSubscribe) {
      socket.push(
        jsonEncode(<String, Object?>{
          'jsonrpc': '2.0',
          'method': ServiceProtocol.notifyState,
          'params': state,
          'seq': ++_numbers,
        }),
      );
    }

    if (method == ServiceProtocol.methodSubscribe && refuseNextSubscription) {
      refuseNextSubscription = false;
      nextError ??= const ServiceError(-32603, 'subscription refused');
    }
    if (method == ServiceProtocol.methodSubscriptionStatistics) {
      nextError ??= _changeStatistics(params);
    }
    if (method is String && method.startsWith('rules.lists.')) {
      nextError ??= _keepRuleLists(method, params);
    }
    final error = nextError;
    if (error != null && method != ServiceProtocol.methodVersion) {
      nextError = null;
      socket.push(
        jsonEncode(<String, Object?>{
          'jsonrpc': '2.0',
          'id': request['id'],
          'error': <String, Object?>{
            'code': error.code,
            'message': error.reason,
            'data': <String, Object?>{'reason': error.reason},
          },
        }),
      );
      return;
    }

    socket.push(
      jsonEncode(<String, Object?>{
        'jsonrpc': '2.0',
        'id': request['id'],
        'result': switch (method) {
          ServiceProtocol.methodSubscribe when changesStatistics =>
            <String, Object?>{'subscription': socket.subscription},
          ServiceProtocol.methodVersion => <String, Object?>{
            'protocol': protocol,
            'service': serviceVersion,
            'platform': ?platform,
            if (dnsRecords) 'dnsRecords': true,
            if (categories) 'categories': true,
            if (networkResolver) 'networkResolver': true,
            if (quicCheck) 'quicCheck': true,
            if (killSwitchTrial) 'killSwitchTrial': true,
          },
          ServiceProtocol.methodStatus => state,
          ServiceProtocol.methodSplitTunnelStatus => splitTunnel,
          ServiceProtocol.methodSplitTunnelPrograms => programs,
          ServiceProtocol.methodAppTraffic => appTraffic,
          ServiceProtocol.methodLog => <String, Object?>{'lines': log},
          ServiceProtocol.methodGeoStatus => geoTables,
          ServiceProtocol.methodGeoUploadBegin => <String, Object?>{
            'upload': (uploads..[uploads.length + 1] = BytesBuilder()).length,
          },
          ServiceProtocol.methodGeoExtraStatus => extraTables,
          ServiceProtocol.methodGeoExtraInstall => <String, Object?>{
            'digest':
                extraDigest ??
                sha256Hex(uploaded(params! as Map<String, Object?>, 'upload')),
          },
          ServiceProtocol.methodRuleListsStatus => <String, Object?>{
            'digests': [...?ruleLists],
          },
          ServiceProtocol.methodRuleListsInstall => <String, Object?>{
            'digest': sha256Hex(
              uploaded(params! as Map<String, Object?>, 'upload'),
            ),
          },
          ServiceProtocol.methodValidateXray => validation,
          ServiceProtocol.methodProbeXray => xrayProbe,
          ServiceProtocol.methodResolveServer => serverAddresses,
          ServiceProtocol.methodReachServer => serverReach,
          ServiceProtocol.methodProbeResolver => resolverProbe,
          ServiceProtocol.methodCheckResolver => resolverCheck,
          ServiceProtocol.methodExplainRoute => routeExplanation,
          ServiceProtocol.methodPortHolder => portHolder,
          ServiceProtocol.methodCompareResolvers => resolverComparison,
          ServiceProtocol.methodReconfigure => reconfigure,
          ServiceProtocol.methodSetNetworkServers => networkServers,
          ServiceProtocol.methodDpiStatus => dpiEngine,
          ServiceProtocol.methodDpiProbe => dpiProbe,
          ServiceProtocol.methodDpiProbeQuic => dpiProbeQuic,
          ServiceProtocol.methodTelegramRelay ||
          ServiceProtocol.methodTelegramRelayStatus => telegramRelay,
          ServiceProtocol.methodTelegramCheck => telegramCheck,
          ServiceProtocol.methodProxyAddresses => proxyAddresses,
          ServiceProtocol.methodProxyGuestAdmit ||
          ServiceProtocol.methodProxyGuestRevoke => proxyGuest,
          _ => <String, Object?>{},
        },
      }),
    );
  }

  ServiceError? _keepRuleLists(String method, Object? params) {
    final kept = ruleLists;
    if (kept == null) return const ServiceError(-32601, 'unknown method');
    if (params is! Map<String, Object?>) return null;
    if (method == ServiceProtocol.methodRuleListsInstall) {
      kept.add(sha256Hex(uploaded(params, 'upload')));
    }
    if (params['digests'] case final List<Object?> digests
        when method == ServiceProtocol.methodRuleListsRetain) {
      kept.retainAll(digests);
    }
    return null;
  }

  ServiceError? _changeStatistics(Object? params) {
    if (!changesStatistics) return const ServiceError(-32601, 'unknown method');
    if (params is! Map<String, Object?>) {
      return const ServiceError(-32602, 'invalid params');
    }
    final subscribed = sockets.where(
      (socket) =>
          !socket.closed && socket.subscription == params['subscription'],
    );
    final wanted = params['statistics'];
    if (subscribed.isEmpty || wanted is! bool) {
      return const ServiceError(-32602, 'invalid params');
    }
    wantsStatistics = wanted;
    return null;
  }
}

final class FakeServiceSocket implements ServiceSocket {
  FakeServiceSocket(this._onRequest, {this.refusing = false});

  final void Function(FakeServiceSocket socket, String line) _onRequest;

  /// Every write fails: the pipe's far end went between connect and write.
  final bool refusing;

  final Queue<String> _incoming = Queue<String>();
  final List<String> written = <String>[];

  Completer<void>? _waiting;
  bool _closed = false;

  bool subscribed = false;

  /// The service's number for this subscription.
  int? subscription;

  /// What arrives waits unread, as a pipe its reader has not come back to.
  bool _holding = false;

  bool get closed => _closed;

  void holdReads() => _holding = true;

  void releaseReads() {
    _holding = false;
    _wake();
  }

  void push(String line) {
    _incoming.add(line);
    _wake();
  }

  void die() {
    _closed = true;
    _wake();
  }

  /// Refuses a write while a read is in flight, as a pipe handle does.
  @override
  Future<void> write(String line) async {
    if (refusing || _closed || _waiting != null) {
      throw const TunnelFailure(TunnelFailureReason.serviceUnavailable);
    }
    written.add(line);
    _onRequest(this, line);
  }

  @override
  Future<String?> read() async {
    while (_incoming.isEmpty || _holding) {
      if (_closed) return null;
      final waiting = Completer<void>();
      _waiting = waiting;
      await waiting.future;
    }
    return _incoming.removeFirst();
  }

  @override
  Future<void> close() async => die();

  void _wake() {
    final waiting = _waiting;
    _waiting = null;
    if (waiting != null && !waiting.isCompleted) waiting.complete();
  }
}

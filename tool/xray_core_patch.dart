// The patched copy of xray-core both engines are built from, made at build
// time from the pin (MPL-2.0 allows it).

import 'dart:io';

import 'patched_copy.dart';
import 'script_support.dart';
import 'xray_registry.dart';

const String xrayCoreModule = 'github.com/xtls/xray-core';

/// `tool/linux/natives.sh` repeats it.
const String xrayBuildTags = 'grpcnotrace';

const List<String> _removedPaths = <String>[
  'main/commands',
  'main/distro',
  'main/main.go',
  'main/run.go',
  'main/version.go',
];

/// Part of the cached copy's marker, bumped when the output changes.
const int _patchRevision = 4;

/// `sagernet/sing*` is GPL-3.0 with no linking exception.
const String _forbidden = 'github.com/sagernet/';

/// [version] is applied before the copy is made, [modFile] stands in for
/// `go.mod`.
Future<String> prepareXrayCore({
  required String go,
  required Directory module,
  required String version,
  required String workRoot,
  Map<String, String>? environment,
  String? modFile,
}) async {
  final List<String> modArguments = <String>[
    if (modFile != null) '-modfile=$modFile',
  ];

  // A `replace` left by an earlier run hides the pin from `go list`.
  await runGo(
    go,
    <String>[
      'mod',
      'edit',
      ...modArguments,
      '-dropreplace=$xrayCoreModule',
      '-require=$xrayCoreModule@$version',
    ],
    module,
    environment,
  );

  await runGo(
    go,
    <String>['mod', 'download', ...modArguments, xrayCoreModule],
    module,
    environment,
  );

  final String upstream = await moduleDirectory(
    go,
    module,
    xrayCoreModule,
    environment,
    modArguments: modArguments,
  );

  final Directory copy = Directory('$workRoot/xray-core-$version');
  final File marker = File('${copy.path}/.patched-from');
  final String provenance = '$xrayCoreModule@$version patch $_patchRevision';

  if (marker.existsSync() && marker.readAsStringSync() == provenance) {
    stdout.writeln('Reusing the patched core in ${copy.path}');
  } else {
    if (copy.existsSync()) copy.deleteSync(recursive: true);
    stdout.writeln('Copying $xrayCoreModule $version out of the module cache');
    copyTree(Directory(upstream), copy);
    _patch(copy);
    _assertClean(copy);
    marker.writeAsStringSync(provenance);
  }

  final String path = copy.absolute.path;
  await runGo(
    go,
    <String>['mod', 'edit', ...modArguments, '-replace=$xrayCoreModule=$path'],
    module,
    environment,
  );
  return path;
}

void _patch(Directory core) {
  _removeTests(core);
  for (final String path in _removedPaths) {
    final Directory directory = Directory('${core.path}/$path');
    final File file = File('${core.path}/$path');
    if (directory.existsSync()) {
      directory.deleteSync(recursive: true);
    } else if (file.existsSync()) {
      file.deleteSync();
    } else {
      fail('$path is not in this version of xray-core.');
    }
  }

  _trimConfigParser(core);
  _trimComponents(core);
  _readLocalConfigs(core);
  _unwrapCombined(core);
  _gatherFirstRecord(core);
  _recordKeyShare(core);
  _gateTunFlows(core);
  _routeTunDatagrams(core);
  _dropWireguardProxy(core);
  _retireOutbounds(core);
  _shareNames(core);
  _askSessionResolvers(core);
  _shapeDialledFlows(core);
  _padQuicQueries(core);
  _narrowConnectedRule(core);
  _unwrapBlockedECH(core);
  _askWhoseFlow(core);
  _dropLua(core);
  _gofmt(core, <String>['infra/conf/xray.go']);
}

/// Every name asked over UDP would open a connection of its own to the server.
/// Only names share one: together with other datagrams, calls stall under loss.
void _shareNames(Directory core) {
  const String path = 'proxy/vless/outbound';
  final File handler = File('${core.path}/$path/outbound.go');
  if (!handler.existsSync()) {
    fail('$path/outbound.go is not in this version of xray-core.');
  }
  String source = handler.readAsStringSync();
  for (final MapEntry<String, String>(key: String needle, value: String patched)
      in _namesEdits.entries) {
    source = _replace(source, needle, patched);
  }
  handler.writeAsStringSync(source);
  File('tool/xray_names/names.go').copySync('${core.path}/$path/names.go');
  _gofmt(core, <String>['$path/outbound.go', '$path/names.go']);
}

const Map<String, String> _namesEdits = <String, String>{
  '\tmultiplex     *multiplex.Client\n':
      '\tmultiplex     *multiplex.Client\n\tnames         *namesMux\n',
  '\tif config.Multiplex != nil {\n'
          '\t\tnetwork := ""\n'
          '\t\tif streamSettings != nil {\n'
          '\t\t\tnetwork = streamSettings.ProtocolName\n'
          '\t\t}\n':
      '\tnetwork := ""\n'
      '\tif streamSettings != nil {\n'
      '\t\tnetwork = streamSettings.ProtocolName\n'
      '\t}\n'
      '\tif config.Multiplex == nil {\n'
      '\t\thandler.names = newNamesMux(handler.ctx, network,\n'
      '\t\t\tfunc(ctx context.Context) (context.Context, *buf.Link, error) {\n'
      '\t\t\t\treturn handler.process(ctx, nil, protocol.RequestCommandMux)\n'
      '\t\t\t})\n'
      '\t} else {\n',
  '\tif handled, err := h.multiplex.Dispatch(ctx, link); handled {\n':
      '\tif h.names.takes(ctx) {\n'
      '\t\treturn h.names.dispatch(ctx, link)\n'
      '\t}\n'
      '\tif handled, err := h.multiplex.Dispatch(ctx, link); handled {\n',
  '\trequestAddons := &encoding.Addons{\n'
          '\t\tFlow: account.Flow,\n'
          '\t}\n':
      '\trequestAddons := &encoding.Addons{\n'
      '\t\tFlow: account.Flow,\n'
      '\t}\n'
      '\tbootstrap := namesBootstrap(ctx)\n'
      '\tif bootstrap != nil {\n'
      '\t\trequestAddons.Flow = ""\n'
      '\t}\n',
  '\ttimer = signal.CancelAfterInactivity(ctx, cancel, '
          'sessionPolicy.Timeouts.ConnectionIdle)\n':
      '\tidle := sessionPolicy.Timeouts.ConnectionIdle\n'
      '\tif !native && isNames(target) {\n'
      '\t\tidle = min(idle, namesIdle)\n'
      '\t}\n'
      '\ttimer = signal.CancelAfterInactivity(ctx, cancel, idle)\n',
  '\t\tbufferWriter.SetFlushNext()\n':
      '\t\tbufferWriter.SetFlushNext()\n'
      '\t\tif bootstrap != nil {\n'
      '\t\t\tif err := serverWriter.WriteMultiBuffer(bootstrap); err != nil {\n'
      '\t\t\t\treturn nil, nil, err\n'
      '\t\t\t}\n'
      '\t\t}\n',
};

/// The core asks the next resolver after an empty answer or a missing name too,
/// which shows a second resolver the names only the first one is to hear. And it
/// waits a silent one out on every name.
void _askSessionResolvers(Directory core) {
  const String path = 'app/dns';
  final File resolvers = File('${core.path}/$path/dns.go');
  if (!resolvers.existsSync()) {
    fail('$path/dns.go is not in this version of xray-core.');
  }
  String source = _replace(
    resolvers.readAsStringSync(),
    '\tscript                 *scriptEngine\n}\n',
    '\tscript                 *scriptEngine\n'
        '\tsession                failover.Order[*Client]\n}\n',
  );
  source = _replace(
    source,
    '\tdns "github.com/xtls/xray-core/app/dns/types"\n',
    '\t"github.com/xtls/xray-core/app/dns/failover"\n'
        '\tdns "github.com/xtls/xray-core/app/dns/types"\n',
  );
  source = _replace(
    source,
    '\tvar errs []error\n'
        '\tfor _, client := range s.sortClients(domain) {\n'
        '\t\tif err := ctx.Err(); err != nil {\n'
        '\t\t\treturn nil, 0, err\n'
        '\t\t}\n',
    '\tvar errs []error\n'
        '\tclients := s.sortClients(domain)\n'
        '\tfor index, client := range clients {\n'
        '\t\tif err := ctx.Err(); err != nil {\n'
        '\t\t\treturn nil, 0, err\n'
        '\t\t}\n'
        '\t\tif isSessionResolver(client) {\n'
        '\t\t\treturn s.askSession(ctx, clients[index:], domain, option, errs)\n'
        '\t\t}\n',
  );
  resolvers.writeAsStringSync(source);
  File('tool/xray_dns/session.go').copySync('${core.path}/$path/session.go');
  final Directory order = Directory('${core.path}/$path/failover')
    ..createSync();
  final File shared = File('server/netkit/failover/failover.go');
  if (!shared.existsSync()) {
    fail('${shared.path} is not under ${Directory.current.path}.');
  }
  shared.copySync('${order.path}/failover.go');
  _gofmt(core, <String>['$path/dns.go', '$path/session.go']);
}

/// The answer comes back without the ECH configurations the network drops.
void _unwrapBlockedECH(Directory core) {
  const String path = 'proxy/dns/dns.go';
  final File handler = File('${core.path}/$path');
  if (!handler.existsSync()) fail('$path is not in this version of xray-core.');
  String source = _replace(
    handler.readAsStringSync(),
    '\trequest := func() error {\n',
    '\tunwrapped := &unwrappedQueries{}\n\trequest := func() error {\n',
  );
  source = _replace(
    source,
    '\t\t\tcase RuleAction_Return:\n\t\t\t\tb.Release()\n',
    '\t\t\tcase RuleAction_Return:\n'
        '\t\t\t\tif qType == dnsmessage.TypeHTTPS {\n'
        '\t\t\t\t\tunwrapped.ask(id, b.Bytes())\n'
        '\t\t\t\t\tif err := connWriter.WriteMessage(b); err != nil {\n'
        '\t\t\t\t\t\treturn err\n'
        '\t\t\t\t\t}\n'
        '\t\t\t\t\tcontinue\n'
        '\t\t\t\t}\n'
        '\t\t\t\tb.Release()\n',
  );
  source = _replace(
    source,
    '\t\t\ttimer.Update()\n\n\t\t\tif err := writer.WriteMessage(b); err != nil {\n',
    '\t\t\ttimer.Update()\n\n\t\t\tb = unwrapped.answer(b)\n'
        '\t\t\tif err := writer.WriteMessage(b); err != nil {\n',
  );
  handler.writeAsStringSync(source);
  final List<String> written = <String>[path, 'proxy/dns/ech_unwrap.go'];
  for (final String name in <String>['ech.go', 'message.go']) {
    final File shared = File('server/netkit/ech/$name');
    if (!shared.existsSync()) {
      fail('${shared.path} is not under ${Directory.current.path}.');
    }
    final String copy = 'proxy/dns/ech_$name';
    File('${core.path}/$copy').writeAsStringSync(
      _replace(shared.readAsStringSync(), 'package ech\n', 'package dns\n'),
    );
    written.add(copy);
  }
  File('${core.path}/proxy/dns/ech_unwrap.go').writeAsStringSync(_unwrapSource);
  _gofmt(core, written);
}

const String _unwrapSource = '''package dns

import (
\t"net/netip"
\t"sync"

\t"github.com/xtls/xray-core/common/buf"
)

// unwrappedQueries holds the IDs of the HTTPS questions of one link whose
// answers lose the blocked ECH on the way back.
type unwrappedQueries struct {
\tmutex sync.Mutex
\tids   map[uint16]struct{}
}

func (u *unwrappedQueries) ask(id uint16, query []byte) {
\tif ValidatesItself(query) {
\t\treturn
\t}
\tu.mutex.Lock()
\tdefer u.mutex.Unlock()
\tif u.ids == nil {
\t\tu.ids = map[uint16]struct{}{}
\t}
\tu.ids[id] = struct{}{}
}

func (u *unwrappedQueries) answer(b *buf.Buffer) *buf.Buffer {
\tif b.Len() < 2 {
\t\treturn b
\t}
\tid := uint16(b.Byte(0))<<8 | uint16(b.Byte(1))
\tu.mutex.Lock()
\t_, asked := u.ids[id]
\tdelete(u.ids, id)
\tu.mutex.Unlock()
\tif !asked {
\t\treturn b
\t}
\trewritten, taken := Unwrap(b.Bytes(), func([]netip.Addr) bool { return true })
\tif !taken {
\t\treturn b
\t}
\tb.Clear()
\t_, _ = b.Write(rewritten)
\treturn b
}
''';

/// The rule tagged [_connectedRuleTag] also needs the target inside a connected
/// subnet.
void _narrowConnectedRule(Directory core) {
  const String path = 'app/router';
  final File config = File('${core.path}/$path/config.go');
  if (!config.existsSync()) {
    fail('$path/config.go is not in this version of xray-core.');
  }
  config.writeAsStringSync(
    _replace(
      config.readAsStringSync(),
      '\t\tcond, err := NewIPMatcher(rr.Ip, MatcherAsType_Target)\n'
          '\t\tif err != nil {\n'
          '\t\t\treturn nil, err\n'
          '\t\t}\n'
          '\t\tconds.Add(cond)\n',
      '\t\tcond, err := NewIPMatcher(rr.Ip, MatcherAsType_Target)\n'
          '\t\tif err != nil {\n'
          '\t\t\treturn nil, err\n'
          '\t\t}\n'
          '\t\tconds.Add(connectedOnly(rr.RuleTag, cond))\n',
    ),
  );
  File('${core.path}/$path/connected.go').writeAsStringSync(_connectedSource);
  _gofmt(core, <String>['$path/config.go', '$path/connected.go']);
}

/// `XrayRuleTag.connectedLocalNetwork` of the client.
const String _connectedRuleTag = 'amnezia:local:bypass:connected';

/// `XrayRuleTag.localNetwork` of the client, for the networks it never narrows.
const String _localRuleTag = 'amnezia:local';

const String _connectedSource =
    '''package router

// Patched in by tool/xray_core_patch.dart: the rule tagged [ConnectedRuleTag]
// holds for a target only inside a subnet the platform says the machine stands
// on. Process-wide, as the platform's networks are.

import (
\t"net/netip"
\t"sync/atomic"

\t"github.com/xtls/xray-core/app/routing"
)

// ConnectedRuleTag names the client's local networks that leave past the
// tunnel only as far as the connected subnets hold them.
const ConnectedRuleTag = "$_connectedRuleTag"

var connectedSubnets atomic.Pointer[[]netip.Prefix]

// SetConnectedSubnets replaces the subnets for every core of the process; none
// match nothing, so the rule's networks go wherever the next rule sends them.
func SetConnectedSubnets(subnets []netip.Prefix) {
\theld := make([]netip.Prefix, 0, len(subnets))
\tfor _, subnet := range subnets {
\t\tif subnet.IsValid() {
\t\t\theld = append(held, subnet.Masked())
\t\t}
\t}
\tconnectedSubnets.Store(&held)
}

func connectedOnly(ruleTag string, listed *IPMatcher) Condition {
\tif ruleTag != ConnectedRuleTag {
\t\treturn listed
\t}
\treturn connectedMatcher{listed: listed}
}

// connectedMatcher wants one target address in both the rule's list and a
// connected subnet: a name resolving into each apart is not on the network.
type connectedMatcher struct {
\tlisted *IPMatcher
}

func (m connectedMatcher) Apply(ctx routing.Context) bool {
\theld := connectedSubnets.Load()
\tif held == nil {
\t\treturn false
\t}
\tfor _, ip := range ctx.GetTargetIPs() {
\t\taddress, ok := netip.AddrFromSlice(ip)
\t\tif !ok || !m.listed.matcher.Match(ip) {
\t\t\tcontinue
\t\t}
\t\taddress = address.Unmap()
\t\tfor _, subnet := range *held {
\t\t\tif subnet.Contains(address) {
\t\t\t\treturn true
\t\t\t}
\t\t}
\t}
\treturn false
}
''';

/// Behind tun2socks the source is the embedding process's own socket.
void _askWhoseFlow(Directory core) {
  const String condition = 'app/router/condition.go';
  final File matcher = File('${core.path}/$condition');
  if (!matcher.existsSync()) {
    fail('$condition is not in this version of xray-core.');
  }
  matcher.writeAsStringSync(
    _replace(
      matcher.readAsStringSync(),
      '\tpid, name, absPath, err := net.FindProcess(',
      '\tsrcIP, srcPort = net.OriginOf(network, srcIP, srcPort)\n'
          '\tpid, name, absPath, err := net.FindProcess(',
    ),
  );
  const String origin = 'common/net/origin.go';
  File('${core.path}/$origin').writeAsStringSync(_originSource);
  _gofmt(core, <String>[condition, origin]);
}

const String _originSource = '''package net

// Patched in by tool/xray_core_patch.dart: the source of a flow the embedding
// process relays into an inbound, as the program that opened it sees it.

import "sync/atomic"

// FlowOrigin answers whose flow arrives from the address given, the address
// itself where it is nobody else's.
type FlowOrigin func(network, ip string, port uint16) (string, uint16)

var flowOrigin atomic.Pointer[FlowOrigin]

// SetFlowOrigin is process-wide, as the sockets it tells of are.
func SetFlowOrigin(origin FlowOrigin) { flowOrigin.Store(&origin) }

func OriginOf(network, ip string, port uint16) (string, uint16) {
\tif origin := flowOrigin.Load(); origin != nil {
\t\treturn (*origin)(network, ip, port)
\t}
\treturn ip, port
}

// ForgetLocalAddresses has [IsLocal] read the machine's addresses anew: it keeps
// them for a minute, and an adapter raised meanwhile would pass for another machine.
func ForgetLocalAddresses() { localIPCache.Store(nil) }
''';

/// The core sends DoQ queries unpadded, so their length gives the name away.
void _padQuicQueries(Directory core) {
  const String path = 'app/dns/nameserver_quic.go';
  final File quic = File('${core.path}/$path');
  if (!quic.existsSync()) {
    fail('$path is not in this version of xray-core.');
  }
  String source = _replace(
    quic.readAsStringSync(),
    'genEDNS0Options(s.clientIP, 0)',
    'genEDNS0Options(s.clientIP, int(crypto.RandBetween(100, 300)))',
  );
  source = _replace(
    source,
    '\t"github.com/xtls/xray-core/common/buf"\n',
    '\t"github.com/xtls/xray-core/common/buf"\n'
        '\t"github.com/xtls/xray-core/common/crypto"\n',
  );
  quic.writeAsStringSync(source);
  _gofmt(core, <String>[path]);
}

/// Closing an outbound ends every flow it carries, and a replaced one still
/// has flows.
void _retireOutbounds(Directory core) {
  const String path = 'app/proxyman/outbound';
  final File handler = File('${core.path}/$path/handler.go');
  if (!handler.existsSync()) {
    fail('$path/handler.go is not in this version of xray-core.');
  }
  String source = _replace(
    handler.readAsStringSync(),
    '\tDownlinkCounter stats.Counter\n}\n',
    '\tDownlinkCounter stats.Counter\n\tflows flowCount\n}\n',
  );
  source = _replace(
    source,
    'func (h *Handler) Dispatch(ctx context.Context, link *buf.Link) {\n',
    'func (h *Handler) Dispatch(ctx context.Context, link *buf.Link) {\n'
        '\th.enter()\n'
        '\tdefer h.leave()\n',
  );
  handler.writeAsStringSync(source);
  File('${core.path}/$path/retire.go').writeAsStringSync(_retireSource);
  _gofmt(core, <String>['$path/handler.go', '$path/retire.go']);
}

const String _retireSource = '''package outbound

// Patched in by tool/xray_core_patch.dart: an outbound replaced in a running
// core closes with the last flow it carries.

import "sync"

type flowCount struct {
\tmutex   sync.Mutex
\topen    int
\tretired bool
}

func (h *Handler) enter() {
\th.flows.mutex.Lock()
\tdefer h.flows.mutex.Unlock()
\th.flows.open++
}

func (h *Handler) leave() {
\th.flows.mutex.Lock()
\th.flows.open--
\tlast := h.flows.retired && h.flows.open == 0
\th.flows.mutex.Unlock()
\tif last {
\t\t_ = h.Close()
\t}
}

// Retire closes the handler once no flow goes through it, now if none does.
func (h *Handler) Retire() {
\th.flows.mutex.Lock()
\th.flows.retired = true
\tidle := h.flows.open == 0
\th.flows.mutex.Unlock()
\tif idle {
\t\t_ = h.Close()
\t}
}
''';

/// Set by the embedding process. No shaper, no change.
void _shapeDialledFlows(Directory core) {
  const String raw = 'transport/internet/raw/dialer.go';
  final File tcp = File('${core.path}/$raw');
  if (!tcp.existsSync()) fail('$raw is not in this version of xray-core.');
  tcp.writeAsStringSync(
    _replace(
      tcp.readAsStringSync(),
      '\t\treturn nil, errors.New("failed to dial to dest").Base(err)\n'
          '\t}\n',
      '\t\treturn nil, errors.New("failed to dial to dest").Base(err)\n'
          '\t}\n'
          '\tconn = internet.ShapeStream(ctx, conn)\n',
    ),
  );
  for (final String path in _datagramProxies) {
    final File proxy = File('${core.path}/$path');
    if (!proxy.existsSync()) fail('$path is not in this version of xray-core.');
    String source = proxy.readAsStringSync();
    final int found = _datagramDial.allMatches(source).length;
    if (found != 1) {
      fail('$path dials datagrams in $found places, expected one.');
    }
    source = source.replaceFirstMapped(
      _datagramDial,
      (Match match) =>
          'internet.DialDatagram(ctx, ${match.group(1)}, ${match.group(2)})',
    );
    const String internet =
        '\t"github.com/xtls/xray-core/transport/internet"\n';
    if (!source.contains(internet)) {
      source = _replace(
        source,
        '\t"github.com/xtls/xray-core/common/net"\n',
        '\t"github.com/xtls/xray-core/common/net"\n$internet',
      );
    }
    proxy.writeAsStringSync(source);
  }
  final List<String> unshaped = <String>[
    for (final FileSystemEntity entity in Directory(
      '${core.path}/proxy',
    ).listSync(recursive: true))
      if (entity is File &&
          entity.path.endsWith('.go') &&
          _datagramDial.hasMatch(entity.readAsStringSync()))
        entity.path.substring(core.path.length + 1),
  ];
  if (unshaped.isNotEmpty) {
    fail('Datagrams are dialled unshaped in:\n  ${unshaped.join('\n  ')}');
  }
  File('${core.path}/transport/internet/shape.go')
      .writeAsStringSync(_shapeSource);
  _gofmt(core, <String>[
    raw,
    ..._datagramProxies,
    'transport/internet/shape.go',
  ]);
}

final RegExp _datagramDial = RegExp(
  r'(\w+\.parent\.StreamSettings\.FinalMask)\.DialUDP\(ctx, (\w+)\)',
);

const List<String> _datagramProxies = <String>[
  'proxy/dns/dns.go',
  'proxy/freedom/freedom.go',
  'proxy/shadowsocks/client.go',
  'proxy/shadowsocks_2022/outbound.go',
  'proxy/socks/client.go',
];

const String _shapeSource = '''package internet

// Patched in by tool/xray_core_patch.dart.

import (
\t"context"
\t"net"
\t"sync/atomic"

\txnet "github.com/xtls/xray-core/common/net"
\t"github.com/xtls/xray-core/common/session"
)

// FlowShaper rewrites what an outbound has just opened, named by its tag.
type FlowShaper interface {
\tStream(ctx context.Context, tag string, conn net.Conn) net.Conn
\tDatagram(ctx context.Context, tag string, conn net.Conn) net.Conn
}

type shaping struct{ shaper FlowShaper }

var flowShaping atomic.Pointer[shaping]

// SetFlowShaper replaces the shaper, nil removes it.
func SetFlowShaper(shaper FlowShaper) {
\tif shaper == nil {
\t\tflowShaping.Store(nil)
\t\treturn
\t}
\tflowShaping.Store(&shaping{shaper: shaper})
}

// ShapeStream is called by the raw dialer ahead of TLS and REALITY.
func ShapeStream(ctx context.Context, conn net.Conn) net.Conn {
\tcurrent := flowShaping.Load()
\tif current == nil {
\t\treturn conn
\t}
\treturn current.shaper.Stream(ctx, dialledBy(ctx), conn)
}

// DialDatagram is how a proxy opens a UDP flow of its own. Masks write the
// datagrams themselves, so a masked flow is left to them.
func DialDatagram(ctx context.Context, mask FinalMask, destination xnet.Destination) (net.Conn, error) {
\tconn, err := mask.DialUDP(ctx, destination)
\tif err != nil || len(mask.udpMasks) > 0 {
\t\treturn conn, err
\t}
\treturn ShapeDatagram(ctx, conn), nil
}

func ShapeDatagram(ctx context.Context, conn net.Conn) net.Conn {
\tcurrent := flowShaping.Load()
\tif current == nil {
\t\treturn conn
\t}
\treturn current.shaper.Datagram(ctx, dialledBy(ctx), conn)
}

// dialledBy is the tag of the outbound dialling, a dialer proxy's own one included.
func dialledBy(ctx context.Context) string {
\toutbounds := session.OutboundsFromContext(ctx)
\tif len(outbounds) == 0 {
\t\treturn ""
\t}
\treturn outbounds[len(outbounds)-1].Tag
}
''';

/// Its registration alone links a second WireGuard device.
void _dropWireguardProxy(Directory core) {
  const String path = 'proxy/wireguard';
  for (final String name in _wireguardProxyFiles) {
    final File file = File('${core.path}/$path/$name');
    if (!file.existsSync()) {
      fail('$path/$name is not in this version of xray-core.');
    }
    file.deleteSync();
  }

  final File client = File('${core.path}/$path/client.go');
  final String source = client.readAsStringSync();
  client.writeAsStringSync(
    <String>[
      _wireguardClientHeader,
      _between(
        source,
        'type UDPConnClient struct {\n',
        'type PacketCounterConnection struct {\n',
      ),
      _between(source, 'type entry struct {\n', 'type blockup struct {\n'),
    ].join(),
  );
  _gofmt(core, <String>['$path/client.go']);

  final List<String> left = <String>[
    for (final FileSystemEntity entity in core.listSync(recursive: true))
      if (entity is File &&
          entity.path.endsWith('.go') &&
          entity.readAsStringSync().contains(_wireguardDevice))
        entity.path.substring(core.path.length + 1),
  ];
  if (left.isNotEmpty) {
    fail(
      'The patched copy still imports $_wireguardDevice in:\n'
      '  ${left.join('\n  ')}',
    );
  }
}

const String _wireguardDevice = 'golang.zx2c4.com/wireguard/device';

const List<String> _wireguardProxyFiles = <String>[
  'bind.go',
  'config.go',
  'config.pb.go',
  'config.proto',
  'server.go',
  'tun.go',
  'tun_default.go',
  'tun_linux.go',
];

const String _wireguardClientHeader = '''
package wireguard

import (
\t"sync"
\t"time"

\t"github.com/xtls/xray-core/common/buf"
\t"github.com/xtls/xray-core/common/net"
)

''';

/// An excluded app can still bind a socket to the interface.
void _gateTunFlows(Directory core) {
  const String path = 'proxy/tun';
  final File stack = File('${core.path}/$path/stack.go');
  final File datagrams = File('${core.path}/$path/udp_fullcone.go');
  final File streams = File('${core.path}/$path/tcp_lightweight.go');
  final File handler = File('${core.path}/$path/handler.go');
  if (<File>[
    stack,
    datagrams,
    streams,
    handler,
  ].any((File source) => !source.existsSync())) {
    fail('$path no longer has the stack this build gates.');
  }
  stack.writeAsStringSync(
    _replace(
      stack.readAsStringSync(),
      _openTail,
      '\ts.admitThenOpen(f, seg)\n'
      '}\n',
    ),
  );
  datagrams.writeAsStringSync(
    _replace(
      datagrams.readAsStringSync(),
      '\t\tgo u.handleConnection(conn, dst)\n',
      '\t\tgo u.admitThenHandle(conn, dst)\n',
    ),
  );
  streams.writeAsStringSync(
    _replace(
      streams.readAsStringSync(),
      '\tsrc, dst net.Destination\n'
          '\t// ip is the IP header of what is sent, without the length\n',
      '\tsrc, dst net.Destination\n'
          '\theldTo   string\n'
          '\t// ip is the IP header of what is sent, without the length\n',
    ),
  );
  handler.writeAsStringSync(
    _replace(
      handler.readAsStringSync(),
      '\tctx = session.SubContextFromMuxInbound(ctx)\n',
      '\tctx = session.SubContextFromMuxInbound(ctx)\n'
          '\tctx = holdToExit(ctx, conn)\n',
    ),
  );
  File('${core.path}/$path/admit.go').writeAsStringSync(_admitSource);
  _gofmt(core, <String>[
    '$path/stack.go',
    '$path/udp_fullcone.go',
    '$path/tcp_lightweight.go',
    '$path/handler.go',
    '$path/admit.go',
  ]);
}

/// A datagram source keeps one flow per outbound its targets route to.
void _routeTunDatagrams(Directory core) {
  const String path = 'proxy/tun';
  final File stack = File('${core.path}/$path/stack.go');
  final File datagrams = File('${core.path}/$path/udp_fullcone.go');
  stack.writeAsStringSync(
    _replace(
      stack.readAsStringSync(),
      '\t\ts.udp = newUdpConnectionHandler(s.handle, s.writeUDP)\n',
      '\t\ts.udp = newUdpConnectionHandler(s.handle, s.writeUDP)\n'
          '\t\ts.udp.exitOf, s.udp.localExitOf = exitsOf(handler)\n',
    ),
  );
  datagrams.writeAsStringSync(
    _replace(
      datagrams.readAsStringSync(),
      '\twritePacket      func(data []byte, src net.Destination, dst net.Destination) error\n'
          '}\n',
      '\twritePacket      func(data []byte, src net.Destination, dst net.Destination) error\n'
          '\texitOf func(source, target net.Destination) string\n'
          '\tlocalExitOf func(source, target net.Destination) string\n'
          '}\n',
    ),
  );
  File('${core.path}/$path/udp_route.go').writeAsStringSync(_routeSource);
  _gofmt(core, <String>[
    '$path/stack.go',
    '$path/udp_fullcone.go',
    '$path/udp_route.go',
  ]);
}

/// An upstream change to it stops the build.
const String _openTail =
    '\tif s.opening.Load() >= tcpOpening {\n'
    '\t\treturn\n'
    '\t}\n'
    '\tc = newTCPConn(s, f)\n'
    '\tc.synchronize(seg)\n'
    '\ts.mu.Lock()\n'
    '\tif s.closed {\n'
    '\t\ts.mu.Unlock()\n'
    '\t\treturn\n'
    '\t}\n'
    '\ts.conns[f] = c\n'
    '\ts.mu.Unlock()\n'
    '\ts.opening.Add(1)\n'
    '\tc.mu.Lock()\n'
    '\tc.sendSyn()\n'
    '\tc.arm(tcpTick)\n'
    '\tc.mu.Unlock()\n'
    '}\n';

const String _admitSource = '''package tun

// Patched in by tool/xray_core_patch.dart: the owner gate of strict split
// tunnelling (amnezia-client#2457), asked once per new flow and per new target
// of a datagram source.

import (
\t"bytes"
\t"context"
\t"sync"
\t"sync/atomic"
\t"time"

\t"github.com/xtls/xray-core/common/net"
\t"github.com/xtls/xray-core/common/session"
)

// Admission is what a gate lets a new flow do.
type Admission int

const (
\tRefused Admission = iota
\tAdmitted

\t// AdmittedLocally is a flow of an app kept off the network: it leaves
\t// through the outbound of the LAN bypass, whatever name is read out of it.
\tAdmittedLocally
)

// Admit answers what the application behind a new flow may do with the
// session; [network] is "tcp" or "udp", [source] the application's end,
// [local] whether the LAN bypass is what routes [target].
type Admit func(network string, source, target net.Destination, local bool) Admission

var admit atomic.Pointer[Admit]

// SetAdmit installs the gate for the flows from now on; nil admits every flow.
func SetAdmit(gate Admit) {
\tif gate == nil {
\t\tadmit.Store(nil)
\t\treturn
\t}
\tadmit.Store(&gate)
}

// admitted also answers the outbound the flow is held to, empty where its rules decide.
func (u *udpConnectionHandler) admitted(network string, source, target net.Destination) (bool, string) {
\tgate := admit.Load()
\tif gate == nil {
\t\treturn true, ""
\t}
\texit := ""
\tif u.localExitOf != nil && !asksForNames(target.Port) {
\t\texit = u.localExitOf(source, target)
\t}
\tswitch (*gate)(network, source, target, exit != "") {
\tcase Admitted:
\t\treturn true, ""
\tcase AdmittedLocally:
\t\treturn exit != "", exit
\tdefault:
\t\treturn false, ""
\t}
}

// asksForNames is a port of resolvers, one of which in the local network asks the internet in turn.
func asksForNames(port net.Port) bool { return port == 53 || port == 853 }

func (c *tcpConn) exitHeldTo() string { return c.heldTo }

func (f *exitFlow) exitHeldTo() string { return f.heldTo }

// holdToExit skips the routing of a flow held to one outbound: a name sniffed out of it would be routed too.
func holdToExit(ctx context.Context, conn net.Conn) context.Context {
\theld, ok := conn.(interface{ exitHeldTo() string })
\tif !ok || held.exitHeldTo() == "" {
\t\treturn ctx
\t}
\treturn session.SetForcedOutboundTagToContext(ctx, held.exitHeldTo())
}

// asking holds the flows whose SYN waits for the gate. A SYN sent again
// meanwhile goes unanswered: the connection that would answer it is not let in.
var asking sync.Map

// admitThenOpen asks off the goroutine that reads the tun for every flow; the
// SYN-ACK goes once the gate says yes, a refusal is reset before any handshake.
func (s *stack) admitThenOpen(f flow, seg segment) {
\tif admit.Load() == nil {
\t\ts.open(f, seg, "")
\t\treturn
\t}
\tif _, waiting := asking.LoadOrStore(f, struct{}{}); waiting {
\t\treturn
\t}
\tseg.options = bytes.Clone(seg.options)
\tseg.payload, seg.rest = nil, 0
\tgo func() {
\t\tdefer asking.Delete(f)
\t\tsource := net.TCPDestination(net.IPAddress(f.src.Addr().AsSlice()), net.Port(f.src.Port()))
\t\ttarget := net.TCPDestination(net.IPAddress(f.dst.Addr().AsSlice()), net.Port(f.dst.Port()))
\t\tif let, exit := s.udp.admitted("tcp", source, target); let {
\t\t\ts.open(f, seg, exit)
\t\t\treturn
\t\t}
\t\ts.refuse(f, seg)
\t}()
}

// open is the end of handleTCP that answers a SYN, moved here as it was.
func (s *stack) open(f flow, seg segment, heldTo string) {
\tif s.opening.Load() >= tcpOpening {
\t\treturn
\t}
\tc := newTCPConn(s, f)
\tc.heldTo = heldTo
\tc.synchronize(seg)
\ts.mu.Lock()
\tif s.closed {
\t\ts.mu.Unlock()
\t\treturn
\t}
\ts.conns[f] = c
\ts.mu.Unlock()
\ts.opening.Add(1)
\tc.mu.Lock()
\tc.sendSyn()
\tc.arm(tcpTick)
\tc.mu.Unlock()
}

// refusedIdle is how long a refused source is answered by silence before its
// next datagram is asked about again.
const refusedIdle = time.Minute

// admitThenHandle asks off the stack's goroutine; the source's datagrams wait
// in its queue meanwhile.
func (u *udpConnectionHandler) admitThenHandle(conn *udpConn, dst net.Destination) {
\tif let, exit := u.admitted("udp", conn.src, dst); let {
\t\tu.route(conn, dst, exit)
\t\treturn
\t}
\tidle := time.NewTimer(refusedIdle)
\tdefer idle.Stop()
\tfor {
\t\tselect {
\t\tcase _, open := <-conn.queue.notify:
\t\t\tif !open {
\t\t\t\treturn
\t\t\t}
\t\t\tconn.queue.drop()
\t\t\tidle.Reset(refusedIdle)
\t\tcase <-idle.C:
\t\t\tu.connectionFinished(conn)
\t\t\treturn
\t\t}
\t}
}

// drop releases what waits: a refused source is never read.
func (q *packetQueue) drop() {
\tq.mu.Lock()
\tfor _, b := range q.items {
\t\tb.Release()
\t}
\tq.items = nil
\tq.mu.Unlock()
}
''';

const String _routeSource =
    '''package tun

// Patched in by tool/xray_core_patch.dart: every target of a datagram source
// goes out through the outbound its own rule picks, not the one its first
// datagram's rule picked.

import (
\t"slices"
\t"strings"
\t"sync"

\tdns "github.com/xtls/xray-core/app/dns/types"
\t"github.com/xtls/xray-core/app/outbound"
\trouting_session "github.com/xtls/xray-core/app/router/session"
\t"github.com/xtls/xray-core/app/routing"
\t"github.com/xtls/xray-core/common/buf"
\t"github.com/xtls/xray-core/common/net"
\t"github.com/xtls/xray-core/common/protocol"
\t"github.com/xtls/xray-core/common/session"
\t"github.com/xtls/xray-core/core/runtime"
)

// udpTargetLimit bounds the targets one source remembers; past it they are
// asked again rather than kept.
const udpTargetLimit = 4096

type udpTarget struct {
\tadmitted bool
\texit     udpExit
}

// udpExit is an outbound, and whether its flow is held to it: such a flow
// carries no target its rules decide.
type udpExit struct {
\ttag  string
\theld bool
}

// route hands each datagram of an admitted source to the flow of its outbound.
// Every new target is asked about again: the first may have been let in for
// its target alone, as a resolver's DNS port is.
func (u *udpConnectionHandler) route(source *udpConn, first net.Destination, heldTo string) {
\texits := &udpExits{handler: u, source: source, flows: make(map[udpExit]*exitFlow)}
\tdefer exits.stop()
\tseed := udpTarget{admitted: true, exit: u.exitFor(source.src, first, heldTo)}
\ttargets := map[net.Destination]udpTarget{first: seed}
\tfor {
\t\tb, ok := source.queue.pop()
\t\tif !ok {
\t\t\treturn
\t\t}
\t\ttarget := *b.UDP
\t\tverdict, known := targets[target]
\t\tif !known {
\t\t\tif len(targets) >= udpTargetLimit {
\t\t\t\tclear(targets)
\t\t\t\ttargets[first] = seed
\t\t\t}
\t\t\tvar heldTo string
\t\t\tif verdict.admitted, heldTo = u.admitted("udp", source.src, target); verdict.admitted {
\t\t\t\tverdict.exit = u.exitFor(source.src, target, heldTo)
\t\t\t}
\t\t\ttargets[target] = verdict
\t\t}
\t\tif !verdict.admitted || !exits.send(verdict.exit, target, b) {
\t\t\tb.Release()
\t\t}
\t}
}

func (u *udpConnectionHandler) exitFor(source, target net.Destination, heldTo string) udpExit {
\tif heldTo != "" {
\t\treturn udpExit{tag: heldTo, held: true}
\t}
\tif u.exitOf == nil {
\t\treturn udpExit{}
\t}
\treturn udpExit{tag: u.exitOf(source, target)}
}

// udpExits keeps one flow per outbound for a source: a socket that stays on
// one exit keeps one external port there, and a target routed elsewhere never
// rides a flow dispatched for another.
type udpExits struct {
\thandler *udpConnectionHandler
\tsource  *udpConn

\tmu      sync.Mutex
\tflows   map[udpExit]*exitFlow
\tstopped bool
}

func (e *udpExits) send(exit udpExit, target net.Destination, b *buf.Buffer) bool {
\te.mu.Lock()
\tdefer e.mu.Unlock()
\tif e.stopped {
\t\treturn false
\t}
\tflow := e.flows[exit]
\tif flow == nil {
\t\tflow = &exitFlow{
\t\t\tudpConn: &udpConn{handler: e.handler, queue: newPacketQueue(udpQueueLimit), src: e.source.src, dst: target},
\t\t\texits:   e,
\t\t\texit:    exit,
\t\t}
\t\tif exit.held {
\t\t\tflow.heldTo = exit.tag
\t\t}
\t\te.flows[exit] = flow
\t\tgo e.handler.handleConnection(flow, target)
\t}
\treturn flow.queue.push(b)
}

// finished ends the source with its last flow, as an idle flow of a source
// ends upstream.
func (e *udpExits) finished(flow *exitFlow) {
\te.mu.Lock()
\tif e.flows[flow.exit] != flow {
\t\te.mu.Unlock()
\t\treturn
\t}
\tdelete(e.flows, flow.exit)
\tflow.queue.close()
\tlast := len(e.flows) == 0 && !e.stopped
\te.stopped = e.stopped || last
\te.mu.Unlock()
\tif last {
\t\te.handler.connectionFinished(e.source)
\t}
}

func (e *udpExits) stop() {
\te.mu.Lock()
\te.stopped = true
\tflows := e.flows
\te.flows = nil
\te.mu.Unlock()
\tfor _, flow := range flows {
\t\tflow.queue.close()
\t}
}

type exitFlow struct {
\t*udpConn
\texits  *udpExits
\texit   udpExit
\theldTo string
}

func (f *exitFlow) Close() error {
\tf.exits.finished(f)
\treturn nil
}

// udpRouting asks the router what the dispatcher would pick for a new flow to
// a target.
type udpRouting struct {
\thandler *Handler
\trouter  interface {
\t\tPickRoute(routing.Context) (routing.Route, error)
\t}
\toutbounds outbound.Manager
\tfake      dns.FakeDNSEngineRev0
}

// exitsOf is nil outside a core instance, which leaves a source one flow and
// nothing local.
func exitsOf(handler ConnectionHandler) (exit, localExit func(source, target net.Destination) string) {
\th, ok := handler.(*Handler)
\tif !ok || h.ctx == nil {
\t\treturn nil, nil
\t}
\tinstance := runtime.FromContext(h.ctx)
\tif instance == nil || instance.Router == nil || instance.Outbound == nil {
\t\treturn nil, nil
\t}
\tr := &udpRouting{handler: h, router: instance.Router, outbounds: instance.Outbound}
\tr.fake, _ = instance.FakeDNS.(dns.FakeDNSEngineRev0)
\treturn r.exit, r.localExit
}

// The rules of the client that leave the local network past the tunnel.
var localRuleTags = []string{"$_localRuleTag", "$_connectedRuleTag"}

// localExit is the outbound of [target] where the LAN bypass is what routes it, else empty.
func (r *udpRouting) localExit(source, target net.Destination) string {
\troute, err := r.router.PickRoute(r.contextOf(source, target))
\tif err != nil || !slices.Contains(localRuleTags, route.GetRuleTag()) {
\t\treturn ""
\t}
\treturn route.GetOutboundTag()
}

func (r *udpRouting) exit(source, target net.Destination) string {
\tif route, err := r.router.PickRoute(r.contextOf(source, target)); err == nil {
\t\treturn route.GetOutboundTag()
\t}
\tif h := r.outbounds.GetDefaultHandler(); h != nil {
\t\treturn h.Tag()
\t}
\treturn ""
}

// contextOf leaves the routing context as HandleConnection builds it, so rules on
// the inbound tag and the source match here as they do there.
func (r *udpRouting) contextOf(source, target net.Destination) routing.Context {
\tctx := session.ContextWithInbound(r.handler.ctx, &session.Inbound{
\t\tName:   "tun",
\t\tTag:    r.handler.tag,
\t\tSource: source,
\t\tUser:   &protocol.MemoryUser{Level: r.handler.config.UserLevel},
\t})
\tctx = session.ContextWithOutbounds(ctx, []*session.Outbound{{OriginalTarget: target, Target: r.named(target)}})
\treturn routing_session.AsRoutingContext(ctx)
}

// named is a pooled fake address replaced by its name, as the dispatcher's
// fakedns sniffer replaces it before routing; other sniffers need the payload
// and decide only the flow their datagram opens.
func (r *udpRouting) named(target net.Destination) net.Destination {
\trequest := r.handler.sniffingRequest
\tif r.fake == nil || !request.Enabled || !r.fake.IsIPInIPPool(target.Address) ||
\t\t!slices.ContainsFunc(request.OverrideDestinationForProtocol, func(p string) bool { return strings.HasPrefix(p, "fakedns") }) {
\t\treturn target
\t}
\tdomain := r.fake.GetDomainFromFakeDNS(target.Address)
\tif domain == "" ||
\t\trequest.ExcludeForDomain != nil && request.ExcludeForDomain.MatchAny(strings.ToLower(domain)) ||
\t\trequest.ExcludeForIP != nil && request.ExcludeForIP.Match(target.Address.IP()) {
\t\treturn target
\t}
\ttarget.Address = net.ParseAddress(domain)
\treturn target
}
''';

/// A ClientHello split across segments escapes `tlshello` or is cut in the
/// wrong piece.
void _gatherFirstRecord(Directory core) {
  const String path = 'transport/internet/finalmask/fragment';
  final File conn = File('${core.path}/$path/conn.go');
  if (!conn.existsSync()) {
    fail('$path/conn.go is not in this version of xray-core.');
  }
  conn.writeAsStringSync(
    _replace(
      conn.readAsStringSync(),
      '\n\treturn conn, nil\n}\n\nfunc NewConnServer',
      '\n\treturn newGatheringConn(conn), nil\n}\n\nfunc NewConnServer',
    ),
  );
  File('${core.path}/$path/gather.go').writeAsStringSync(_gatherSource);
  _gofmt(core, <String>['$path/conn.go', '$path/gather.go']);
}

/// The core names the group of a REALITY handshake only on stdout.
void _recordKeyShare(Directory core) {
  const String path = 'transport/internet/reality';
  final File reality = File('${core.path}/$path/reality.go');
  if (!reality.existsSync()) {
    fail('$path/reality.go is not in this version of xray-core.');
  }
  reality.writeAsStringSync(
    _replace(
      reality.readAsStringSync(),
      '\tif err := handshake.HandshakeContext(ctx); err != nil {\n'
          '\t\treturn nil, err\n'
          '\t}\n',
      '\tif err := handshake.HandshakeContext(ctx); err != nil {\n'
          '\t\treturn nil, err\n'
          '\t}\n'
          '\tif uConn.Verified {\n'
          '\t\tnoteKeyShare(uConn.HandshakeState.ServerHello.ServerShare.Group)\n'
          '\t}\n',
    ),
  );
  File('${core.path}/$path/keyshare.go').writeAsStringSync(_keyShareSource);
  _gofmt(core, <String>['$path/reality.go', '$path/keyshare.go']);
}

const String _keyShareSource = '''package reality

// Patched in by tool/xray_core_patch.dart: the group the newest REALITY
// handshake of this process settled on. Process-wide, so a probe raised in the
// same process writes it too.

import (
\t"sync/atomic"

\tutls "github.com/refraction-networking/utls"
)

// KeyShare is what the newest verified REALITY handshake agreed on.
type KeyShare int32

const (
\tKeyShareUnknown   KeyShare = 0
\tKeyShareHybrid    KeyShare = 1
\tKeyShareClassical KeyShare = 2
)

var lastKeyShare atomic.Int32

func noteKeyShare(group utls.CurveID) {
\tif group == utls.X25519MLKEM768 {
\t\tlastKeyShare.Store(int32(KeyShareHybrid))
\t} else {
\t\tlastKeyShare.Store(int32(KeyShareClassical))
\t}
}

// LastKeyShare answers for the newest handshake since [ForgetKeyShare].
func LastKeyShare() KeyShare { return KeyShare(lastKeyShare.Load()) }

// ForgetKeyShare is called when a session starts, so that it never reports a
// handshake of the one before.
func ForgetKeyShare() { lastKeyShare.Store(int32(KeyShareUnknown)) }
''';

const String _gatherSource = '''package fragment

// Patched in by tool/xray_core_patch.dart: the pieces of a first TLS record are
// handed to the mask as one write, so that it cuts the record rather than
// whichever piece one read of the inbound returned.

import (
\t"net"
\t"sync/atomic"
)

const (
\trecordHeader    = 5
\trecordHandshake = 22
\tlargestRecord   = recordHeader + 1<<14
)

type gatheringConn struct {
\t*fragmentConn
\tpending []byte
\tsettled atomic.Bool
}

func newGatheringConn(conn *fragmentConn) net.Conn {
\tgathering := &gatheringConn{fragmentConn: conn}
\tgathering.settled.Store(conn.server)
\treturn gathering
}

// Splice lets the stream be copied past the mask only once nothing is held
// back: a copy that skipped this conn would lose what it is holding.
func (c *gatheringConn) Splice() bool {
\treturn c.settled.Load() && c.fragmentConn.Splice()
}

func (c *gatheringConn) Write(p []byte) (int, error) {
\tif c.settled.Load() {
\t\treturn c.fragmentConn.Write(p)
\t}
\tdata := append(c.pending, p...)
\tif incompleteRecord(data) {
\t\tc.pending = data
\t\treturn len(p), nil
\t}
\tc.pending = nil
\tc.settled.Store(true)
\tif _, err := c.fragmentConn.Write(data); err != nil {
\t\treturn 0, err
\t}
\treturn len(p), nil
}

// incompleteRecord is whether data is the beginning of a handshake record the
// rest of which is still to come. Anything else, a record that could never be
// valid included, goes to the mask as it is.
func incompleteRecord(data []byte) bool {
\tif len(data) == 0 || data[0] != recordHandshake {
\t\treturn false
\t}
\tif len(data) < recordHeader {
\t\treturn true
\t}
\tneed := recordHeader + (int(data[3])<<8 | int(data[4]))
\treturn need <= largestRecord && len(data) < need
}
''';

/// `gofmt` fails on source it cannot parse.
void _gofmt(Directory core, List<String> paths) {
  final ProcessResult result = Process.runSync(
    Platform.isWindows ? 'gofmt.exe' : 'gofmt',
    <String>['-w', ...paths],
    workingDirectory: core.path,
  );
  if (result.exitCode != 0) {
    fail('gofmt rejected the patched sources:\n${result.stderr}');
  }
}

/// `infra/conf` names every config builder, so the linker keeps them all.
void _trimConfigParser(Directory core) {
  for (final String name in _removedConfigs) {
    final File file = File('${core.path}/infra/conf/$name.go');
    if (!file.existsSync()) {
      fail('infra/conf/$name.go is not in this version of xray-core.');
    }
    file.deleteSync();
  }

  final File file = File('${core.path}/infra/conf/xray.go');
  String source = file.readAsStringSync();

  source = _replace(
    source,
    _tunPortCase,
    '\tif c.ListenOn == nil || len(c.ListenOn.String()) == 0 {\n',
  );
  source = _drop(
    source,
    RegExp('\\n\\t\\t"(${_removedProtocols.join('|')})":[^\\n]*'),
    expected: _removedProtocolEntries,
    what: 'protocol entries in the inbound and outbound loaders',
  );

  for (final String section in _removedSections) {
    source = _drop(
      source,
      RegExp('\\n\\t$section\\s+\\*\\w+\\s+`json:"[^"]*"`'),
      expected: 1,
      what: 'the $section field of Config',
    );
    // Each pattern starts on the previous block's newline and leaves its own.
    source = _drop(
      source,
      RegExp(
        '\\n\\tif o\\.$section != nil \\{\\n\\t\\tc\\.$section = '
        'o\\.$section\\n\\t\\}',
      ),
      expected: 1,
      what: 'the $section case of the overlay',
    );
    source = _drop(
      source,
      RegExp('\\n\\tif c\\.$section != nil \\{\\n(?:.*\\n)*?\\t\\}'),
      expected: 1,
      what: 'the $section case of Build',
    );
  }

  file.writeAsStringSync(source);
  _dropSerialFormats(core);
}

/// The table of formats keeps the YAML and TOML decoders linked.
void _dropSerialFormats(Directory core) {
  const String builderPath = 'infra/conf/serial/builder.go';
  final File builder = File('${core.path}/$builderPath');
  if (!builder.existsSync()) {
    fail('$builderPath is not in this version of xray-core.');
  }
  String source = _replace(
    builder.readAsStringSync(),
    '\t"yaml": DecodeYAMLConfig,\n\t"toml": DecodeTOMLConfig,\n',
    '',
  );
  source = _replace(
    source,
    '\t\tdecoder := ReaderDecoderByFormat[file.Format]\n',
    '\t\tdecoder, known := ReaderDecoderByFormat[file.Format]\n'
        '\t\tif !known {\n'
        '\t\t\treturn nil, errors.New("config format ", file.Format, '
        '" is not built in: ", file)\n'
        '\t\t}\n',
  );
  builder.writeAsStringSync(source);

  const String loaderPath = 'infra/conf/serial/loader.go';
  final File loader = File('${core.path}/$loaderPath');
  if (!loader.existsSync()) {
    fail('$loaderPath is not in this version of xray-core.');
  }
  source = _replace(
    loader.readAsStringSync(),
    '\t"github.com/ghodss/yaml"\n\t"github.com/pelletier/go-toml"\n',
    '',
  );
  // The four close the file: anything else after the first is lost code.
  const String first = '// DecodeTOMLConfig reads from reader';
  final int start = source.indexOf(first);
  if (start < 0) fail('$loaderPath no longer contains:\n$first');
  final List<String> cut = RegExp(r'^func (\w+)', multiLine: true)
      .allMatches(source.substring(start))
      .map((Match match) => match.group(1) ?? '')
      .toList();
  const List<String> expected = <String>[
    'DecodeTOMLConfig',
    'LoadTOMLConfig',
    'DecodeYAMLConfig',
    'LoadYAMLConfig',
  ];
  if (cut.join(' ') != expected.join(' ')) {
    fail(
      '$loaderPath ends with ${cut.join(', ')}, and this build was written '
      'against ${expected.join(', ')}. Read what upstream changed.',
    );
  }
  loader.writeAsStringSync(source.substring(0, start));

  const String configPath = 'core/config.go';
  final File config = File('${core.path}/$configPath');
  if (!config.existsSync()) {
    fail('$configPath is not in this version of xray-core.');
  }
  config.writeAsStringSync(
    _replace(
      config.readAsStringSync(),
      '\t"toml": {\n'
          '\t\tName:      "TOML",\n'
          '\t\tExtension: []string{"toml"},\n'
          '\t\tLoader:    textConfigLoader("toml", serial.LoadTOMLConfig),\n'
          '\t},\n'
          '\t"yaml": {\n'
          '\t\tName:      "YAML",\n'
          '\t\tExtension: []string{"yaml", "yml"},\n'
          '\t\tLoader:    textConfigLoader("yaml", serial.LoadYAMLConfig),\n'
          '\t},\n',
      '',
    ),
  );
  _gofmt(core, <String>[builderPath, loaderPath, configPath]);
}

/// A core that fails to start combines the cause with its own closing, and a
/// taken port could not be told from any other refusal.
void _unwrapCombined(Directory core) {
  const String path = 'common/errors';
  final File combined = File('${core.path}/$path/multi_error.go');
  if (!combined.existsSync() ||
      !combined.readAsStringSync().contains('type multiError []error\n')) {
    fail('$path/multi_error.go no longer holds the errors this build unwraps.');
  }
  File('${core.path}/$path/unwrap.go').writeAsStringSync(_unwrapErrors);
  _gofmt(core, <String>['$path/unwrap.go']);
}

const String _unwrapErrors = '''package errors

// Patched in by tool/xray_core_patch.dart.

// Unwrap lets errors.Is and errors.As reach each of the combined errors.
func (e multiError) Unwrap() []error { return e }
''';

/// The upstream loader also fetches a document over HTTP and from stdin.
void _readLocalConfigs(Directory core) {
  const String path = 'main/confloader/external.go';
  final File loader = File('${core.path}/$path');
  if (!loader.existsSync()) fail('$path is not in this version of xray-core.');
  loader.writeAsStringSync(_localConfigSource);
  _gofmt(core, <String>[path]);
}

const String _localConfigSource = '''package confloader

// Patched in by tool/xray_core_patch.dart: a document is a file of this machine.

import (
\t"bytes"
\t"io"
\t"os"
)

func ConfigLoader(path string) (io.Reader, error) {
\tdata, err := os.ReadFile(path)
\tif err != nil {
\t\treturn nil, err
\t}
\treturn bytes.NewReader(data), nil
}
''';

/// The core names every component it can build in tables, so the linker keeps
/// the gRPC API, the metrics page, WireGuard and the TUN adapters of the
/// desktop with them.
void _trimComponents(Directory core) {
  const String creatorsPath = 'core/creators.go';
  const String corePath = 'core/xray.go';
  final File creators = File('${core.path}/$creatorsPath');
  final File instance = File('${core.path}/$corePath');
  if (!creators.existsSync() || !instance.existsSync()) {
    fail('The tables of components are not in this version of xray-core.');
  }

  String source = creators.readAsStringSync();
  for (final (String start, String end) in _removedCreators) {
    source = _replace(source, _between(source, start, end), '');
  }
  for (final String line in _removedCreatorLines) {
    source = _replace(source, line, '');
  }
  creators.writeAsStringSync(source);

  source = instance.readAsStringSync();
  for (final String block in _removedComponents) {
    source = _replace(source, block, '');
  }
  source = _replace(
    source,
    _between(
      source,
      '\tif apps.commander != nil {\n',
      '\ts.AddComponents(observers...)\n',
    ),
    '',
  );
  instance.writeAsStringSync(source);
  _gofmt(core, <String>[creatorsPath, corePath]);

  final String tables =
      creators.readAsStringSync() +
      File('${core.path}/core/transports.go').readAsStringSync();
  final Set<String> built = RegExp(
    r'"github\.com/xtls/xray-core/((?:proxy|transport/internet)/[\w/]+)"',
  ).allMatches(tables).map((Match match) => match.group(1) ?? '').toSet();
  final Set<String> named = <String>{
    for (final XrayFeature feature in <XrayFeature>[
      ...inboundFeatures,
      ...outboundFeatures,
      ...transportFeatures,
    ])
      feature.package,
  };
  if (built.length != named.length || !built.containsAll(named)) {
    fail(
      'The core builds ${built.difference(named).join(', ')} that '
      'tool/xray_registry.dart does not name, and the registry names '
      '${named.difference(built).join(', ')} that the core does not build.',
    );
  }
}

const List<(String, String)> _removedCreators = <(String, String)>[
  (
    '\tserial.GetMessageType((*wireguard.DeviceConfig)(nil)): inboundCreator(',
    '}\n\n// ProxyOutbounds maps',
  ),
  (
    '\tserial.GetMessageType((*wireguard.DeviceConfig)(nil)): outboundCreator(',
    '}\n\n// CommandServices maps',
  ),
  ('// CommandServices maps', 'func inboundCreator['),
  ('func commandCreator[', 'func decodeConfig['),
];

const List<String> _removedCreatorLines = <String>[
  '\t"github.com/xtls/xray-core/app/commander"\n',
  '\tlogcommand "github.com/xtls/xray-core/app/log/command"\n',
  '\tobservatorycommand "github.com/xtls/xray-core/app/observatory/command"\n',
  '\tproxymancommand "github.com/xtls/xray-core/app/proxyman/command"\n',
  '\troutercommand "github.com/xtls/xray-core/app/router/command"\n',
  '\tstatscommand "github.com/xtls/xray-core/app/stats/command"\n',
  '\t"github.com/xtls/xray-core/proxy/tun"\n',
  '\t"github.com/xtls/xray-core/proxy/wireguard"\n',
  '\tCommandServiceCreator = Creator[func(context.Context, proto.Message) '
      '(commander.Service, error)]\n',
  '\tserial.GetMessageType((*tun.Config)(nil)):                             '
      'inboundCreator(tun.New),\n',
];

const List<String> _removedComponents = <String>[
  '\t"github.com/xtls/xray-core/app/commander"\n',
  '\t"github.com/xtls/xray-core/app/metrics"\n',
  '\tcommander   *commander.Config\n\tmetrics     *metrics.Config\n',
  '\t\tcase *commander.Config:\n\t\t\tapps.commander = cfg\n'
      '\t\tcase *metrics.Config:\n\t\t\tapps.metrics = cfg\n',
];

/// A Lua file beside the core is code beside a SYSTEM binary.
void _dropLua(Directory core) {
  for (final String path in _luaBindings) {
    final File file = File('${core.path}/$path');
    if (!file.existsSync()) fail('$path is not in this version of xray-core.');
    file.deleteSync();
  }
  final Directory runtime = Directory('${core.path}/common/lua');
  if (!runtime.existsSync()) {
    fail('common/lua is not in this version of xray-core.');
  }
  runtime.deleteSync(recursive: true);

  for (final MapEntry<String, String> stub in _luaStubs.entries) {
    final File file = File('${core.path}/${stub.key}');
    if (!file.existsSync()) {
      fail('${stub.key} is not in this version of xray-core.');
    }
    file.writeAsStringSync(stub.value);
  }

  const String maskPath = 'infra/conf/transport_finalmask.go';
  final File mask = File('${core.path}/$maskPath');
  String source = _replace(
    mask.readAsStringSync(),
    '\txlua "github.com/xtls/xray-core/common/lua"\n',
    '',
  );
  source = _replace(
    source,
    '\t\tif _, err := xlua.Compile(c.Script); err != nil {\n'
        '\t\t\treturn nil, errors.New("failed to compile the noise script")'
        '.Base(err)\n'
        '\t\t}\n'
        '\t\treturn &noise.Config{\n'
        '\t\t\tResetMin: int64(c.Reset.From),\n'
        '\t\t\tResetMax: int64(c.Reset.To),\n'
        '\t\t\tScript:   c.Script,\n'
        '\t\t}, nil\n',
    '\t\treturn nil, errors.New("$_luaRefusal")\n',
  );
  mask.writeAsStringSync(source);
  _gofmt(core, <String>[maskPath, ..._luaStubs.keys]);

  final List<String> left = <String>[
    for (final FileSystemEntity entity in core.listSync(recursive: true))
      if (entity is File &&
          entity.path.endsWith('.go') &&
          entity.readAsStringSync().contains('github.com/yuin/gopher-lua'))
        entity.path.substring(core.path.length + 1),
  ];
  if (left.isNotEmpty) {
    fail(
      'The patched copy still imports gopher-lua in:\n  ${left.join('\n  ')}',
    );
  }
}

const List<String> _luaBindings = <String>[
  'app/dns/lua.go',
  'app/router/lua.go',
  'common/geodata/lua.go',
  'common/log/lua.go',
  'transport/internet/finalmask/noise/lua.go',
];

const String _luaRefusal = 'Lua scripts are not built into this core';

const Map<String, String> _luaStubs = <String, String>{
  'app/dns/script.go':
      '''package dns

import (
\t"context"

\tdns "github.com/xtls/xray-core/app/dns/types"
\t"github.com/xtls/xray-core/common/errors"
\t"github.com/xtls/xray-core/common/net"
)

type scriptEngine struct{}

func newScriptEngine(string) (*scriptEngine, error) {
\treturn nil, errors.New("$_luaRefusal")
}

func (*scriptEngine) start(*DNS) error { return nil }

func (*scriptEngine) close() {}

func (*scriptEngine) query(context.Context, string, dns.IPOption) ([]net.IP, uint32, error) {
\treturn nil, 0, nil
}
''',
  'app/router/script.go':
      '''package router

import (
\t"github.com/xtls/xray-core/app/routing"
\t"github.com/xtls/xray-core/common/errors"
)

type scriptEngine struct{}

func newScriptEngine(string) (*scriptEngine, error) {
\treturn nil, errors.New("$_luaRefusal")
}

func (*scriptEngine) start(*Router) error { return nil }

func (*scriptEngine) close() {}

func (*scriptEngine) pickRoute(routing.Context) (routing.Route, error) {
\treturn nil, nil
}
''',
  'transport/internet/finalmask/noise/script.go':
      '''package noise

import (
\t"time"

\t"github.com/xtls/xray-core/common/errors"
)

type scriptEngine struct{}

type scriptPacket struct {
\tpacket []byte
\tdelay  time.Duration
}

func (*Config) engine() (*scriptEngine, error) {
\treturn nil, errors.New("$_luaRefusal")
}

func (*scriptEngine) packets(string, []scriptPacket) ([]scriptPacket, error) {
\treturn nil, nil
}
''',
};

const List<String> _removedConfigs = <String>[
  'api',
  'metrics',
  'wireguard',
  'tun',
];

const List<String> _removedProtocols = <String>['wireguard', 'tun'];

/// `wireguard` is inbound and outbound, `tun` inbound only.
const int _removedProtocolEntries = 3;

/// Each appears three times: the field, the overlay merge, and `Build`.
const List<String> _removedSections = <String>['API', 'Metrics'];

const String _tunPortCase =
    '\t// TUN inbound doesn\'t need port configuration as it uses network '
    'interface instead\n'
    '\tif strings.ToLower(c.Protocol) == "tun" {\n'
    '\t\t// Skip port validation for TUN\n'
    '\t} else if c.ListenOn == nil || len(c.ListenOn.String()) == 0 {\n';

String _drop(
  String source,
  RegExp pattern, {
  required int expected,
  required String what,
}) {
  final int found = pattern.allMatches(source).length;
  if (found != expected) {
    fail(
      'infra/conf/xray.go has $found of $what, and this build was written '
      'against $expected. Read what upstream changed before rebuilding.',
    );
  }
  return source.replaceAll(pattern, '');
}

/// `go mod tidy` walks dependency tests.
void _removeTests(Directory core) {
  var removed = 0;
  for (final FileSystemEntity entity in core.listSync(recursive: true)) {
    if (entity is File && entity.path.endsWith('_test.go')) {
      entity.deleteSync();
      removed++;
    }
  }
  stdout.writeln('  $removed test files removed from the copy');
}

/// From [start] up to [end], which stays out.
String _between(String source, String start, String end) {
  final int from = source.indexOf(start);
  final int to = from < 0 ? -1 : source.indexOf(end, from);
  if (to < 0) {
    fail(
      'The patched file no longer has:\n$start\nahead of:\n$end\n'
      'Upstream moved this code — read it and update tool/xray_core_patch.dart.',
    );
  }
  return source.substring(from, to);
}

String _replace(String source, String needle, String replacement) {
  if (!source.contains(needle)) {
    fail(
      'The patched file no longer contains:\n$needle\n'
      'Upstream moved this code — read it and update tool/xray_core_patch.dart.',
    );
  }
  return source.replaceFirst(needle, replacement);
}

void _assertClean(Directory core) {
  final List<String> offenders = <String>[];
  for (final FileSystemEntity entity in core.listSync(recursive: true)) {
    if (entity is! File || !entity.path.endsWith('.go')) continue;
    if (entity.readAsStringSync().contains(_forbidden)) {
      offenders.add(entity.path.substring(core.path.length + 1));
    }
  }
  if (offenders.isEmpty) return;
  fail(
    'The patched copy still names $_forbidden in:\n'
    '  ${offenders.join('\n  ')}\n'
    'Every path to it has to be gone, not just the one infra/conf took.',
  );
}

/// Call it after `go mod tidy`.
Future<void> assertNoSing({
  required String go,
  required Directory module,
  Map<String, String>? environment,
  String? modFile,
}) async {
  final ProcessResult result = await Process.run(
    go,
    <String>[
      'list',
      if (modFile != null) '-modfile=$modFile',
      '-deps',
      '-f',
      '{{if .Module}}{{.Module.Path}}{{end}}',
      './...',
    ],
    workingDirectory: module.path,
    environment: environment,
  );
  if (result.exitCode != 0) {
    fail('go list -deps failed in ${module.path}:\n${result.stderr}');
  }
  final Set<String> offenders = <String>{
    for (final String line in (result.stdout as String).split('\n'))
      if (line.trim().startsWith(_forbidden)) line.trim(),
  };
  if (offenders.isEmpty) return;
  fail(
    '${module.path} still builds against ${offenders.join(', ')}. That is '
    'GPL-3.0-or-later with no linking exception, and it would put every '
    'artifact of this project under the same terms.',
  );
}

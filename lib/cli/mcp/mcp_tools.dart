import '../../core/logging/app_logger.dart';
import '../../core/logging/redaction.dart';
import '../../core/result.dart';
import '../../data/diagnostics/network_check.dart';
import '../../data/settings/mcp_access_repository.dart';
import '../../data/settings/preference_reader.dart';
import '../../data/traffic/route_explainer.dart';
import '../../domain/commands/app_command.dart';
import '../../domain/settings/mcp_access.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_policy_edits.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../commands.dart';
import '../console_diagnostics.dart';
import '../console_settings.dart';
import '../result.dart';
import '../workspace.dart';
import 'mcp_server.dart';

const AppLogger _logger = AppLogger('mcp');

/// Told to the model at the start. The levels are why a tool may be missing.
const String mcpInstructions =
    'Verqis is a VPN client. Tools are granted by the level of the token: '
    'read (state, servers, checks), control (connect, disconnect, pause) and '
    'settings (connection settings and traffic rules). Addresses, keys and '
    'links are hidden in every answer. Disconnecting sends traffic past the '
    'tunnel unless the kill switch holds it; ask before doing it.';

/// Asked on every request, so a token revoked or access turned off in the
/// window acts on a client already running. The first grant marks the token
/// used, once per process.
final class McpGate {
  McpGate(this.workspace, this.secret, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final CliWorkspace workspace;
  final String? secret;
  final DateTime Function() _now;

  bool _marked = false;

  Future<McpGrant> call() async {
    final secret = this.secret;
    final access = switch (await workspace.mcp.load()) {
      Success(:final value) => value,
      Failure() => null,
    };
    if (access == null) {
      return const McpRefused('Verqis could not read its MCP settings.');
    }
    if (!access.enabled) {
      return const McpRefused(
        'MCP is off in Verqis: Settings, Application, MCP.',
      );
    }
    final token = mcpTokenFor(access, secret);
    if (token == null) {
      return McpRefused(
        secret == null || secret.isEmpty
            ? 'No token: $mcpTokenVariable names none. A token is issued in '
                  'Verqis: Settings, Application, MCP.'
            : 'The token in $mcpTokenVariable is not one Verqis issued, or '
                  'it was revoked.',
      );
    }
    if (!_marked) {
      _marked = true;
      // Only the mark, on the document as it is now, so a window write since the check stays.
      final moment = _now();
      final saved = await workspace.mcp.update(
        (current) => current.withTokenUsed(token.id, moment),
      );
      if (saved case Failure(:final failure)) {
        _logger.failure('The token was not marked used', failure);
      } else {
        await workspace.tellTheWindow();
      }
    }
    return McpGranted(token.level);
  }
}

McpToolResult _fromCli(CliResult result) => McpToolResult(
  result.lines.join('\n'),
  structured: result.data,
  isError: result.code != CliExit.ok,
);

List<McpTool> mcpTools(
  CliCommands commands, {
  List<McpTool> diagnostics = const [],
}) => [
  McpTool(
    name: 'get_status',
    title: 'Tunnel status',
    description:
        'What the tunnel is doing: state, server, pause, kill switch and the '
        'network under it.',
    level: McpLevel.read,
    readOnly: true,
    idempotent: true,
    run: (_) async => _fromCli(await commands.status()),
  ),
  McpTool(
    name: 'list_servers',
    title: 'Servers',
    description:
        'The servers with their numbers and protocols; the active one is '
        'marked. Addresses are hidden.',
    level: McpLevel.read,
    readOnly: true,
    idempotent: true,
    run: (_) async => _fromCli(await commands.list()),
  ),
  ...diagnostics,
  McpTool(
    name: CommandKind.connect.word,
    title: 'Connect',
    description:
        'Raises the tunnel. A server named by its name, id or number from '
        'list_servers becomes the active one; without it the active server '
        'is used. Answers once the session settles.',
    level: McpLevel.control,
    properties: const {
      'server': {
        'type': 'string',
        'description': 'Name, id or number from list_servers.',
      },
    },
    run: (arguments) async => _fromCli(
      await commands.connect(switch (arguments['server']) {
        final String server when server.trim().isNotEmpty => server.trim(),
        _ => null,
      }),
    ),
  ),
  McpTool(
    name: CommandKind.disconnect.word,
    title: 'Disconnect',
    description:
        'Takes the tunnel down. Traffic then goes past it unless the kill '
        'switch blocks it.',
    level: McpLevel.control,
    destructive: CommandKind.disconnect.lowersProtection,
    idempotent: true,
    run: (_) async => _fromCli(await commands.disconnect()),
  ),
  McpTool(
    name: 'pause',
    title: 'Pause',
    description: 'Takes the tunnel down for a while; it comes back by itself.',
    level: McpLevel.control,
    destructive: true,
    properties: const {
      'minutes': {'type': 'integer', 'minimum': 1, 'maximum': 1440},
    },
    required: const ['minutes'],
    run: (arguments) async => switch (arguments['minutes']) {
      final int minutes when minutes >= 1 && minutes <= 1440 => _fromCli(
        await commands.pause(Duration(minutes: minutes)),
      ),
      _ => const McpToolResult.error('minutes is a whole number, 1 to 1440'),
    },
  ),
  McpTool(
    name: 'resume',
    title: 'Resume',
    description: 'Raises the tunnel without waiting for the pause to end.',
    level: McpLevel.control,
    run: (_) async => _fromCli(await commands.resume()),
  ),
  McpTool(
    name: 'get_settings',
    title: 'Connection settings',
    description:
        'The connection settings an agent may change, with their values and '
        'what each may be. Most act on the next connection.',
    level: McpLevel.settings,
    readOnly: true,
    idempotent: true,
    run: (_) => _settings(commands.workspace),
  ),
  McpTool(
    name: 'set_setting',
    title: 'Change a setting',
    description:
        'Changes one setting from get_settings. It acts on the next '
        'connection.',
    level: McpLevel.settings,
    idempotent: true,
    properties: {
      'name': {
        'type': 'string',
        'enum': [for (final setting in consoleSettings) setting.name],
      },
      'value': const {'description': 'As get_settings describes it.'},
    },
    required: const ['name', 'value'],
    run: (arguments) => _setSetting(commands.workspace, arguments),
  ),
  McpTool(
    name: 'list_rules',
    title: 'Traffic rules',
    description:
        'Whether the traffic rules act, where everything else goes, and the '
        'rules themselves.',
    level: McpLevel.settings,
    readOnly: true,
    idempotent: true,
    run: (_) => _rules(commands.workspace),
  ),
  McpTool(
    name: 'set_rules',
    title: 'Switch the rules',
    description:
        'Turns the traffic rules on or off, or changes where everything no '
        'rule names goes.',
    level: McpLevel.settings,
    idempotent: true,
    properties: const {
      'enabled': {'type': 'boolean'},
      'defaultDirection': {
        'type': 'string',
        'enum': ['tunnel', 'bypass'],
      },
    },
    run: (arguments) => _setRules(commands.workspace, arguments),
  ),
  McpTool(
    name: 'add_rule',
    title: 'Add a rule',
    description:
        'Adds a traffic rule held to no protocol or port; such a rule of the '
        'same kind and value is replaced. '
        'Without a kind it is read as the console reads it: an address, '
        'otherwise a zone (the name and every subdomain).',
    level: McpLevel.settings,
    properties: {
      'value': const {'type': 'string'},
      'kind': {
        'type': 'string',
        'enum': [for (final kind in RuleKind.values) kind.name],
      },
      'direction': {
        'type': 'string',
        'enum': [for (final direction in RuleDirection.values) direction.name],
      },
    },
    required: const ['value', 'direction'],
    run: (arguments) => _addRule(commands.workspace, arguments),
  ),
  McpTool(
    name: 'remove_rule',
    title: 'Remove a rule',
    description:
        'Removes the rule with this value; a kind is needed only when rules '
        'of two kinds share it, and network or ports only when rules held to '
        'different protocols or ports do. Empty ports with no network name '
        'the rule held to neither.',
    level: McpLevel.settings,
    destructive: true,
    idempotent: true,
    properties: {
      'value': const {'type': 'string'},
      'kind': {
        'type': 'string',
        'enum': [for (final kind in RuleKind.values) kind.name],
      },
      'network': {
        'type': 'string',
        'enum': [for (final network in RuleNetwork.values) network.name],
      },
      'ports': const {'type': 'string'},
    },
    required: const ['value'],
    run: (arguments) => _removeRule(commands.workspace, arguments),
  ),
];

Future<McpToolResult> _settings(CliWorkspace workspace) async {
  final policy = await _policyOf(workspace);
  final preferences = MapPreferences(workspace.preferences.read());
  final settings = [
    for (final setting in consoleSettings)
      <String, Object?>{
        'name': setting.name,
        'value': setting.valueIn(preferences, policy ?? TrafficPolicy.empty),
        'description': setting.description,
        'schema': setting.schema,
      },
  ];
  return McpToolResult(
    [for (final setting in settings) '${setting['name']}: ${setting['value']}']
        .join('\n'),
    structured: <String, Object?>{'settings': settings},
  );
}

Future<McpToolResult> _setSetting(
  CliWorkspace workspace,
  Map<String, Object?> arguments,
) async {
  final setting = consoleSettingNamed(switch (arguments['name']) {
    final String name => name,
    _ => null,
  });
  if (setting == null) {
    return McpToolResult.error(
      'name is one of '
      '${[for (final setting in consoleSettings) setting.name].join(', ')}',
    );
  }
  return switch (await writeConsoleSetting(
    workspace,
    setting,
    arguments['value'],
  )) {
    ConsoleSettingWritten() => McpToolResult(
      '${setting.name} is now ${arguments['value']}; it acts on the next '
      'connection.',
    ),
    ConsoleSettingRefused(:final reason) => McpToolResult.error(reason),
    ConsoleSettingNotWritten() => McpToolResult.error(
      '${setting.name} could not be written.',
    ),
  };
}

Future<TrafficPolicy?> _policyOf(CliWorkspace workspace) async =>
    switch (await workspace.traffic.load()) {
      Success(:final value) => value,
      Failure() => null,
    };

/// [change] goes onto the policy as stored at the write, so an edit made in
/// the window since the read survives.
Future<McpToolResult> _editPolicy(
  CliWorkspace workspace,
  TrafficPolicy Function(TrafficPolicy policy) change,
  String Function(TrafficPolicy changed) said,
) async {
  switch (await workspace.traffic.update(change)) {
    case Failure():
      return const McpToolResult.error(
        'The traffic rules could not be written.',
      );
    case Success(:final value):
      await workspace.tellTheWindow();
      return McpToolResult(said(value));
  }
}

const McpToolResult _unreadable = McpToolResult.error(
  'The traffic rules could not be read.',
);

Future<McpToolResult> _rules(CliWorkspace workspace) async {
  final policy = await _policyOf(workspace);
  if (policy == null) return _unreadable;
  final rules = [
    for (final rule in policy.rules)
      <String, Object?>{
        'kind': rule.kind.name,
        'value': rule.value,
        'direction': rule.direction.name,
        'enabled': rule.enabled,
        'group': ?policy.groupOf(rule.groupId)?.name,
        'network': ?rule.flow?.network?.name,
        if (rule.flow?.portsText case final ports? when ports.isNotEmpty)
          'ports': ports,
      },
  ];
  return McpToolResult(
    [
      _whereTheRestGoes(policy),
      for (final rule in policy.rules)
        '${rule.enabled ? '' : '(off) '}${rule.kind.name} ${rule.value}'
            '${rule.flow == null ? '' : ' ${rule.flow?.label}'}'
            ' → ${rule.direction.name}',
    ].join('\n'),
    structured: <String, Object?>{
      'enabled': policy.rulesEnabled,
      'defaultDirection': policy.defaultDirection.name,
      'rules': rules,
    },
  );
}

Future<McpToolResult> _setRules(
  CliWorkspace workspace,
  Map<String, Object?> arguments,
) async {
  final policy = await _policyOf(workspace);
  if (policy == null) return _unreadable;
  final enabled = arguments['enabled'];
  final named = arguments['defaultDirection'];
  final direction = switch (named) {
    'tunnel' => RuleDirection.tunnel,
    'bypass' => RuleDirection.bypass,
    _ => null,
  };
  if ((enabled != null && enabled is! bool) ||
      (named != null && direction == null)) {
    return const McpToolResult.error(
      'enabled is true or false; defaultDirection is tunnel or bypass',
    );
  }
  return _editPolicy(
    workspace,
    (policy) => policy.copyWith(
      rulesEnabled: enabled is bool ? enabled : null,
      defaultDirection: direction,
    ),
    _whereTheRestGoes,
  );
}

String _whereTheRestGoes(TrafficPolicy policy) => policy.rulesEnabled
    ? 'Rules act; everything else goes ${policy.defaultInForce.name}.'
    : 'Rules are off, so everything goes ${policy.defaultInForce.name}; once '
          'they act, everything else goes ${policy.defaultDirection.name}.';

T? _named<T extends Enum>(List<T> values, Object? word) {
  for (final value in values) {
    if (value.name == word) return value;
  }
  return null;
}

Future<McpToolResult> _addRule(
  CliWorkspace workspace,
  Map<String, Object?> arguments,
) async {
  final policy = await _policyOf(workspace);
  if (policy == null) return _unreadable;
  final value = switch (arguments['value']) {
    final String value when value.trim().isNotEmpty => value.trim(),
    _ => null,
  };
  final direction = _named(RuleDirection.values, arguments['direction']);
  final kind = arguments['kind'] == null
      ? (value == null ? null : ruleKindTypedAs(value))
      : _named(RuleKind.values, arguments['kind']);
  if (value == null || direction == null || kind == null) {
    return const McpToolResult.error(
      'value is a non-empty string; direction and kind are from the schema',
    );
  }
  final rule = parseRule(kind: kind, value: value, direction: direction);
  if (rule == null) {
    return McpToolResult.error('$value is not a ${kind.name} rule');
  }
  return _editPolicy(
    workspace,
    (policy) => policy.withMergedRule(rule),
    (changed) =>
        'Added ${rule.kind.name} ${rule.value} → ${rule.direction.name}.'
        '${changed.rulesEnabled ? '' : ' The rules are off; set_rules turns them on.'}',
  );
}

Future<McpToolResult> _removeRule(
  CliWorkspace workspace,
  Map<String, Object?> arguments,
) async {
  final policy = await _policyOf(workspace);
  if (policy == null) return _unreadable;
  final value = arguments['value'];
  final kind = _named(RuleKind.values, arguments['kind']);
  final network = _named(RuleNetwork.values, arguments['network']);
  final ports = switch (arguments['ports']) {
    final String written => parseRulePorts(written),
    _ => null,
  };
  if ((arguments['network'] != null && network == null) ||
      (arguments['ports'] != null && (ports == null || !ports.isValid))) {
    return const McpToolResult.error(
      'network is tcp or udp; ports are numbers and ranges such as 443,6881-6889',
    );
  }
  final narrowed = network != null || ports != null;
  final asked = FlowCondition.of(
    network: network,
    ports: ports?.ranges ?? const [],
  );
  final matching = [
    for (final rule in policy.rules)
      if (value is String &&
          (kind == null || rule.kind == kind) &&
          (!narrowed || rule.flow == asked) &&
          rule.value == normalizeRuleValue(rule.kind, value))
        rule,
  ];
  if (matching.isEmpty) return McpToolResult.error('No rule is $value.');
  if (matching.map((rule) => rule.kind).toSet().length > 1) {
    return McpToolResult.error(
      'Rules of several kinds are $value; name the kind.',
    );
  }
  if (matching.map((rule) => rule.flow).toSet().length > 1) {
    return McpToolResult.error(
      'Rules held to different protocols or ports are $value; name the '
      'network and ports.',
    );
  }
  final removed = matching.first;
  return _editPolicy(
    workspace,
    (policy) => policy.withoutRules(matching.toSet()),
    (_) =>
        'Removed ${removed.kind.name} ${removed.value}'
        '${removed.flow == null ? '' : ' ${removed.flow?.label}'}.',
  );
}

/// Kept apart from [mcpTools] so the protocol tests need no service.
List<McpTool> mcpDiagnosticTools(ConsoleDiagnostics diagnostics) => [
  McpTool(
    name: 'run_network_check',
    title: 'Network check',
    description:
        'Walks the session step by step, as the Diagnostics screen does: the '
        'server answers, traffic leaves through it (asked of the server over '
        'SSH), names resolve, AmneziaDNS where the session asks it, the '
        'system proxy, whether the kill switch keeps the server out of reach '
        'past the tunnel, where WebRTC leaves, rule lists, and where a name '
        'goes when one is given. Takes up to twenty seconds.',
    level: McpLevel.read,
    readOnly: true,
    properties: const {
      'target': {
        'type': 'string',
        'description': 'A name, a link or an address to route.',
      },
    },
    run: (arguments) async {
      final typed = switch (arguments['target']) {
        final String target when target.trim().isNotEmpty => target.trim(),
        _ => null,
      };
      final target = typed == null ? null : routeTargetOf(typed);
      if (typed != null && target == null) {
        return McpToolResult.error('$typed is neither a name nor an address');
      }
      final check = await diagnostics.networkCheck(target);
      return McpToolResult(
        check.text,
        structured: <String, Object?>{
          'server': _step(check.server?.name, check.server?.verdict),
          'exit': _step(check.exit?.name, check.exit?.verdict),
          'names': _step(check.names?.name, check.names?.verdict),
          if (check.amneziaDns?.outcome != AmneziaDnsOutcome.notUsed)
            'amneziaDns': _step(
              check.amneziaDns?.outcome.name,
              check.amneziaDnsVerdict,
            ),
          if (check.udp != UdpCheck.notUsed)
            'udp': _step(check.udp?.name, check.udp?.verdict),
          'systemProxy': _step(check.proxy?.name, check.proxy?.verdict),
          if (check.killSwitch != KillSwitchCheck.unsupported)
            'killSwitch': _step(
              check.killSwitch?.name,
              check.killSwitch?.verdict,
            ),
          'webRtc': _step(check.webRtc?.name, check.webRtc?.verdict),
          'ruleLists': _step(null, check.listsVerdict),
          'route': _step(null, check.route?.verdict),
        },
      );
    },
  ),
  McpTool(
    name: 'explain_route',
    title: 'Where an address goes',
    description:
        'Asks the running engine where a name or an address goes and why: '
        'the rule, the default, the server address or the local network.',
    level: McpLevel.read,
    readOnly: true,
    idempotent: true,
    properties: const {
      'target': {'type': 'string'},
    },
    required: const ['target'],
    run: (arguments) async {
      final target = switch (arguments['target']) {
        final String typed => routeTargetOf(typed.trim()),
        _ => null,
      };
      if (target == null) {
        return const McpToolResult.error('target is a name or an address');
      }
      final report = await diagnostics.explain(target);
      if (report == null) {
        return const McpToolResult.error('No tunnel is up to ask.');
      }
      final findings = [
        for (final finding in report.findings)
          <String, Object?>{
            'address': ?switch (finding.verdict.address) {
              final String address => redactSensitive(address),
              null => null,
            },
            'direction': finding.verdict.direction.name,
            'reason': finding.verdict.reason.name,
            'ruleKind': ?finding.verdict.ruleKind?.name,
            'ruleValue': ?finding.verdict.ruleValue,
            'group': ?finding.groupName,
          },
      ];
      return McpToolResult(
        NetworkCheck.describeRoute(report),
        structured: <String, Object?>{
          'unresolved': report.unresolved,
          'findings': findings,
        },
      );
    },
  ),
  McpTool(
    name: 'get_diagnostics_snapshot',
    title: 'Diagnostics snapshot',
    description:
        'The snapshot the Diagnostics screen collects: versions, the service '
        'and its driver, adapters, routes, filters, the kill switch, DNS, the '
        'policy and the log tails, with addresses and keys replaced by tags.',
    level: McpLevel.read,
    readOnly: true,
    run: (_) async => McpToolResult(await diagnostics.snapshot()),
  ),
];

Map<String, Object?> _step(String? result, CheckVerdict? verdict) =>
    <String, Object?>{'result': ?result, 'verdict': ?verdict?.name};

import '../../core/result.dart';
import '../../domain/traffic/traffic_policy.dart';
import '../../domain/traffic/traffic_policy_edits.dart';
import '../../domain/traffic/traffic_rule.dart';
import '../console_settings.dart';
import 'app.dart';
import 'screen.dart';
import 'terminal.dart';
import 'text.dart';

final class TuiRulesScreen extends TuiScreen {
  TuiRulesScreen(this.app);

  final TuiApp app;

  TrafficPolicy _policy = TrafficPolicy.empty;

  static const int _firstRule = 3;

  @override
  String get title => app.strings.screenSiteSplit;

  @override
  List<TuiRow> get rows => <TuiRow>[
    TuiRow(
      app.strings.screenSiteSplit,
      value: _policy.rulesEnabled
          ? green(app.strings.commonOn)
          : dim(app.strings.commonOff),
    ),
    TuiRow(
      app.strings.ruleDirection,
      value: _directionWord(_policy.defaultDirection),
    ),
    TuiRow.blank,
    if (_policy.rules.isEmpty)
      TuiRow.text(dim(app.strings.commonNothingFound))
    else
      for (final rule in _policy.rules)
        TuiRow(
          '${rule.enabled ? '●' : '○'} ${rule.value}',
          value:
              '${dim(_kindWord(rule.kind))}  '
              '${rule.flow == null ? '' : '${rule.flow?.label}  '}'
              '${_directionWord(rule.direction)}',
        ),
  ];

  @override
  List<String> get hints => <String>[
    '[↵] ${app.strings.cliChange}',
    '[a] ${app.strings.commonAdd}',
    '[d] ${app.strings.commonDelete}',
    '[←] ${app.strings.commonClose}',
  ];

  @override
  Future<void> load() async {
    final loaded = await app.workspace.traffic.load();
    if (loaded case Success(:final value)) _policy = value;
  }

  @override
  Future<TuiOutcome> press(TuiPress press) async {
    if (press.key == TuiKey.enter) {
      await _activate();
      return TuiOutcome.stay;
    }
    switch (press.code) {
      case VirtualKey.a:
        await _add();
      case VirtualKey.d:
        await _remove();
    }
    return TuiOutcome.stay;
  }

  Future<void> _activate() async {
    switch (cursor) {
      case 0:
        final enabled = !_policy.rulesEnabled;
        await _save((policy) => policy.copyWith(rulesEnabled: enabled));
      case 1:
        final direction = _nextDirection(_policy.defaultDirection);
        await _save((policy) => policy.copyWith(defaultDirection: direction));
      default:
        final rule = _highlighted;
        if (rule == null) return;
        await _save(
          (policy) => policy
              .withoutRule(rule)
              .withRule(rule.copyWith(enabled: !rule.enabled)),
        );
    }
  }

  /// Two prompts, since a console has one line to type into.
  Future<void> _add() async {
    final typed = await app.ask(app.strings.ruleKindDomainExample);
    if (typed == null || typed.isEmpty) return;
    final kind = ruleKindTypedAs(typed);
    final rule = parseRule(
      kind: kind,
      value: typed,
      direction: _policy.defaultDirection == RuleDirection.tunnel
          ? RuleDirection.bypass
          : RuleDirection.tunnel,
    );
    if (rule == null) {
      app.say(red(typed));
      return;
    }
    if (await _save((policy) => policy.withMergedRule(rule))) {
      app.say('${_kindWord(rule.kind)}: ${rule.value}');
    }
  }

  Future<void> _remove() async {
    final rule = _highlighted;
    if (rule == null) return;
    if (!await app.confirm('${app.strings.commonDelete} ${rule.value}')) return;
    await _save((policy) => policy.withoutRule(rule));
  }

  TrafficRule? get _highlighted {
    final index = cursor - _firstRule;
    if (index < 0 || index >= _policy.rules.length) return null;
    return _policy.rules[index];
  }

  /// [change] goes onto the policy on disk, which the window edits too. The
  /// screen shows what was written, or what stayed when nothing was.
  Future<bool> _save(
    TrafficPolicy Function(TrafficPolicy policy) change,
  ) async {
    switch (await app.workspace.traffic.update(change)) {
      case Success(:final value):
        _policy = value;
        await app.workspace.tellTheWindow();
        return true;
      case Failure():
        await load();
        app.say(red(app.strings.failureStorageWriteFailed));
        return false;
    }
  }

  RuleDirection _nextDirection(RuleDirection current) =>
      current == RuleDirection.tunnel
      ? RuleDirection.bypass
      : RuleDirection.tunnel;

  String _kindWord(RuleKind kind) => switch (kind) {
    RuleKind.ip => app.strings.ruleKindIp,
    RuleKind.domain => app.strings.ruleKindDomain,
    RuleKind.zone => app.strings.ruleKindZone,
    RuleKind.regex => app.strings.ruleKindRegex,
    _ => kind.name,
  };

  String _directionWord(RuleDirection direction) => switch (direction) {
    RuleDirection.tunnel => app.strings.ruleDirectionTunnel,
    RuleDirection.bypass => app.strings.ruleDirectionBypass,
    RuleDirection.bypassDpi => app.strings.ruleDirectionBypassDpi,
    RuleDirection.block => red(app.strings.ruleDirectionBlock),
  };
}

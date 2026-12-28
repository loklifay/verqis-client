import '../../data/desktop/service_protocol.dart';
import 'app.dart';
import 'screen.dart';
import 'terminal.dart';
import 'text.dart';

/// Already redacted by the service.
final class TuiLogsScreen extends TuiScreen {
  TuiLogsScreen(this.app);

  final TuiApp app;

  List<String> _lines = const <String>[];

  @override
  String get title => app.strings.screenLogging;

  @override
  List<TuiRow> get rows => _lines.isEmpty
      ? <TuiRow>[TuiRow.text(dim(app.strings.commonNothingFound))]
      // Selectable, since the view scrolls by following the cursor.
      : <TuiRow>[for (final line in _lines) TuiRow(line)];

  @override
  List<String> get hints => <String>[
    '[r] ${app.strings.commonRetry}',
    '[←] ${app.strings.commonClose}',
  ];

  @override
  Future<void> load() async {
    try {
      final answer = await app.workspace.service.call(
        ServiceProtocol.methodLog,
      );
      _lines = app.commands.privacy.logLines(<String>[
        for (final line in answer['lines'] as List<Object?>? ?? const [])
          if (line is String) line,
      ]);
    } on Object {
      _lines = <String>[app.strings.failureTunnelServiceUnavailable];
    }
    moveTo(_lines.length);
  }

  @override
  Future<TuiOutcome> press(TuiPress press) async {
    if (press.code == VirtualKey.r) await load();
    return TuiOutcome.stay;
  }
}

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/domain/diagnostics/install_run.dart';

void main() {
  final started = DateTime.utc(2026, 12, 10, 9, 7, 11);

  test('a run that went through is done', () {
    expect(
      diagnosticsInstallRow(
        InstallRun(
          started: started,
          version: '26.12.801',
          action: 'Install',
          result: '0x0',
          exit: '0x0',
          restart: 'None',
        ),
      ),
      '  2026-12-10 09:07:11 UTC  Install 26.12.801: done',
    );
  });

  test('a failed run names the package and an error that differs', () {
    expect(
      diagnosticsInstallRow(
        InstallRun(
          started: started,
          action: 'Install',
          version: '26.12.801',
          result: '0x80070643',
          failedPackage: 'VerqisPackage',
          error: '0x80070005',
        ),
      ),
      '  2026-12-10 09:07:11 UTC  Install 26.12.801: '
      'failed 0x80070643 in VerqisPackage error 0x80070005',
    );
  });

  test('a run that never applied says how it left', () {
    expect(
      diagnosticsInstallRow(InstallRun(started: started, exit: '0x800704c7')),
      '  2026-12-10 09:07:11 UTC  run: stopped before applying, exit 0x800704c7',
    );
    expect(
      diagnosticsInstallRow(InstallRun(started: started)),
      '  2026-12-10 09:07:11 UTC  run: did not finish',
    );
  });

  test('a restart the run asked for is named', () {
    expect(
      diagnosticsInstallRow(
        InstallRun(started: started, result: '0x0', restart: 'Required'),
      ),
      '  2026-12-10 09:07:11 UTC  run: done, restart Required',
    );
  });
}

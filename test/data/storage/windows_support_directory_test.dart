import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/data/storage/windows_support_directory.dart';

/// `path_provider_windows` builds the data directory from these two values,
/// the console binary takes them from the constants.
void main() {
  late String resource;

  setUpAll(() {
    resource = File('windows/runner/Runner.rc').readAsStringSync();
  });

  test('the company is the one the runner declares', () {
    expect(resource, contains('VALUE "CompanyName", "$windowsCompanyName"'));
  });

  test('the product is the one the runner declares', () {
    expect(resource, contains('VALUE "ProductName", "$windowsProductName"'));
  });
}

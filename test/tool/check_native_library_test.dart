import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';

import '../../tool/check_native_library.dart';

void main() {
  Archive aarOf(List<String> entries) {
    final Archive aar = Archive();
    for (final String entry in entries) {
      aar.addFile(ArchiveFile.noData(entry));
    }
    return aar;
  }

  final Map<String, Set<String>> engines = librariesByAbi(
    aarOf(<String>[
      'classes.jar',
      'proguard.txt',
      'jni/arm64-v8a/libgojni.so',
      'jni/armeabi-v7a/libgojni.so',
    ]),
  );

  test('the libraries are read by ABI under the name loadLibrary takes', () {
    expect(engines, <String, Set<String>>{
      'arm64-v8a': <String>{'gojni'},
      'armeabi-v7a': <String>{'gojni'},
    });
  });

  test('the name comes out of the constant EngineLibrary loads', () {
    expect(
      loadedLibrary(
        'object EngineLibrary {\n    const val ENGINES = "gojni"\n}',
      ),
      'gojni',
    );
    expect(loadedLibrary('System.loadLibrary("gojni")'), isNull);
  });

  test('a library every ABI carries passes', () {
    expect(libraryComplaints('gojni', engines), isEmpty);
  });

  test('a name from before the artifacts became one fails for every ABI', () {
    final List<String> complaints = libraryComplaints('awgrouter', engines);
    expect(complaints, hasLength(2));
    expect(complaints.first, contains('libawgrouter.so'));
    expect(complaints.first, contains('libgojni.so'));
  });

  test('an ABI without the library fails on its own', () {
    final List<String> complaints = libraryComplaints(
      'gojni',
      librariesByAbi(
        aarOf(<String>[
          'jni/arm64-v8a/libgojni.so',
          'jni/armeabi-v7a/libother.so',
        ]),
      ),
    );
    expect(complaints, hasLength(1));
    expect(complaints.single, contains('jni/armeabi-v7a/'));
  });

  test('an ABI missing altogether fails', () {
    expect(
      libraryComplaints(
        'gojni',
        librariesByAbi(aarOf(<String>['jni/arm64-v8a/libgojni.so'])),
      ),
      [contains('jni/armeabi-v7a/')],
    );
  });

  test('a library nothing loads fails', () {
    expect(
      libraryComplaints(
        'gojni',
        librariesByAbi(
          aarOf(<String>[
            'jni/arm64-v8a/libgojni.so',
            'jni/arm64-v8a/libother.so',
            'jni/armeabi-v7a/libgojni.so',
            'jni/x86_64/libgojni.so',
          ]),
        ),
      ),
      [
        contains('jni/arm64-v8a/libother.so'),
        contains('jni/x86_64/libgojni.so'),
      ],
    );
  });

  test('an artifact without native libraries fails for every ABI', () {
    expect(
      libraryComplaints('gojni', librariesByAbi(aarOf(<String>[]))),
      everyElement(contains('no library')),
    );
    expect(
      libraryComplaints('gojni', librariesByAbi(aarOf(<String>[]))),
      hasLength(2),
    );
  });
}

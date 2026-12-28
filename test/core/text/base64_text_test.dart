import 'package:flutter_test/flutter_test.dart';
import 'package:verqis_client/core/text/base64_text.dart';

void main() {
  group('base64 text', () {
    test('both alphabets read alike, with the padding or without it', () {
      expect(base64Text('YWVzLTI1Ni1nY206cGFzczE='), 'aes-256-gcm:pass1');
      expect(base64Text('YWVzLTI1Ni1nY206cGFzczE'), 'aes-256-gcm:pass1');
      expect(base64Text('Pz8_'), '???');
      expect(base64Text('Pz8/'), '???');
    });

    test('padding escaped in a link reads as padding', () {
      expect(base64Text('YWVzLTI1Ni1nY206cGFzczE%3D'), 'aes-256-gcm:pass1');
      expect(base64Text('YWVzLTEyOC1nY206dGVzdA%3d%3d'), 'aes-128-gcm:test');
    });

    test('line breaks inside the text are dropped', () {
      expect(base64Text('YWVzLTI1\r\nNi1nY206\ncGFzczE='), 'aes-256-gcm:pass1');
    });

    test('what is not base64 of UTF-8 text is null', () {
      expect(base64Text('not base64!'), isNull);
      expect(base64Text('/w=='), isNull);
    });
  });
}

import 'package:verqis_client/data/config/awg_tags.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a chain reads back as the tags it is made of', () {
    final tags = parseAwgTags('<b 0xf1a2><r 12><rd 4><rc 8><t>');

    expect(tags, hasLength(5));
    expect(tags!.first, isA<AwgStaticBytes>());
    expect((tags.first as AwgStaticBytes).bytes, const [0xf1, 0xa2]);
    expect(tags[1], isA<AwgRandomBytes>());
    expect(tags[2], isA<AwgRandomDigits>());
    expect(tags[3], isA<AwgRandomChars>());
    expect(tags.last, isA<AwgTimestamp>());
  });

  test('an empty parameter is an empty chain, not a broken one', () {
    expect(parseAwgTags(''), isEmpty);
    expect(parseAwgTags('   '), isEmpty);
  });

  test('anything that is not a chain of tags is refused', () {
    expect(parseAwgTags('hello'), isNull);
    expect(parseAwgTags('<b 0xf>'), isNull, reason: 'half a byte');
    expect(parseAwgTags('<r>'), isNull, reason: 'no size');
    expect(parseAwgTags('<b 0xff> <t>'), isNull, reason: 'a space between');
  });

  test('formatting a chain gives back what parsed it', () {
    const chain = '<b 0xdeadbeef><r 24><t>';

    expect(formatAwgTags(parseAwgTags(chain)!), chain);
  });

  test('the size of a chain is exact', () {
    expect(awgTagsSize(parseAwgTags('<b 0xdeadbeef><r 24><t>')!), 4 + 24 + 4);
    expect(awgTagsSize(parseAwgTags('<rd 10><rc 6>')!), 16);
  });
}

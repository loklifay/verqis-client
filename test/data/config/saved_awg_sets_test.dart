import 'package:verqis_client/data/config/config_keys.dart';
import 'package:verqis_client/data/config/saved_awg_sets.dart';
import 'package:flutter_test/flutter_test.dart';

const Map<String, Object?> _set = <String, Object?>{
  ConfigKeys.junkPacketCount: '7',
  ConfigKeys.junkPacketMinSize: '16',
  ConfigKeys.rekeyAfterTime: '1800-3400',
};

void main() {
  test('a set is kept under the name it was given', () {
    final kept = SavedAwgSets.empty.saved('home', _set);

    expect(kept.sets, hasLength(1));
    expect(kept.sets.single.name, 'home');
    expect(kept.sets.single.settings[ConfigKeys.junkPacketCount], '7');
  });

  test('the same name twice is one row, not two', () {
    final kept = SavedAwgSets.empty.saved('home', _set).saved('home', const {
      ConfigKeys.junkPacketCount: '9',
    });

    expect(kept.sets, hasLength(1));
    expect(kept.sets.single.settings[ConfigKeys.junkPacketCount], '9');
  });

  test('the newest is first', () {
    final kept = SavedAwgSets.empty.saved('one', _set).saved('two', _set);

    expect([for (final entry in kept.sets) entry.name], ['two', 'one']);
  });

  test('only the obfuscation is kept, and a copy of it', () {
    final editable = <String, Object?>{..._set, ConfigKeys.port: '55424'};
    final kept = SavedAwgSets.empty.saved('home', editable);
    editable[ConfigKeys.junkPacketCount] = '1';

    expect(kept.sets.single.settings.containsKey(ConfigKeys.port), isFalse);
    expect(
      kept.sets.single.settings[ConfigKeys.junkPacketCount],
      '7',
      reason: 'the map handed in belongs to a screen that goes on editing it',
    );
  });

  test('forgetting one leaves the rest', () {
    final kept = SavedAwgSets.empty
        .saved('one', _set)
        .saved('two', _set)
        .removed('one');

    expect([for (final entry in kept.sets) entry.name], ['two']);
  });

  test('a round trip through the document changes nothing', () {
    final kept = SavedAwgSets.empty.saved('home', _set).saved('work', _set);
    final read = SavedAwgSets.fromJson(kept.toJson());

    expect([for (final entry in read.sets) entry.name], ['work', 'home']);
    expect(read.sets.first.settings, kept.sets.first.settings);
  });

  test('a document written by something else is read as empty', () {
    expect(SavedAwgSets.fromJson(null).isEmpty, isTrue);
    expect(SavedAwgSets.fromJson('nonsense').isEmpty, isTrue);
    expect(SavedAwgSets.fromJson(const [<String, Object?>{}]).isEmpty, isTrue);
  });
}

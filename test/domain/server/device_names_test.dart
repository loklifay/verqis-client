import 'package:verqis_client/domain/server/device_names.dart';
import 'package:flutter_test/flutter_test.dart';

DeviceNameSource _access(String name, [String? deviceName]) =>
    (accessName: name, deviceName: deviceName);

void main() {
  group('the label of an access name', () {
    test('a latin name is itself, lowercased', () {
      expect(deviceLabel('NAS'), 'nas');
    });

    test('spaces and punctuation become one hyphen', () {
      expect(deviceLabel('Home  NAS / 2'), 'home-nas-2');
    });

    test('a name in another script becomes punycode', () {
      final label = deviceLabel('Ноутбук');

      expect(label, startsWith('xn--'));
      expect(displayDeviceName('$label.$deviceZone'), 'ноутбук.internal');
    });

    test('a name of nothing but punctuation has no label', () {
      expect(deviceLabel('«...»'), isNull);
    });

    test('a name longer than a host label carries has none', () {
      expect(deviceLabel('Ноутбук' * 20), isNull);
    });
  });

  group('the names of one server', () {
    test('an access answers to its name under the zone', () {
      final names = DeviceNames.of({
        'peer-1': _access('Ноутбук'),
        'peer-2': _access('NAS'),
      });

      expect(names['peer-2'], isA<NamedDevice>());
      expect((names['peer-2'] as NamedDevice).name, 'nas.internal');
      expect(names.named.keys, ['peer-1', 'peer-2']);
    });

    test('a name outside latin answers to a latin one as well', () {
      final names = DeviceNames.of({'peer-1': _access('Ноутбук')});
      final naming = names['peer-1'] as NamedDevice;

      expect(displayDeviceName(naming.name), 'ноутбук.internal');
      expect(naming.alias, 'noutbuk.internal');
      expect(names.named['peer-1'], [naming.name, 'noutbuk.internal']);
    });

    test('a latin name needs no second one', () {
      expect(
        (DeviceNames.of({'peer-1': _access('NAS')})['peer-1'] as NamedDevice)
            .alias,
        isNull,
      );
    });

    test('a latin name somebody typed outranks one made up for another', () {
      final names = DeviceNames.of({
        'peer-1': _access('Ноутбук'),
        'peer-2': _access('noutbuk'),
      });

      expect((names['peer-1'] as NamedDevice).alias, isNull);
      expect((names['peer-2'] as NamedDevice).name, 'noutbuk.internal');
    });

    test('one latin name made for two devices is made for neither', () {
      final names = DeviceNames.of({
        'peer-1': _access('Ёжик'),
        'peer-2': _access('Ежик'),
      });

      expect((names['peer-1'] as NamedDevice).alias, isNull);
      expect((names['peer-2'] as NamedDevice).alias, isNull);
      expect(names.named['peer-1'], hasLength(1));
    });

    test('two accesses reducing to one label get neither the name', () {
      final names = DeviceNames.of({
        'peer-1': _access('Home NAS'),
        'peer-2': _access('home  nas'),
        'peer-3': _access('Laptop'),
      });

      expect(
        (names['peer-1'] as UnnamedDevice).issue,
        DeviceNameIssue.ambiguous,
      );
      expect(
        (names['peer-2'] as UnnamedDevice).issue,
        DeviceNameIssue.ambiguous,
      );
      expect(names.named, {
        'peer-3': ['laptop.internal'],
      });
    });

    test('an access whose name reduces to nothing is told why', () {
      final names = DeviceNames.of({'peer-1': _access('---')});

      expect(
        (names['peer-1'] as UnnamedDevice).issue,
        DeviceNameIssue.unnameable,
      );
      expect(names.named, isEmpty);
    });

    test('an id nobody issued has no name', () {
      expect(DeviceNames.empty['peer-1'], isA<UnnamedDevice>());
    });
  });

  group('a name chosen for the tunnel', () {
    test('replaces the one the name of the access would give', () {
      final names = DeviceNames.of({
        'peer-1': _access('Ноутбук (Win11)', 'notebook'),
      });

      expect(names.named['peer-1'], ['notebook.internal']);
    });

    test('goes the same way as any other name', () {
      final naming =
          DeviceNames.of({'peer-1': _access('Laptop', 'Ноутбук')})['peer-1']
              as NamedDevice;

      expect(displayDeviceName(naming.name), 'ноутбук.internal');
      expect(naming.alias, 'noutbuk.internal');
    });

    test('blank or spaces mean the name of the access', () {
      final names = DeviceNames.of({'peer-1': _access('Laptop', '  ')});

      expect(names.named['peer-1'], ['laptop.internal']);
    });

    test('takes the name from an access that only reduced to it', () {
      final names = DeviceNames.of({
        'peer-1': _access('Ноутбук', 'nas'),
        'peer-2': _access('NAS'),
      });

      expect(names.named['peer-1'], ['nas.internal']);
      expect(
        (names['peer-2'] as UnnamedDevice).issue,
        DeviceNameIssue.ambiguous,
      );
    });

    test('chosen twice is chosen by neither', () {
      final names = DeviceNames.of({
        'peer-1': _access('Ноутбук', 'nas'),
        'peer-2': _access('Телефон', 'NAS'),
      });

      expect(names.named, isEmpty);
    });
  });

  group('renaming into a name that is taken', () {
    final names = DeviceNames.of({
      'peer-1': _access('Ноутбук'),
      'peer-2': _access('NAS'),
      'peer-3': _access('Телефон', 'phone'),
    });

    test('another access holding the label refuses the rename', () {
      expect(names.isTaken('nas', clientId: 'peer-1'), isTrue);
    });

    test('the access already holding it may keep it', () {
      expect(names.isTaken('NAS', clientId: 'peer-2'), isFalse);
    });

    test('a name that reduces to nothing collides with nobody', () {
      expect(names.isTaken('...', clientId: 'peer-1'), isFalse);
    });

    test('a name chosen for the tunnel outranks a reduced one', () {
      expect(names.isTaken('nas', clientId: 'peer-1', chosen: true), isFalse);
    });

    test('a name chosen twice is still refused', () {
      expect(names.isTaken('phone', clientId: 'peer-1', chosen: true), isTrue);
    });
  });
}

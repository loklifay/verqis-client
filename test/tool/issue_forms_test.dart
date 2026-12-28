import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  // GitHub leaves out a form it cannot read and tells nobody.
  test('every form of an issue or a discussion can be read', () {
    final forms = <File>[
      for (final directory in ['ISSUE_TEMPLATE', 'DISCUSSION_TEMPLATE'])
        for (final file in Directory('.github/$directory').listSync())
          if (file is File && !file.path.endsWith('config.yml')) file,
    ];
    expect(forms, isNotEmpty);

    for (final file in forms) {
      final document = loadYaml(file.readAsStringSync());
      final fields = <YamlMap>[
        if (document case {'body': final YamlList body})
          for (final field in body)
            if (field case final YamlMap map)
              if (map['type'] != 'markdown') map,
      ];
      expect(fields, isNotEmpty, reason: file.path);

      final ids = fields.map((field) => field['id']);
      expect(ids.toSet(), hasLength(fields.length), reason: file.path);
      expect(
        fields.map(
          (field) => switch (field) {
            {'attributes': {'label': final String label}} => label,
            _ => '',
          },
        ),
        everyElement(isNotEmpty),
        reason: file.path,
      );
    }
  });
}

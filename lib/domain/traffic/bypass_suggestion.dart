/// Why an application looks like a domestic service that misbehaves from an
/// address abroad. A suggestion only: the list errs both ways, so nothing
/// reaches the policy unless a person ticks it.
enum BypassSignal { domesticPackage, domesticStore }

const List<String> _domesticPackagePrefixes = <String>[
  'ru.',
  'com.yandex.',
  'com.vkontakte.',
  'com.avito.',
  'com.wildberries.',
  'com.idamob.tinkoff.',
];

const Set<String> _domesticStores = <String>{'ru.vk.store'};

Set<BypassSignal> bypassSignalsOf(String packageName, {String? installer}) =>
    <BypassSignal>{
      if (_domesticPackagePrefixes.any(packageName.startsWith))
        BypassSignal.domesticPackage,
      if (_domesticStores.contains(installer)) BypassSignal.domesticStore,
    };

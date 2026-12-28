// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';
import 'string_tables.dart';

// ignore_for_file: type=lint

/// The translations for Ukrainian (`uk`).
class AppLocalizationsUk extends AppLocalizations {
  AppLocalizationsUk(MessageTable messages, [String locale = 'uk'])
    : super(locale, messages);

  @override
  String fallbackScopeReach(int ways, int servers) {
    String _temp0 = intl.Intl.pluralLogic(
      ways,
      locale: localeName,
      other: '$ways входу',
      many: '$ways входів',
      few: '$ways входи',
      one: '$ways вхід',
    );
    return '$_temp0, серверів: $servers';
  }

  @override
  String serverGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count сервера',
      many: '$count серверів',
      few: '$count сервери',
      one: '$count сервер',
    );
    return '$_temp0';
  }

  @override
  String serversRemovedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Видалено $count сервера',
      many: 'Видалено $count серверів',
      few: 'Видалено $count сервери',
      one: 'Видалено $count сервер',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeReissue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Уже видано доступів: $count. Вони працюватимуть як є; щоб зміна до них дійшла, видайте їх заново.',
      zero: 'Доступів ще не видавали, перевипускати нічого.',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeIpv6PerAccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Уже видано доступів: $count. Вони й далі працюватимуть через IPv4. Адресу дає кнопка «Додати IPv6» у картці доступу, а доступ, чийого файлу на цьому пристрої немає, треба видати заново.',
      zero: 'Доступів ще не видавали.',
    );
    return '$_temp0';
  }

  @override
  String patchWarpAnswersCaught(String region, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count адреси',
      many: '$count адрес',
      few: '$count адреси',
      one: '$count адреса',
    );
    return 'WARP відповідає · $region · $_temp0';
  }

  @override
  String serverPatchIsolated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ізольовано $count доступу',
      many: 'Ізольовано $count доступів',
      few: 'Ізольовано $count доступи',
      one: 'Ізольовано $count доступ',
      zero: 'Нічого не ізольовано',
    );
    return '$_temp0';
  }

  @override
  String portRangeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count порту',
      many: '$count портів',
      few: '$count порти',
      one: '$count порт',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingHops(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count стрибка',
      many: '$count стрибків',
      few: '$count стрибки',
      one: '$count стрибок',
      zero: 'Стрибків поки немає',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingReverts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count повернення',
      many: '$count повернень',
      few: '$count повернення',
      one: '$count повернення',
    );
    return '$_temp0';
  }

  @override
  String importServersAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Додано $count сервера',
      many: 'Додано $count серверів',
      few: 'Додано $count сервери',
      one: 'Додано $count сервер',
    );
    return '$_temp0';
  }

  @override
  String subscriptionDaysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ще $count дня',
      many: 'Ще $count днів',
      few: 'Ще $count дні',
      one: 'Ще $count день',
    );
    return '$_temp0';
  }

  @override
  String subscriptionIntervalHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'Кожні $hours години',
      many: 'Кожні $hours годин',
      few: 'Кожні $hours години',
      one: 'Кожну $hours годину',
    );
    return '$_temp0';
  }

  @override
  String subscriptionSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Пропущено $count сервера: не підтримуються',
      many: 'Пропущено $count серверів: не підтримуються',
      few: 'Пропущено $count сервери: не підтримуються',
      one: 'Пропущено $count сервер: не підтримується',
    );
    return '$_temp0';
  }

  @override
  String momentMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count хвилини тому',
      many: '$count хвилин тому',
      few: '$count хвилини тому',
      one: '$count хвилину тому',
    );
    return '$_temp0';
  }

  @override
  String momentHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count години тому',
      many: '$count годин тому',
      few: '$count години тому',
      one: '$count годину тому',
    );
    return '$_temp0';
  }

  @override
  String momentDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count дня тому',
      many: '$count днів тому',
      few: '$count дні тому',
      one: '$count день тому',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresIn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Спливає за $count дня',
      many: 'Спливає за $count днів',
      few: 'Спливає за $count дні',
      one: 'Спливає за $count день',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresInHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Спливає за $count години',
      many: 'Спливає за $count годин',
      few: 'Спливає за $count години',
      one: 'Спливає за $count годину',
    );
    return '$_temp0';
  }

  @override
  String serverPatchDeadlines(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Доступів зі строком: $count',
      zero: 'Жоден доступ не має строку',
    );
    return '$_temp0';
  }

  @override
  String backupRestoredSkippedLaterFormat(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Пропущено $count сервера: потрібна новіша версія застосунку',
      many: 'Пропущено $count серверів: потрібна новіша версія застосунку',
      few: 'Пропущено $count сервери: потрібна новіша версія застосунку',
      one: 'Пропущено $count сервер: потрібна новіша версія застосунку',
    );
    return '$_temp0';
  }

  @override
  String loggingSearchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count рядка',
      many: '$count рядків',
      few: '$count рядки',
      one: '$count рядок',
    );
    return '$_temp0';
  }

  @override
  String appGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count застосунку',
      many: '$count застосунків',
      few: '$count застосунки',
      one: '$count застосунок',
    );
    return '$_temp0';
  }

  @override
  String appSplitFolderPrograms(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count програми в теці',
      many: '$count програм у теці',
      few: '$count програми в теці',
      one: '$count програма в теці',
    );
    return '$_temp0';
  }

  @override
  String appSplitRemovedApps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count вибраних застосунки більше не встановлені, їх прибрано зі списку',
      many:
          '$count вибраних застосунків більше не встановлені, їх прибрано зі списку',
      few:
          '$count вибраних застосунки більше не встановлені, їх прибрано зі списку',
      one:
          '$count вибраний застосунок більше не встановлено, його прибрано зі списку',
    );
    return '$_temp0';
  }

  @override
  String appSplitMissingApps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count вибраних застосунків зараз не встановлено. Список їх зберігає: оновлення встановить їх знову за мить.',
      few:
          '$count вибрані застосунки зараз не встановлено. Список їх зберігає: оновлення встановить їх знову за мить.',
      one:
          '$count вибраний застосунок зараз не встановлено. Список його зберігає: оновлення встановить його знову за мить.',
    );
    return '$_temp0';
  }

  @override
  String appListImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'У файлі $count застосунку.',
      many: 'У файлі $count застосунків.',
      few: 'У файлі $count застосунки.',
      one: 'У файлі $count застосунок.',
    );
    return '$_temp0';
  }

  @override
  String appListImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Імпортовано $count застосунку',
      many: 'Імпортовано $count застосунків',
      few: 'Імпортовано $count застосунки',
      one: 'Імпортовано $count застосунок',
    );
    return '$_temp0';
  }

  @override
  String appListImportOtherPlatform(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'У файлі вибір іншої платформи: $count запису, які тут нічого не означають.',
      many:
          'У файлі вибір іншої платформи: $count записів, які тут нічого не означають.',
      few:
          'У файлі вибір іншої платформи: $count записи, які тут нічого не означають.',
      one:
          'У файлі вибір іншої платформи: $count запис, який тут нічого не означає.',
    );
    return '$_temp0';
  }

  @override
  String appListMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count з них тут не знайдено, і їх не буде додано:',
      many: '$count з них тут не знайдено, і їх не буде додано:',
      few: '$count з них тут не знайдено, і їх не буде додано:',
      one: '$count з них тут не знайдено, і його не буде додано:',
    );
    return '$_temp0';
  }

  @override
  String appListUnreachable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count з них лежать на носії, якого зараз немає, — шляхи збережено як є:',
      many:
          '$count з них лежать на носії, якого зараз немає, — шляхи збережено як є:',
      few:
          '$count з них лежать на носії, якого зараз немає, — шляхи збережено як є:',
      one:
          '$count з них лежить на носії, якого зараз немає, — шлях збережено як є:',
    );
    return '$_temp0';
  }

  @override
  String splitRuleCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count правила',
      many: '$count правил',
      few: '$count правила',
      one: '$count правило',
      zero: 'немає правил',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'У файлі $count сайту.',
      many: 'У файлі $count сайтів.',
      few: 'У файлі $count сайти.',
      one: 'У файлі $count сайт.',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Імпортовано $count правила',
      many: 'Імпортовано $count правил',
      few: 'Імпортовано $count правила',
      one: 'Імпортовано $count правило',
    );
    return '$_temp0';
  }

  @override
  String splitRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Пропущено $count запису',
      many: 'Пропущено $count записів',
      few: 'Пропущено $count записи',
      one: 'Пропущено $count запис',
    );
    return '$_temp0';
  }

  @override
  String splitRulesExportResolving(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Пошук адрес $count імені для AmneziaVPN...',
      many: 'Пошук адрес $count імен для AmneziaVPN...',
      few: 'Пошук адрес $count імен для AmneziaVPN...',
      one: 'Пошук адрес $count імені для AmneziaVPN...',
    );
    return '$_temp0';
  }

  @override
  String ruleListNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count імені',
      many: '$count імен',
      few: '$count імені',
      one: '$count ім’я',
    );
    return '$_temp0';
  }

  @override
  String ruleListZones(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count зони',
      many: '$count зон',
      few: '$count зони',
      one: '$count зона',
    );
    return '$_temp0';
  }

  @override
  String ruleManyRead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count правила',
      many: '$count правил',
      few: '$count правила',
      one: '$count правило',
      zero: 'Поки нічого не розібрано',
    );
    return '$_temp0';
  }

  @override
  String applicationTrustedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Мереж: $count',
      zero: 'Поки немає',
    );
    return '$_temp0';
  }

  @override
  String xrayOwnSiteFiles(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count файлу, $size',
      many: '$count файлів, $size',
      few: '$count файли, $size',
      one: '$count файл, $size',
    );
    return '$_temp0';
  }

  @override
  String sessionStateRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count підключення пройшли без правила',
      many: '$count підключень пройшли без правила',
      few: '$count підключення пройшли без правила',
      one: '$count підключення пройшло без правила',
    );
    return '$_temp0';
  }

  @override
  String sessionStateAppBlockShort(int named, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'Заблоковано $named з $total застосунку',
      many: 'Заблоковано $named з $total застосунків',
      few: 'Заблоковано $named з $total застосунків',
      one: 'Заблоковано $named з $total застосунку',
    );
    return '$_temp0';
  }

  @override
  String keyAppsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count застосунку',
      many: '$count застосунків',
      few: '$count застосунки',
      one: '$count застосунок',
      zero: 'немає застосунків',
    );
    return '$_temp0';
  }

  @override
  String serverPatchLimits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count доступу має межу',
      many: '$count доступів мають межу',
      few: '$count доступи мають межу',
      one: '$count доступ має межу',
      zero: 'Жоден доступ не має межі',
    );
    return '$_temp0';
  }

  @override
  String serverPatchChained(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ланцюжком ходять $count доступу',
      many: 'Ланцюжком ходять $count доступів',
      few: 'Ланцюжком ходять $count доступи',
      one: 'Ланцюжком ходить $count доступ',
      zero: 'Ланцюжком не ходить ніхто',
    );
    return '$_temp0';
  }

  @override
  String dpiFactServices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count сервісу',
      many: '$count сервісів',
      few: '$count сервіси',
      one: '$count сервіс',
      zero: 'Без сервісів',
    );
    return '$_temp0';
  }

  @override
  String dpiAutoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count імені',
      many: '$count імен',
      few: '$count імені',
      one: '$count ім\'я',
      zero: 'нічого',
    );
    return '$_temp0';
  }

  @override
  String dpiSketchPieces(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Рукостискання йде $count шматка',
      many: 'Рукостискання йде $count шматками',
      few: 'Рукостискання йде $count шматками',
      one: 'Рукостискання йде $count шматком',
    );
    return '$_temp0';
  }

  @override
  String splitRoutesNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Ці правила стають ≈$count маршрутами під час підняття тунелю і знімаються разом із ним.',
      many:
          'Ці правила стають ≈$count маршрутами під час підняття тунелю і знімаються разом із ним.',
      few:
          'Ці правила стають ≈$count маршрутами під час підняття тунелю і знімаються разом із ним.',
      one:
          'Ці правила стають ≈$count маршрутом під час підняття тунелю і знімаються разом із ним.',
    );
    return '$_temp0';
  }

  @override
  String proxyClients(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Підключено $count пристрою',
      many: 'Підключено $count пристроїв',
      few: 'Підключено $count пристрої',
      one: 'Підключено $count пристрій',
      zero: 'Ніхто не підключений',
    );
    return '$_temp0';
  }

  @override
  String geoCountriesSummary(int count, String ranges) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count країни',
      many: '$count країн',
      few: '$count країни',
      one: '$count країна',
    );
    return '$_temp0 · $ranges';
  }

  @override
  String geoCountriesRanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count діапазону',
      many: '$count діапазонів',
      few: '$count діапазони',
      one: '$count діапазон',
      zero: 'немає діапазонів',
    );
    return '$_temp0';
  }

  @override
  String splitDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Видалено $count правила',
      many: 'Видалено $count правил',
      few: 'Видалено $count правила',
      one: 'Видалено $count правило',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count копії',
      many: '$count копій',
      few: '$count копії',
      one: '$count копія',
      zero: 'Немає копій',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Видалено $count копії',
      many: 'Видалено $count копій',
      few: 'Видалено $count копії',
      one: 'Видалено $count копію',
    );
    return '$_temp0';
  }

  @override
  String aboutSecretHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ще $count натискання',
      many: 'Ще $count натискань',
      few: 'Ще $count натискання',
      one: 'Ще $count натискання',
    );
    return '$_temp0';
  }

  @override
  String profileDraftChanged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Змінено $count розділу, нічого не застосовано',
      many: 'Змінено $count розділів, нічого не застосовано',
      few: 'Змінено $count розділи, нічого не застосовано',
      one: 'Змінено $count розділ, нічого не застосовано',
    );
    return '$_temp0';
  }
}

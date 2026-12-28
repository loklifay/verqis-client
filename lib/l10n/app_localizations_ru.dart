// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';
import 'string_tables.dart';

// ignore_for_file: type=lint

/// The translations for Russian (`ru`).
class AppLocalizationsRu extends AppLocalizations {
  AppLocalizationsRu(MessageTable messages, [String locale = 'ru'])
    : super(locale, messages);

  @override
  String fallbackScopeReach(int ways, int servers) {
    String _temp0 = intl.Intl.pluralLogic(
      ways,
      locale: localeName,
      other: '$ways входа',
      many: '$ways входов',
      few: '$ways входа',
      one: '$ways вход',
    );
    return '$_temp0, серверов: $servers';
  }

  @override
  String serverGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count сервера',
      many: '$count серверов',
      few: '$count сервера',
      one: '$count сервер',
    );
    return '$_temp0';
  }

  @override
  String serversRemovedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Удалено $count сервера',
      many: 'Удалено $count серверов',
      few: 'Удалено $count сервера',
      one: 'Удалён $count сервер',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeReissue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Уже выдано доступов: $count. Они продолжат работать как есть; чтобы изменение до них дошло, их нужно выдать заново.',
      zero: 'Доступов ещё не выдавалось, перевыпускать нечего.',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeIpv6PerAccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Уже выдано доступов: $count. Они продолжат работать по IPv4. Адрес даёт кнопка «Добавить IPv6» в карточке доступа, а доступ, чьего файла на этом устройстве нет, нужно выдать заново.',
      zero: 'Доступов ещё не выдавалось.',
    );
    return '$_temp0';
  }

  @override
  String patchWarpAnswersCaught(String region, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count адреса',
      many: '$count адресов',
      few: '$count адреса',
      one: '$count адрес',
    );
    return 'WARP отвечает · $region · $_temp0';
  }

  @override
  String serverPatchIsolated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Изолировано $count доступа',
      many: 'Изолировано $count доступов',
      few: 'Изолировано $count доступа',
      one: 'Изолирован $count доступ',
      zero: 'Ничего не изолировано',
    );
    return '$_temp0';
  }

  @override
  String portRangeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count порта',
      many: '$count портов',
      few: '$count порта',
      one: '$count порт',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingHops(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count прыжка',
      many: '$count прыжков',
      few: '$count прыжка',
      one: '$count прыжок',
      zero: 'Прыжков пока нет',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingReverts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count возврата',
      many: '$count возвратов',
      few: '$count возврата',
      one: '$count возврат',
    );
    return '$_temp0';
  }

  @override
  String importServersAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Добавлено $count сервера',
      many: 'Добавлено $count серверов',
      few: 'Добавлено $count сервера',
      one: 'Добавлен $count сервер',
    );
    return '$_temp0';
  }

  @override
  String subscriptionDaysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ещё $count дня',
      many: 'Ещё $count дней',
      few: 'Ещё $count дня',
      one: 'Ещё $count день',
    );
    return '$_temp0';
  }

  @override
  String subscriptionIntervalHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'Каждые $hours часа',
      many: 'Каждые $hours часов',
      few: 'Каждые $hours часа',
      one: 'Каждый $hours час',
    );
    return '$_temp0';
  }

  @override
  String subscriptionSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Пропущено $count сервера: не поддерживаются',
      many: 'Пропущено $count серверов: не поддерживаются',
      few: 'Пропущено $count сервера: не поддерживаются',
      one: 'Пропущен $count сервер: не поддерживается',
    );
    return '$_temp0';
  }

  @override
  String momentMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count минуты назад',
      many: '$count минут назад',
      few: '$count минуты назад',
      one: '$count минуту назад',
    );
    return '$_temp0';
  }

  @override
  String momentHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count часа назад',
      many: '$count часов назад',
      few: '$count часа назад',
      one: '$count час назад',
    );
    return '$_temp0';
  }

  @override
  String momentDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count дня назад',
      many: '$count дней назад',
      few: '$count дня назад',
      one: '$count день назад',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresIn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Истекает через $count дня',
      many: 'Истекает через $count дней',
      few: 'Истекает через $count дня',
      one: 'Истекает через $count день',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresInHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Истекает через $count часа',
      many: 'Истекает через $count часов',
      few: 'Истекает через $count часа',
      one: 'Истекает через $count час',
    );
    return '$_temp0';
  }

  @override
  String serverPatchDeadlines(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Доступов со сроком: $count',
      zero: 'Ни у одного доступа нет срока',
    );
    return '$_temp0';
  }

  @override
  String backupRestoredSkippedLaterFormat(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Пропущено $count сервера: нужна более новая версия приложения',
      many: 'Пропущено $count серверов: нужна более новая версия приложения',
      few: 'Пропущено $count сервера: нужна более новая версия приложения',
      one: 'Пропущен $count сервер: нужна более новая версия приложения',
    );
    return '$_temp0';
  }

  @override
  String loggingSearchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count строки',
      many: '$count строк',
      few: '$count строки',
      one: '$count строка',
    );
    return '$_temp0';
  }

  @override
  String appGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count приложения',
      many: '$count приложений',
      few: '$count приложения',
      one: '$count приложение',
    );
    return '$_temp0';
  }

  @override
  String appSplitFolderPrograms(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count программы в папке',
      many: '$count программ в папке',
      few: '$count программы в папке',
      one: '$count программа в папке',
    );
    return '$_temp0';
  }

  @override
  String appSplitRemovedApps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count выбранных приложения больше не установлены и убраны из списка',
      many:
          '$count выбранных приложений больше не установлены и убраны из списка',
      few:
          '$count выбранных приложения больше не установлены и убраны из списка',
      one:
          '$count выбранное приложение больше не установлено и убрано из списка',
    );
    return '$_temp0';
  }

  @override
  String appSplitMissingApps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count выбранных приложений сейчас не установлено. Список их сохраняет: обновление ставит приложения заново через мгновение.',
      few:
          '$count выбранных приложения сейчас не установлены. Список их сохраняет: обновление ставит приложения заново через мгновение.',
      one:
          '$count выбранное приложение сейчас не установлено. Список его сохраняет: обновление ставит приложение заново через мгновение.',
    );
    return '$_temp0';
  }

  @override
  String appListImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'В файле $count приложения.',
      many: 'В файле $count приложений.',
      few: 'В файле $count приложения.',
      one: 'В файле $count приложение.',
    );
    return '$_temp0';
  }

  @override
  String appListImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Импортировано $count приложения',
      many: 'Импортировано $count приложений',
      few: 'Импортировано $count приложения',
      one: 'Импортировано $count приложение',
    );
    return '$_temp0';
  }

  @override
  String appListImportOtherPlatform(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'В файле выбор другой платформы: $count записи, которые здесь ничего не значат.',
      many:
          'В файле выбор другой платформы: $count записей, которые здесь ничего не значат.',
      few:
          'В файле выбор другой платформы: $count записи, которые здесь ничего не значат.',
      one:
          'В файле выбор другой платформы: $count запись, которая здесь ничего не значит.',
    );
    return '$_temp0';
  }

  @override
  String appListMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count из них здесь не найдены и добавлены не будут:',
      many: '$count из них здесь не найдены и добавлены не будут:',
      few: '$count из них здесь не найдены и добавлены не будут:',
      one: '$count из них здесь не найдено и добавлено не будет:',
    );
    return '$_temp0';
  }

  @override
  String appListUnreachable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count из них лежат на носителе, которого сейчас нет, — пути сохранены как есть:',
      many:
          '$count из них лежат на носителе, которого сейчас нет, — пути сохранены как есть:',
      few:
          '$count из них лежат на носителе, которого сейчас нет, — пути сохранены как есть:',
      one:
          '$count из них лежит на носителе, которого сейчас нет, — путь сохранён как есть:',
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
      zero: 'нет правил',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'В файле $count сайта.',
      many: 'В файле $count сайтов.',
      few: 'В файле $count сайта.',
      one: 'В файле $count сайт.',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Импортировано $count правила',
      many: 'Импортировано $count правил',
      few: 'Импортировано $count правила',
      one: 'Импортировано $count правило',
    );
    return '$_temp0';
  }

  @override
  String splitRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Пропущено $count записи',
      many: 'Пропущено $count записей',
      few: 'Пропущено $count записи',
      one: 'Пропущена $count запись',
    );
    return '$_temp0';
  }

  @override
  String splitRulesExportResolving(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Поиск адресов $count имени для AmneziaVPN...',
      many: 'Поиск адресов $count имён для AmneziaVPN...',
      few: 'Поиск адресов $count имён для AmneziaVPN...',
      one: 'Поиск адресов $count имени для AmneziaVPN...',
    );
    return '$_temp0';
  }

  @override
  String ruleListNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count имени',
      many: '$count имён',
      few: '$count имени',
      one: '$count имя',
    );
    return '$_temp0';
  }

  @override
  String ruleListZones(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count зоны',
      many: '$count зон',
      few: '$count зоны',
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
      zero: 'Пока ничего не разобрано',
    );
    return '$_temp0';
  }

  @override
  String applicationTrustedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Сетей: $count',
      zero: 'Пока нет',
    );
    return '$_temp0';
  }

  @override
  String xrayOwnSiteFiles(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count файла, $size',
      many: '$count файлов, $size',
      few: '$count файла, $size',
      one: '$count файл, $size',
    );
    return '$_temp0';
  }

  @override
  String sessionStateRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count соединения прошли без правила',
      many: '$count соединений прошли без правила',
      few: '$count соединения прошли без правила',
      one: '$count соединение прошло без правила',
    );
    return '$_temp0';
  }

  @override
  String sessionStateAppBlockShort(int named, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'Отключено $named из $total приложения',
      many: 'Отключено $named из $total приложений',
      few: 'Отключено $named из $total приложений',
      one: 'Отключено $named из $total приложения',
    );
    return '$_temp0';
  }

  @override
  String keyAppsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count приложения',
      many: '$count приложений',
      few: '$count приложения',
      one: '$count приложение',
      zero: 'нет приложений',
    );
    return '$_temp0';
  }

  @override
  String serverPatchLimits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Доступов с пределом: $count',
      zero: 'Ни у одного доступа нет предела',
    );
    return '$_temp0';
  }

  @override
  String serverPatchChained(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'По цепочке ходят $count доступа',
      many: 'По цепочке ходят $count доступов',
      few: 'По цепочке ходят $count доступа',
      one: 'По цепочке ходит $count доступ',
      zero: 'По цепочке не ходит никто',
    );
    return '$_temp0';
  }

  @override
  String dpiFactServices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count сервиса',
      many: '$count сервисов',
      few: '$count сервиса',
      one: '$count сервис',
      zero: 'Без сервисов',
    );
    return '$_temp0';
  }

  @override
  String dpiAutoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count имени',
      many: '$count имён',
      few: '$count имени',
      one: '$count имя',
      zero: 'ничего',
    );
    return '$_temp0';
  }

  @override
  String dpiSketchPieces(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Рукопожатие уходит $count куска',
      many: 'Рукопожатие уходит $count кусками',
      few: 'Рукопожатие уходит $count кусками',
      one: 'Рукопожатие уходит $count куском',
    );
    return '$_temp0';
  }

  @override
  String splitRoutesNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Эти правила становятся ≈$count маршрутами при подъёме туннеля и снимаются вместе с ним.',
      many:
          'Эти правила становятся ≈$count маршрутами при подъёме туннеля и снимаются вместе с ним.',
      few:
          'Эти правила становятся ≈$count маршрутами при подъёме туннеля и снимаются вместе с ним.',
      one:
          'Эти правила становятся ≈$count маршрутом при подъёме туннеля и снимаются вместе с ним.',
    );
    return '$_temp0';
  }

  @override
  String proxyClients(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Подключено $count устройства',
      many: 'Подключено $count устройств',
      few: 'Подключено $count устройства',
      one: 'Подключено $count устройство',
      zero: 'Никто не подключён',
    );
    return '$_temp0';
  }

  @override
  String geoCountriesSummary(int count, String ranges) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count страны',
      many: '$count стран',
      few: '$count страны',
      one: '$count страна',
    );
    return '$_temp0 · $ranges';
  }

  @override
  String geoCountriesRanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count диапазона',
      many: '$count диапазонов',
      few: '$count диапазона',
      one: '$count диапазон',
      zero: 'нет диапазонов',
    );
    return '$_temp0';
  }

  @override
  String splitDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Удалено $count правила',
      many: 'Удалено $count правил',
      few: 'Удалено $count правила',
      one: 'Удалено $count правило',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count копии',
      many: '$count копий',
      few: '$count копии',
      one: '$count копия',
      zero: 'Нет копий',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Удалено $count копии',
      many: 'Удалено $count копий',
      few: 'Удалено $count копии',
      one: 'Удалена $count копия',
    );
    return '$_temp0';
  }

  @override
  String aboutSecretHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Ещё $count нажатия',
      many: 'Ещё $count нажатий',
      few: 'Ещё $count нажатия',
      one: 'Ещё $count нажатие',
    );
    return '$_temp0';
  }

  @override
  String profileDraftChanged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Изменено $count раздела, ничего не применено',
      many: 'Изменено $count разделов, ничего не применено',
      few: 'Изменены $count раздела, ничего не применено',
      one: 'Изменён $count раздел, ничего не применено',
    );
    return '$_temp0';
  }
}

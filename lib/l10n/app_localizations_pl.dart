// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';
import 'string_tables.dart';

// ignore_for_file: type=lint

/// The translations for Polish (`pl`).
class AppLocalizationsPl extends AppLocalizations {
  AppLocalizationsPl(MessageTable messages, [String locale = 'pl'])
    : super(locale, messages);

  @override
  String fallbackScopeReach(int ways, int servers) {
    String _temp0 = intl.Intl.pluralLogic(
      ways,
      locale: localeName,
      other: '$ways wejścia',
      many: '$ways wejść',
      few: '$ways wejścia',
      one: '$ways wejście',
    );
    return '$_temp0, serwery: $servers';
  }

  @override
  String serverGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count serwera',
      many: '$count serwerów',
      few: '$count serwery',
      one: '$count serwer',
    );
    return '$_temp0';
  }

  @override
  String serversRemovedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Usunięto $count serwera',
      many: 'Usunięto $count serwerów',
      few: 'Usunięto $count serwery',
      one: 'Usunięto $count serwer',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeReissue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Wydane dostępy: $count. Działają dalej bez zmian; aby zmiana do nich dotarła, wydaj je ponownie.',
      zero:
          'Nie wydano jeszcze żadnego dostępu, nie ma czego wydawać ponownie.',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeIpv6PerAccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Wydane dostępy: $count. Nadal działają przez IPv4. „Dodaj IPv6” na karcie dostępu nadaje mu adres, a dostęp, którego pliku nie ma na tym urządzeniu, trzeba wydać ponownie.',
      zero: 'Nie wydano jeszcze żadnego dostępu.',
    );
    return '$_temp0';
  }

  @override
  String patchWarpAnswersCaught(String region, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count adresu',
      many: '$count adresów',
      few: '$count adresy',
      one: '$count adres',
    );
    return 'WARP odpowiada · $region · $_temp0';
  }

  @override
  String serverPatchIsolated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Odizolowanego $count dostępu',
      many: 'Odizolowanych $count dostępów',
      few: 'Odizolowane $count dostępy',
      one: 'Odizolowany $count dostęp',
      zero: 'Nic nie jest odizolowane',
    );
    return '$_temp0';
  }

  @override
  String portRangeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count portu',
      many: '$count portów',
      few: '$count porty',
      one: '$count port',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingHops(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count skoku',
      many: '$count skoków',
      few: '$count skoki',
      one: '$count skok',
      zero: 'Jeszcze bez skoków',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingReverts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count powrotu',
      many: '$count powrotów',
      few: '$count powroty',
      one: '$count powrót',
    );
    return '$_temp0';
  }

  @override
  String importServersAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Dodano $count serwera',
      many: 'Dodano $count serwerów',
      few: 'Dodano $count serwery',
      one: 'Dodano $count serwer',
    );
    return '$_temp0';
  }

  @override
  String subscriptionDaysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Jeszcze $count dnia',
      many: 'Jeszcze $count dni',
      few: 'Jeszcze $count dni',
      one: 'Jeszcze $count dzień',
    );
    return '$_temp0';
  }

  @override
  String subscriptionIntervalHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'Co $hours godziny',
      many: 'Co $hours godzin',
      few: 'Co $hours godziny',
      one: 'Co godzinę',
    );
    return '$_temp0';
  }

  @override
  String subscriptionSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Pominięto $count serwera: nieobsługiwane',
      many: 'Pominięto $count serwerów: nieobsługiwane',
      few: 'Pominięto $count serwery: nieobsługiwane',
      one: 'Pominięto $count serwer: nieobsługiwany',
    );
    return '$_temp0';
  }

  @override
  String momentMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count minuty temu',
      many: '$count minut temu',
      few: '$count minuty temu',
      one: 'Minutę temu',
    );
    return '$_temp0';
  }

  @override
  String momentHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count godziny temu',
      many: '$count godzin temu',
      few: '$count godziny temu',
      one: 'Godzinę temu',
    );
    return '$_temp0';
  }

  @override
  String momentDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count dnia temu',
      many: '$count dni temu',
      few: '$count dni temu',
      one: 'Dzień temu',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresIn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Wygasa za $count dnia',
      many: 'Wygasa za $count dni',
      few: 'Wygasa za $count dni',
      one: 'Wygasa za dobę',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresInHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Wygasa za $count godziny',
      many: 'Wygasa za $count godzin',
      few: 'Wygasa za $count godziny',
      one: 'Wygasa w ciągu godziny',
    );
    return '$_temp0';
  }

  @override
  String serverPatchDeadlines(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Dostępy z terminem: $count',
      zero: 'Żaden dostęp nie ma terminu',
    );
    return '$_temp0';
  }

  @override
  String backupRestoredSkippedLaterFormat(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Pominięto $count serwera: wymagają nowszej wersji aplikacji',
      many: 'Pominięto $count serwerów: wymagają nowszej wersji aplikacji',
      few: 'Pominięto $count serwery: wymagają nowszej wersji aplikacji',
      one: 'Pominięto 1 serwer: wymaga nowszej wersji aplikacji',
    );
    return '$_temp0';
  }

  @override
  String loggingSearchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count wiersza',
      many: '$count wierszy',
      few: '$count wiersze',
      one: '$count wiersz',
    );
    return '$_temp0';
  }

  @override
  String appGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count aplikacji',
      many: '$count aplikacji',
      few: '$count aplikacje',
      one: '$count aplikacja',
    );
    return '$_temp0';
  }

  @override
  String appSplitFolderPrograms(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count programu w folderze',
      many: '$count programów w folderze',
      few: '$count programy w folderze',
      one: '$count program w folderze',
    );
    return '$_temp0';
  }

  @override
  String appSplitRemovedApps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count wybranej aplikacji nie jest już zainstalowane i zostały usunięte',
      many:
          '$count wybranych aplikacji nie jest już zainstalowanych i zostały usunięte',
      few:
          '$count wybrane aplikacje nie są już zainstalowane i zostały usunięte',
      one: '1 wybrana aplikacja nie jest już zainstalowana i została usunięta',
    );
    return '$_temp0';
  }

  @override
  String appSplitMissingApps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count wybranych aplikacji nie jest teraz zainstalowanych. Lista je zachowuje: aktualizacja zaraz zainstaluje je ponownie.',
      few:
          '$count wybrane aplikacje nie są teraz zainstalowane. Lista je zachowuje: aktualizacja zaraz zainstaluje je ponownie.',
      one: '1 wybrana aplikacja nie jest teraz zainstalowana. Lista ją zachowuje: aktualizacja zaraz zainstaluje ją ponownie.',
    );
    return '$_temp0';
  }

  @override
  String appListImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'W pliku jest $count aplikacji.',
      many: 'W pliku jest $count aplikacji.',
      few: 'W pliku są $count aplikacje.',
      one: 'W pliku jest 1 aplikacja.',
    );
    return '$_temp0';
  }

  @override
  String appListImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Zaimportowano $count aplikacji',
      many: 'Zaimportowano $count aplikacji',
      few: 'Zaimportowano $count aplikacje',
      one: 'Zaimportowano 1 aplikację',
    );
    return '$_temp0';
  }

  @override
  String appListImportOtherPlatform(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'W pliku jest wybór z innej platformy: $count wpisu, które nic tu nie znaczą.',
      many:
          'W pliku jest wybór z innej platformy: $count wpisów, które nic tu nie znaczą.',
      few:
          'W pliku jest wybór z innej platformy: $count wpisy, które nic tu nie znaczą.',
      one: 'W pliku jest wybór z innej platformy: 1 wpis, który nic tu nie znaczy.',
    );
    return '$_temp0';
  }

  @override
  String appListMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count z nich nie zostało tu znalezionych i nie zostaną dodane:',
      many: '$count z nich nie zostało tu znalezionych i nie zostaną dodane:',
      few: '$count z nich nie zostały tu znalezione i nie zostaną dodane:',
      one: '1 z nich nie została tu znaleziona i nie zostanie dodana:',
    );
    return '$_temp0';
  }

  @override
  String appListUnreachable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count z nich jest na woluminie, którego teraz nie ma; ich ścieżki zostają bez zmian:',
      many:
          '$count z nich jest na woluminie, którego teraz nie ma; ich ścieżki zostają bez zmian:',
      few:
          '$count z nich są na woluminie, którego teraz nie ma; ich ścieżki zostają bez zmian:',
      one: '1 z nich jest na woluminie, którego teraz nie ma; jej ścieżka zostaje bez zmian:',
    );
    return '$_temp0';
  }

  @override
  String splitRuleCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count reguły',
      many: '$count reguł',
      few: '$count reguły',
      one: '1 reguła',
      zero: 'brak reguł',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'W pliku jest $count witryny.',
      many: 'W pliku jest $count witryn.',
      few: 'W pliku są $count witryny.',
      one: 'W pliku jest 1 witryna.',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Zaimportowano $count reguły',
      many: 'Zaimportowano $count reguł',
      few: 'Zaimportowano $count reguły',
      one: 'Zaimportowano 1 regułę',
    );
    return '$_temp0';
  }

  @override
  String splitRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Pominięto $count wpisu',
      many: 'Pominięto $count wpisów',
      few: 'Pominięto $count wpisy',
      one: 'Pominięto 1 wpis',
    );
    return '$_temp0';
  }

  @override
  String splitRulesExportResolving(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Wyszukiwanie adresów $count nazwy dla AmneziaVPN...',
      many: 'Wyszukiwanie adresów $count nazw dla AmneziaVPN...',
      few: 'Wyszukiwanie adresów $count nazw dla AmneziaVPN...',
      one: 'Wyszukiwanie adresów $count nazwy dla AmneziaVPN...',
    );
    return '$_temp0';
  }

  @override
  String ruleListNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count nazwy',
      many: '$count nazw',
      few: '$count nazwy',
      one: '1 nazwa',
    );
    return '$_temp0';
  }

  @override
  String ruleListZones(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count strefy',
      many: '$count stref',
      few: '$count strefy',
      one: '1 strefa',
    );
    return '$_temp0';
  }

  @override
  String ruleManyRead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Reguły: $count',
      one: 'Jedna reguła',
      zero: 'Jeszcze nic nie odczytano',
    );
    return '$_temp0';
  }

  @override
  String applicationTrustedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Sieci: $count',
      zero: 'Na razie brak',
    );
    return '$_temp0';
  }

  @override
  String xrayOwnSiteFiles(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count pliku, $size',
      many: '$count plików, $size',
      few: '$count pliki, $size',
      one: '$count plik, $size',
    );
    return '$_temp0';
  }

  @override
  String sessionStateRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count połączenia przeszły bez reguły',
      many: '$count połączeń przeszło bez reguły',
      few: '$count połączenia przeszły bez reguły',
      one: '1 połączenie przeszło bez reguły',
    );
    return '$_temp0';
  }

  @override
  String sessionStateAppBlockShort(int named, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'Zablokowano $named z $total aplikacji',
    );
    return '$_temp0';
  }

  @override
  String keyAppsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count aplikacji',
      many: '$count aplikacji',
      few: '$count aplikacje',
      one: '1 aplikacja',
      zero: 'brak aplikacji',
    );
    return '$_temp0';
  }

  @override
  String serverPatchLimits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count dostępu ma limit',
      many: '$count dostępów ma limit',
      few: '$count dostępy mają limit',
      one: 'Jeden dostęp ma limit',
      zero: 'Żaden dostęp nie ma limitu',
    );
    return '$_temp0';
  }

  @override
  String serverPatchChained(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count dostępu idzie łańcuchem',
      many: '$count dostępów idzie łańcuchem',
      few: '$count dostępy idą łańcuchem',
      one: 'Jeden dostęp idzie łańcuchem',
      zero: 'Nikt nie idzie łańcuchem',
    );
    return '$_temp0';
  }

  @override
  String dpiFactServices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count usługi',
      many: '$count usług',
      few: '$count usługi',
      one: '$count usługa',
      zero: 'Bez usług',
    );
    return '$_temp0';
  }

  @override
  String dpiAutoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count nazwy',
      many: '$count nazw',
      few: '$count nazwy',
      one: 'jedna nazwa',
      zero: 'brak nazw',
    );
    return '$_temp0';
  }

  @override
  String dpiSketchPieces(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Uzgadnianie idzie w $count kawałka',
      many: 'Uzgadnianie idzie w $count kawałkach',
      few: 'Uzgadnianie idzie w $count kawałkach',
      one: 'Uzgadnianie idzie w $count kawałku',
    );
    return '$_temp0';
  }

  @override
  String splitRoutesNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'Te reguły stają się ≈$count trasy przy podnoszeniu tunelu i znikają razem z nim.',
      many:
          'Te reguły stają się ≈$count trasami przy podnoszeniu tunelu i znikają razem z nim.',
      few:
          'Te reguły stają się ≈$count trasami przy podnoszeniu tunelu i znikają razem z nim.',
      one:
          'Te reguły stają się ≈$count trasą przy podnoszeniu tunelu i znikają razem z nim.',
    );
    return '$_temp0';
  }

  @override
  String proxyClients(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Połączone urządzenia: $count',
      one: 'Połączone jedno urządzenie',
      zero: 'Nikt nie jest połączony',
    );
    return '$_temp0';
  }

  @override
  String geoCountriesSummary(int count, String ranges) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Kraje: $count',
      one: 'Jeden kraj',
    );
    return '$_temp0 · $ranges';
  }

  @override
  String geoCountriesRanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count zakresu',
      many: '$count zakresów',
      few: '$count zakresy',
      one: '1 zakres',
      zero: 'brak zakresów',
    );
    return '$_temp0';
  }

  @override
  String splitDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Usunięto $count reguły',
      many: 'Usunięto $count reguł',
      few: 'Usunięto $count reguły',
      one: 'Usunięto $count regułę',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count kopii',
      many: '$count kopii',
      few: '$count kopie',
      one: '1 kopia',
      zero: 'Brak kopii',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Usunięto $count kopii',
      many: 'Usunięto $count kopii',
      few: 'Usunięto $count kopie',
      one: 'Usunięto 1 kopię',
    );
    return '$_temp0';
  }

  @override
  String aboutSecretHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Jeszcze $count dotknięcia',
      many: 'Jeszcze $count dotknięć',
      few: 'Jeszcze $count dotknięcia',
      one: 'Jeszcze $count dotknięcie',
    );
    return '$_temp0';
  }

  @override
  String profileDraftChanged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Zmieniono $count sekcji, nic jeszcze nie zastosowano',
      many: 'Zmieniono $count sekcji, nic jeszcze nie zastosowano',
      few: 'Zmieniono $count sekcje, nic jeszcze nie zastosowano',
      one: 'Zmieniono $count sekcję, nic jeszcze nie zastosowano',
    );
    return '$_temp0';
  }
}

// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';
import 'string_tables.dart';

// ignore_for_file: type=lint

/// The translations for Hindi (`hi`).
class AppLocalizationsHi extends AppLocalizations {
  AppLocalizationsHi(MessageTable messages, [String locale = 'hi'])
    : super(locale, messages);

  @override
  String fallbackScopeReach(int ways, int servers) {
    String _temp0 = intl.Intl.pluralLogic(
      ways,
      locale: localeName,
      other: '$ways प्रवेश',
      one: '$ways प्रवेश',
    );
    return '$_temp0, सर्वर: $servers';
  }

  @override
  String serverGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count सर्वर',
      one: '$count सर्वर',
    );
    return '$_temp0';
  }

  @override
  String serversRemovedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count सर्वर हटाए गए',
      one: '$count सर्वर हटाया गया',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeReissue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'पहले से जारी पहुँच: $count। वे जैसी हैं वैसी चलती रहेंगी; बदलाव उन तक पहुँचाने के लिए उन्हें दोबारा जारी करें।',
      zero: 'अभी तक कोई पहुँच जारी नहीं हुई, दोबारा जारी करने को कुछ नहीं है।',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeIpv6PerAccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'पहले से जारी पहुँच: $count। वे IPv4 पर चलती रहेंगी। पहुँच के कार्ड पर «IPv6 जोड़ें» उसे पता देता है, और जिसकी फ़ाइल इस डिवाइस पर नहीं है उसे दोबारा जारी करना होगा।',
      zero: 'अभी तक कोई पहुँच जारी नहीं हुई।',
    );
    return '$_temp0';
  }

  @override
  String patchWarpAnswersCaught(String region, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count पते',
      one: '$count पता',
    );
    return 'WARP जवाब देता है · $region · $_temp0';
  }

  @override
  String serverPatchIsolated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count एक्सेस पृथक हैं',
      one: 'एक एक्सेस पृथक है',
      zero: 'कुछ भी पृथक नहीं है',
    );
    return '$_temp0';
  }

  @override
  String portRangeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count पोर्ट',
      one: 'एक पोर्ट',
      zero: '$count पोर्ट',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingHops(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count बदलाव',
      one: 'एक बदलाव',
      zero: 'अभी कोई बदलाव नहीं',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingReverts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count वापस लौटे',
      one: 'एक वापस लौटा',
      zero: '$count वापस लौटे',
    );
    return '$_temp0';
  }

  @override
  String importServersAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count सर्वर जोड़े गए',
      one: '$count सर्वर जोड़ा गया',
    );
    return '$_temp0';
  }

  @override
  String subscriptionDaysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count दिन बाकी',
      one: '$count दिन बाकी',
    );
    return '$_temp0';
  }

  @override
  String subscriptionIntervalHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'हर $hours घंटे',
      one: 'हर घंटे',
      zero: 'हर $hours घंटे',
    );
    return '$_temp0';
  }

  @override
  String subscriptionSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count सर्वर छोड़े गए: समर्थित नहीं',
      one: '$count सर्वर छोड़ा गया: समर्थित नहीं',
    );
    return '$_temp0';
  }

  @override
  String momentMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count मिनट पहले',
      one: 'एक मिनट पहले',
      zero: '$count मिनट पहले',
    );
    return '$_temp0';
  }

  @override
  String momentHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count घंटे पहले',
      one: 'एक घंटा पहले',
      zero: '$count घंटे पहले',
    );
    return '$_temp0';
  }

  @override
  String momentDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count दिन पहले',
      one: 'एक दिन पहले',
      zero: '$count दिन पहले',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresIn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count दिनों में समाप्त',
      one: 'एक दिन में समाप्त',
      zero: '$count दिनों में समाप्त',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresInHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count घंटों में समाप्त',
      one: 'एक घंटे के भीतर समाप्त',
      zero: '$count घंटों में समाप्त',
    );
    return '$_temp0';
  }

  @override
  String serverPatchDeadlines(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'अवधि वाले एक्सेस: $count',
      zero: 'किसी एक्सेस की अवधि तय नहीं',
    );
    return '$_temp0';
  }

  @override
  String backupRestoredSkippedLaterFormat(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count सर्वर छोड़े गए: इनके लिए ऐप का नया संस्करण चाहिए',
      one: '$count सर्वर छोड़ा गया: इसके लिए ऐप का नया संस्करण चाहिए',
    );
    return '$_temp0';
  }

  @override
  String loggingSearchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count पंक्तियाँ',
      one: '$count पंक्ति',
    );
    return '$_temp0';
  }

  @override
  String appGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ऐप',
      one: '$count ऐप',
    );
    return '$_temp0';
  }

  @override
  String appSplitFolderPrograms(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'फ़ोल्डर में $count प्रोग्राम',
      one: 'फ़ोल्डर में $count प्रोग्राम',
    );
    return '$_temp0';
  }

  @override
  String appSplitRemovedApps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'चुने गए $count ऐप अब स्थापित नहीं हैं और सूची से हटा दिए गए',
      one: 'चुना गया $count ऐप अब स्थापित नहीं है और सूची से हटा दिया गया',
    );
    return '$_temp0';
  }

  @override
  String appSplitMissingApps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count चुने हुए ऐप अभी इंस्टॉल नहीं हैं। सूची उन्हें रखती है: अपडेट उन्हें कुछ ही पल में फिर से इंस्टॉल करता है।',
      one:
          '$count चुना हुआ ऐप अभी इंस्टॉल नहीं है। सूची उसे रखती है: अपडेट उसे कुछ ही पल में फिर से इंस्टॉल करता है।',
    );
    return '$_temp0';
  }

  @override
  String appListImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'फ़ाइल में $count ऐप हैं.',
      one: 'फ़ाइल में $count ऐप है.',
    );
    return '$_temp0';
  }

  @override
  String appListImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ऐप आयात हुए',
      one: '$count ऐप आयात हुआ',
    );
    return '$_temp0';
  }

  @override
  String appListImportOtherPlatform(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'फ़ाइल में दूसरे प्लैटफ़ॉर्म का चयन है: $count प्रविष्टियाँ, जो यहाँ कुछ नहीं कहतीं.',
      one:
          'फ़ाइल में दूसरे प्लैटफ़ॉर्म का चयन है: $count प्रविष्टि, जो यहाँ कुछ नहीं कहती.',
    );
    return '$_temp0';
  }

  @override
  String appListMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'इनमें से $count यहाँ नहीं मिले और जोड़े नहीं जाएँगे:',
      one: 'इनमें से $count यहाँ नहीं मिला और जोड़ा नहीं जाएगा:',
    );
    return '$_temp0';
  }

  @override
  String appListUnreachable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'इनमें से $count ऐसे ड्राइव पर हैं जो अभी जुड़ा नहीं है; उनके पथ जैसे हैं वैसे ही रखे गए:',
      one:
          'इनमें से $count ऐसे ड्राइव पर है जो अभी जुड़ा नहीं है; उसका पथ जैसा है वैसा ही रखा गया:',
    );
    return '$_temp0';
  }

  @override
  String splitRuleCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count नियम',
      one: '1 नियम',
      zero: 'कोई नियम नहीं',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'फ़ाइल में $count साइटें हैं.',
      one: 'फ़ाइल में $count साइट है.',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count नियम आयात हुए',
      one: '$count नियम आयात हुआ',
    );
    return '$_temp0';
  }

  @override
  String splitRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count प्रविष्टियाँ छोड़ी गईं',
      one: '$count प्रविष्टि छोड़ी गई',
    );
    return '$_temp0';
  }

  @override
  String splitRulesExportResolving(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'AmneziaVPN के लिए $count नामों के पते खोजे जा रहे हैं...',
      one: 'AmneziaVPN के लिए $count नाम के पते खोजे जा रहे हैं...',
    );
    return '$_temp0';
  }

  @override
  String ruleListNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count नाम',
      one: '$count नाम',
    );
    return '$_temp0';
  }

  @override
  String ruleListZones(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ज़ोन',
      one: '$count ज़ोन',
    );
    return '$_temp0';
  }

  @override
  String ruleManyRead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'नियम: $count',
      one: 'एक नियम',
      zero: 'अभी कुछ नहीं पढ़ा गया',
    );
    return '$_temp0';
  }

  @override
  String applicationTrustedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'नेटवर्क: $count',
      zero: 'अभी कोई नहीं',
    );
    return '$_temp0';
  }

  @override
  String xrayOwnSiteFiles(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count फ़ाइलें, $size',
    );
    return '$_temp0';
  }

  @override
  String sessionStateRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count कनेक्शन बिना नियम के गुज़रे',
      one: '$count कनेक्शन बिना नियम के गुज़रा',
    );
    return '$_temp0';
  }

  @override
  String sessionStateAppBlockShort(int named, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total में से $named ऐप ब्लॉक किए गए',
    );
    return '$_temp0';
  }

  @override
  String keyAppsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ऐप्लिकेशन',
      one: '1 ऐप्लिकेशन',
      zero: 'कोई ऐप्लिकेशन नहीं',
    );
    return '$_temp0';
  }

  @override
  String serverPatchLimits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count एक्सेस पर सीमा',
      one: 'एक एक्सेस पर सीमा',
      zero: 'किसी एक्सेस पर सीमा नहीं',
    );
    return '$_temp0';
  }

  @override
  String serverPatchChained(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count पहुँचें श्रृंखला से जाती हैं',
      one: 'एक पहुँच श्रृंखला से जाती है',
      zero: 'कोई भी श्रृंखला से नहीं जाता',
    );
    return '$_temp0';
  }

  @override
  String dpiFactServices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count सेवाएँ',
      one: 'एक सेवा',
      zero: 'कोई सेवा नहीं',
    );
    return '$_temp0';
  }

  @override
  String dpiAutoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count नाम',
      one: 'एक नाम',
      zero: 'कुछ नहीं',
    );
    return '$_temp0';
  }

  @override
  String dpiSketchPieces(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'हैंडशेक $count टुकड़ों में जाता है',
    );
    return '$_temp0';
  }

  @override
  String splitRoutesNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'सुरंग उठते समय ये नियम ≈$count मार्ग बन जाते हैं और उन्हीं के साथ हट जाते हैं।',
      one:
          'सुरंग उठते समय ये नियम ≈$count मार्ग बन जाते हैं और उसी के साथ हट जाते हैं।',
    );
    return '$_temp0';
  }

  @override
  String proxyClients(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'जुड़े डिवाइस: $count',
      one: 'एक डिवाइस जुड़ा है',
      zero: 'कोई जुड़ा नहीं',
    );
    return '$_temp0';
  }

  @override
  String geoCountriesSummary(int count, String ranges) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'देश: $count',
      one: 'एक देश',
      zero: 'देश: $count',
    );
    return '$_temp0 · $ranges';
  }

  @override
  String geoCountriesRanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count श्रेणियाँ',
      one: '1 श्रेणी',
      zero: 'कोई श्रेणी नहीं',
    );
    return '$_temp0';
  }

  @override
  String splitDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count नियम मिटाए गए',
      one: '$count नियम मिटाया गया',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count प्रतियाँ',
      one: '1 प्रति',
      zero: 'कोई प्रति नहीं',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count प्रतियाँ हटाई गईं',
      one: '$count प्रति हटाई गई',
    );
    return '$_temp0';
  }

  @override
  String aboutSecretHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count बार और',
      one: '$count बार और',
    );
    return '$_temp0';
  }

  @override
  String profileDraftChanged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count अनुभाग बदले, अभी कुछ लागू नहीं हुआ',
    );
    return '$_temp0';
  }
}

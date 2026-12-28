// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';
import 'string_tables.dart';

// ignore_for_file: type=lint

/// The translations for Urdu (`ur`).
class AppLocalizationsUr extends AppLocalizations {
  AppLocalizationsUr(MessageTable messages, [String locale = 'ur'])
    : super(locale, messages);

  @override
  String fallbackScopeReach(int ways, int servers) {
    String _temp0 = intl.Intl.pluralLogic(
      ways,
      locale: localeName,
      other: '$ways داخلے',
      one: '$ways داخلہ',
    );
    return '$_temp0، سرور: $servers';
  }

  @override
  String serverGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count سرورز',
      one: '$count سرور',
    );
    return '$_temp0';
  }

  @override
  String serversRemovedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count سرور حذف ہوئے',
      one: '$count سرور حذف ہوا',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeReissue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'پہلے جاری کردہ رسائیاں: $count۔ وہ جوں کی توں چلتی رہیں گی؛ تبدیلی ان تک پہنچانے کے لیے انہیں دوبارہ جاری کریں۔',
      zero: 'ابھی کوئی رسائی جاری نہیں ہوئی، دوبارہ جاری کرنے کو کچھ نہیں۔',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeIpv6PerAccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'پہلے جاری کردہ رسائیاں: $count۔ وہ IPv4 پر چلتی رہیں گی۔ رسائی کے کارڈ پر «IPv6 شامل کریں» اسے پتہ دیتا ہے، اور جس کی فائل اس آلے پر نہیں اسے دوبارہ جاری کرنا ہوگا۔',
      zero: 'ابھی کوئی رسائی جاری نہیں ہوئی۔',
    );
    return '$_temp0';
  }

  @override
  String patchWarpAnswersCaught(String region, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count پتے',
      one: '$count پتا',
    );
    return 'WARP جواب دے رہا ہے · $region · $_temp0';
  }

  @override
  String serverPatchIsolated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ایکسیس الگ ہیں',
      one: 'ایک ایکسیس الگ ہے',
      zero: 'کچھ الگ نہیں کیا گیا',
    );
    return '$_temp0';
  }

  @override
  String portRangeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count پورٹس',
      one: 'ایک پورٹ',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingHops(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count تبدیلیاں',
      one: 'ایک تبدیلی',
      zero: 'ابھی کوئی تبدیلی نہیں',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingReverts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count واپس آئے',
      one: 'ایک واپس آیا',
    );
    return '$_temp0';
  }

  @override
  String importServersAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count سرورز شامل کیے گئے',
      one: '$count سرور شامل کیا گیا',
    );
    return '$_temp0';
  }

  @override
  String subscriptionDaysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count دن باقی',
      one: '$count دن باقی',
    );
    return '$_temp0';
  }

  @override
  String subscriptionIntervalHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'ہر $hours گھنٹے',
      one: 'ہر گھنٹے',
    );
    return '$_temp0';
  }

  @override
  String subscriptionSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count سرورز چھوڑ دیے گئے: معاونت نہیں',
      one: '$count سرور چھوڑ دیا گیا: معاونت نہیں',
    );
    return '$_temp0';
  }

  @override
  String momentMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count منٹ پہلے',
      one: 'ایک منٹ پہلے',
    );
    return '$_temp0';
  }

  @override
  String momentHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count گھنٹے پہلے',
      one: 'ایک گھنٹہ پہلے',
    );
    return '$_temp0';
  }

  @override
  String momentDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count دن پہلے',
      one: 'ایک دن پہلے',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresIn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count دن میں ختم',
      one: 'ایک دن میں ختم',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresInHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count گھنٹوں میں ختم',
      one: 'ایک گھنٹے کے اندر ختم',
    );
    return '$_temp0';
  }

  @override
  String serverPatchDeadlines(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'مدت والے ایکسیس: $count',
      zero: 'کسی ایکسیس کی مدت مقرر نہیں',
    );
    return '$_temp0';
  }

  @override
  String backupRestoredSkippedLaterFormat(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count سرور چھوڑ دیے گئے: ایپ کا نیا ورژن درکار ہے',
      one: '1 سرور چھوڑ دیا گیا: ایپ کا نیا ورژن درکار ہے',
    );
    return '$_temp0';
  }

  @override
  String loggingSearchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count سطریں',
      one: '$count سطر',
    );
    return '$_temp0';
  }

  @override
  String appGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ایپس',
      one: '$count ایپ',
    );
    return '$_temp0';
  }

  @override
  String appSplitFolderPrograms(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'فولڈر میں $count پروگرام',
      one: 'فولڈر میں $count پروگرام',
    );
    return '$_temp0';
  }

  @override
  String appSplitRemovedApps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'منتخب کردہ $count ایپس اب انسٹال نہیں ہیں اور فہرست سے ہٹا دی گئیں',
    );
    return '$_temp0';
  }

  @override
  String appSplitMissingApps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count منتخب ایپس اس وقت انسٹال نہیں ہیں۔ فہرست انہیں رکھتی ہے: اپ ڈیٹ انہیں لمحے بھر میں دوبارہ انسٹال کر دیتی ہے۔',
      one: '1 منتخب ایپ اس وقت انسٹال نہیں ہے۔ فہرست اسے رکھتی ہے: اپ ڈیٹ اسے لمحے بھر میں دوبارہ انسٹال کر دیتی ہے۔',
    );
    return '$_temp0';
  }

  @override
  String appListImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'فائل میں $count ایپس ہیں۔',
      one: 'فائل میں 1 ایپ ہے۔',
    );
    return '$_temp0';
  }

  @override
  String appListImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ایپس درآمد ہوئیں',
      one: '1 ایپ درآمد ہوئی',
    );
    return '$_temp0';
  }

  @override
  String appListImportOtherPlatform(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'فائل میں دوسرے پلیٹ فارم کا انتخاب ہے: $count اندراجات، جو یہاں کچھ نہیں کہتے۔',
      one: 'فائل میں دوسرے پلیٹ فارم کا انتخاب ہے: 1 اندراج، جو یہاں کچھ نہیں کہتا۔',
    );
    return '$_temp0';
  }

  @override
  String appListMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ان میں سے $count یہاں نہیں ملیں اور شامل نہیں کی جائیں گی:',
      one: 'ان میں سے 1 یہاں نہیں ملی اور شامل نہیں کی جائے گی:',
    );
    return '$_temp0';
  }

  @override
  String appListUnreachable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'ان میں سے $count ایسے ڈرائیو پر ہیں جو ابھی منسلک نہیں؛ ان کے راستے جوں کے توں رکھے گئے:',
      one: 'ان میں سے 1 ایسے ڈرائیو پر ہے جو ابھی منسلک نہیں؛ اس کا راستہ جوں کا توں رکھا گیا:',
    );
    return '$_temp0';
  }

  @override
  String splitRuleCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count قواعد',
      one: '1 قاعدہ',
      zero: 'کوئی قاعدہ نہیں',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'فائل میں $count سائٹیں ہیں۔',
      one: 'فائل میں 1 سائٹ ہے۔',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count قواعد درآمد ہوئے',
      one: '1 قاعدہ درآمد ہوا',
    );
    return '$_temp0';
  }

  @override
  String splitRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count اندراج چھوڑ دیے گئے',
      one: '1 اندراج چھوڑ دیا گیا',
    );
    return '$_temp0';
  }

  @override
  String splitRulesExportResolving(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'AmneziaVPN کے لیے $count ناموں کے پتے تلاش ہو رہے ہیں...',
      one: 'AmneziaVPN کے لیے $count نام کے پتے تلاش ہو رہے ہیں...',
    );
    return '$_temp0';
  }

  @override
  String ruleListNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count نام',
      one: '1 نام',
    );
    return '$_temp0';
  }

  @override
  String ruleListZones(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count زون',
      one: '1 زون',
    );
    return '$_temp0';
  }

  @override
  String ruleManyRead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'اصول: $count',
      one: 'ایک اصول',
      zero: 'ابھی کچھ نہیں پڑھا گیا',
    );
    return '$_temp0';
  }

  @override
  String applicationTrustedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'نیٹ ورک: $count',
      zero: 'ابھی کوئی نہیں',
    );
    return '$_temp0';
  }

  @override
  String xrayOwnSiteFiles(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count فائلیں، $size',
      one: '$count فائل، $size',
    );
    return '$_temp0';
  }

  @override
  String sessionStateRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count کنکشن بغیر قاعدے کے گزرے',
      one: '1 کنکشن بغیر قاعدے کے گزرا',
    );
    return '$_temp0';
  }

  @override
  String sessionStateAppBlockShort(int named, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '$total میں سے $named ایپس بلاک کی گئیں',
    );
    return '$_temp0';
  }

  @override
  String keyAppsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ایپلیکیشنز',
      one: '1 ایپلیکیشن',
      zero: 'کوئی ایپلیکیشن نہیں',
    );
    return '$_temp0';
  }

  @override
  String serverPatchLimits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count رسائیوں پر حد ہے',
      one: 'ایک رسائی پر حد ہے',
      zero: 'کسی رسائی پر حد نہیں',
    );
    return '$_temp0';
  }

  @override
  String serverPatchChained(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count رسائیاں زنجیر سے گزرتی ہیں',
      one: 'ایک رسائی زنجیر سے گزرتی ہے',
      zero: 'کوئی زنجیر سے نہیں گزرتا',
    );
    return '$_temp0';
  }

  @override
  String dpiFactServices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count سروسز',
      one: 'ایک سروس',
      zero: 'کوئی سروس نہیں',
    );
    return '$_temp0';
  }

  @override
  String dpiAutoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count نام',
      one: 'ایک نام',
      zero: 'کچھ نہیں',
    );
    return '$_temp0';
  }

  @override
  String dpiSketchPieces(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ہینڈشیک $count ٹکڑوں میں جاتا ہے',
    );
    return '$_temp0';
  }

  @override
  String splitRoutesNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'سرنگ اٹھتے وقت یہ قواعد ≈$count راستے بن جاتے ہیں اور اُنہی کے ساتھ ہٹ جاتے ہیں۔',
      one:
          'سرنگ اٹھتے وقت یہ قواعد ≈$count راستہ بن جاتے ہیں اور اُسی کے ساتھ ہٹ جاتے ہیں۔',
    );
    return '$_temp0';
  }

  @override
  String proxyClients(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'منسلک آلات: $count',
      one: 'ایک آلہ منسلک ہے',
      zero: 'کوئی منسلک نہیں',
    );
    return '$_temp0';
  }

  @override
  String geoCountriesSummary(int count, String ranges) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ممالک: $count',
      one: 'ایک ملک',
    );
    return '$_temp0 · $ranges';
  }

  @override
  String geoCountriesRanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count رینجز',
      one: '1 رینج',
      zero: 'کوئی رینج نہیں',
    );
    return '$_temp0';
  }

  @override
  String splitDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count قواعد حذف ہوئے',
      one: '$count قاعدہ حذف ہوا',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count کاپیاں',
      one: '1 کاپی',
      zero: 'کوئی کاپی نہیں',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count کاپیاں حذف ہوئیں',
      one: '1 کاپی حذف ہوئی',
    );
    return '$_temp0';
  }

  @override
  String aboutSecretHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count بار اور',
      one: '$count بار اور',
    );
    return '$_temp0';
  }

  @override
  String profileDraftChanged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count حصے بدلے، ابھی کچھ لاگو نہیں ہوا',
      one: '1 حصہ بدلا، ابھی کچھ لاگو نہیں ہوا',
    );
    return '$_temp0';
  }
}

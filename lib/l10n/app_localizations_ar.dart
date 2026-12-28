// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';
import 'string_tables.dart';

// ignore_for_file: type=lint

/// The translations for Arabic (`ar`).
class AppLocalizationsAr extends AppLocalizations {
  AppLocalizationsAr(MessageTable messages, [String locale = 'ar'])
    : super(locale, messages);

  @override
  String fallbackScopeReach(int ways, int servers) {
    String _temp0 = intl.Intl.pluralLogic(
      ways,
      locale: localeName,
      other: '$ways منفذ دخول',
      many: '$ways منفذ دخول',
      few: '$ways منافذ دخول',
      two: 'منفذا دخول',
      one: 'منفذ دخول واحد',
      zero: 'لا منافذ دخول',
    );
    return '$_temp0، الخوادم: $servers';
  }

  @override
  String serverGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count خادم',
      many: '$count خادمًا',
      few: '$count خوادم',
      two: 'خادمان',
      one: 'خادم واحد',
    );
    return '$_temp0';
  }

  @override
  String serversRemovedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'حُذف $count خادم',
      many: 'حُذف $count خادمًا',
      few: 'حُذفت $count خوادم',
      two: 'حُذف خادمان',
      one: 'حُذف خادم واحد',
      zero: 'حُذف $count خادم',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeReissue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'الوصولات المُصدرة: $count. ستظل تعمل كما هي؛ أعد إصدارها كي يصلها التغيير.',
      zero: 'لم يُصدر أي وصول بعد، فلا شيء لإعادة إصداره.',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeIpv6PerAccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'الوصولات المُصدرة: $count. ستظل تعمل عبر IPv4. يمنحها زر «إضافة IPv6» في بطاقة الوصول عنوانًا، أما الوصول الذي لا يوجد ملفه على هذا الجهاز فيجب إصداره من جديد.',
      zero: 'لم يُصدر أي وصول بعد.',
    );
    return '$_temp0';
  }

  @override
  String patchWarpAnswersCaught(String region, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count عنوان',
      many: '$count عنوانًا',
      few: '$count عناوين',
      two: 'عنوانان',
      one: 'عنوان واحد',
    );
    return 'WARP يجيب · $region · $_temp0';
  }

  @override
  String serverPatchIsolated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count وصول معزول',
      many: '$count وصولاً معزولاً',
      few: '$count وصولات معزولة',
      two: 'وصولان معزولان',
      one: 'وصول واحد معزول',
      zero: 'لا شيء معزول',
    );
    return '$_temp0';
  }

  @override
  String portRangeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count منفذ',
      many: '$count منفذاً',
      few: '$count منافذ',
      two: 'منفذان',
      one: 'منفذ واحد',
      zero: 'لا منافذ',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingHops(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count انتقال',
      many: '$count انتقالاً',
      few: '$count انتقالات',
      two: 'انتقالان',
      one: 'انتقال واحد',
      zero: 'لا انتقالات بعد',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingReverts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count عودة',
      many: '$count عودة',
      few: '$count عودات',
      two: 'عودتان',
      one: 'عودة واحدة',
      zero: 'لا عودة',
    );
    return '$_temp0';
  }

  @override
  String importServersAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'أُضيف $count خادم',
      many: 'أُضيف $count خادمًا',
      few: 'أُضيفت $count خوادم',
      two: 'أُضيف خادمان',
      one: 'أُضيف خادم واحد',
    );
    return '$_temp0';
  }

  @override
  String subscriptionDaysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count يوم متبقٍ',
      many: '$count يومًا متبقيًا',
      few: '$count أيام متبقية',
      two: 'يومان متبقيان',
      one: 'يوم واحد متبقٍ',
      zero: '$count يوم متبقٍ',
    );
    return '$_temp0';
  }

  @override
  String subscriptionIntervalHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: 'كل $hours ساعة',
      many: 'كل $hours ساعة',
      few: 'كل $hours ساعات',
      two: 'كل ساعتين',
      one: 'كل ساعة',
    );
    return '$_temp0';
  }

  @override
  String subscriptionSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'تُرك $count خادم: غير مدعوم',
      many: 'تُرك $count خادمًا: غير مدعوم',
      few: 'تُركت $count خوادم: غير مدعومة',
      two: 'تُرك خادمان: غير مدعومين',
      one: 'تُرك خادم واحد: غير مدعوم',
    );
    return '$_temp0';
  }

  @override
  String momentMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'قبل $count دقيقة',
      many: 'قبل $count دقيقة',
      few: 'قبل $count دقائق',
      two: 'قبل دقيقتين',
      one: 'قبل دقيقة',
    );
    return '$_temp0';
  }

  @override
  String momentHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'قبل $count ساعة',
      many: 'قبل $count ساعة',
      few: 'قبل $count ساعات',
      two: 'قبل ساعتين',
      one: 'قبل ساعة',
    );
    return '$_temp0';
  }

  @override
  String momentDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'قبل $count يوم',
      many: 'قبل $count يومًا',
      few: 'قبل $count أيام',
      two: 'قبل يومين',
      one: 'قبل يوم',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresIn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'تنتهي بعد $count يوم',
      many: 'تنتهي بعد $count يومًا',
      few: 'تنتهي بعد $count أيام',
      two: 'تنتهي بعد يومين',
      one: 'تنتهي بعد يوم',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresInHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'تنتهي بعد $count ساعة',
      many: 'تنتهي بعد $count ساعة',
      few: 'تنتهي بعد $count ساعات',
      two: 'تنتهي بعد ساعتين',
      one: 'تنتهي خلال ساعة',
    );
    return '$_temp0';
  }

  @override
  String serverPatchDeadlines(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'وصولات لها مهلة: $count',
      zero: 'لا وصول له مهلة',
    );
    return '$_temp0';
  }

  @override
  String backupRestoredSkippedLaterFormat(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'تم تخطي $count خادم: تتطلب إصدارًا أحدث من التطبيق',
      many: 'تم تخطي $count خادمًا: تتطلب إصدارًا أحدث من التطبيق',
      few: 'تم تخطي $count خوادم: تتطلب إصدارًا أحدث من التطبيق',
      two: 'تم تخطي خادمين: يتطلبان إصدارًا أحدث من التطبيق',
      one: 'تم تخطي خادم واحد: يتطلب إصدارًا أحدث من التطبيق',
    );
    return '$_temp0';
  }

  @override
  String loggingSearchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count سطر',
      many: '$count سطرًا',
      few: '$count أسطر',
      two: 'سطران',
      one: 'سطر واحد',
      zero: 'لا أسطر',
    );
    return '$_temp0';
  }

  @override
  String appGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count تطبيق',
      many: '$count تطبيقًا',
      few: '$count تطبيقات',
      two: 'تطبيقان',
      one: 'تطبيق واحد',
    );
    return '$_temp0';
  }

  @override
  String appSplitFolderPrograms(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count برنامج في المجلد',
      many: '$count برنامجًا في المجلد',
      few: '$count برامج في المجلد',
      two: 'برنامجان في المجلد',
      one: 'برنامج واحد في المجلد',
    );
    return '$_temp0';
  }

  @override
  String appSplitRemovedApps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'لم تعد $count من التطبيقات المختارة مثبتة وأُزيلت من القائمة',
    );
    return '$_temp0';
  }

  @override
  String appSplitMissingApps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count من التطبيقات المختارة غير مثبّتة الآن. تحتفظ بها القائمة: التحديث يعيد تثبيتها بعد لحظة.',
      one: 'تطبيق واحد مختار غير مثبّت الآن. تحتفظ به القائمة: التحديث يعيد تثبيته بعد لحظة.',
    );
    return '$_temp0';
  }

  @override
  String appListImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'في الملف $count تطبيق.',
      many: 'في الملف $count تطبيقًا.',
      few: 'في الملف $count تطبيقات.',
      two: 'في الملف تطبيقان.',
      one: 'في الملف تطبيق واحد.',
      zero: 'لا تطبيقات في الملف.',
    );
    return '$_temp0';
  }

  @override
  String appListImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'استُورد $count تطبيق',
      many: 'استُورد $count تطبيقًا',
      few: 'استُوردت $count تطبيقات',
      two: 'استُورد تطبيقان',
      one: 'استُورد تطبيق واحد',
      zero: 'لم تُستورد تطبيقات',
    );
    return '$_temp0';
  }

  @override
  String appListImportOtherPlatform(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'في الملف اختيار منصة أخرى: $count مدخلًا لا تعني شيئًا هنا.',
    );
    return '$_temp0';
  }

  @override
  String appListMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'لم يُعثر هنا على $count منها ولن تُضاف:',
    );
    return '$_temp0';
  }

  @override
  String appListUnreachable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '$count منها على وحدة تخزين غير متصلة الآن، وتُحفظ مساراتها كما هي:',
    );
    return '$_temp0';
  }

  @override
  String splitRuleCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count قاعدة',
      many: '$count قاعدة',
      few: '$count قواعد',
      two: 'قاعدتان',
      one: 'قاعدة واحدة',
      zero: 'لا توجد قواعد',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'في الملف $count موقع.',
      many: 'في الملف $count موقعًا.',
      few: 'في الملف $count مواقع.',
      two: 'في الملف موقعان.',
      one: 'في الملف موقع واحد.',
      zero: 'لا مواقع في الملف.',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'استُوردت $count قاعدة',
      many: 'استُوردت $count قاعدة',
      few: 'استُوردت $count قواعد',
      two: 'استُوردت قاعدتان',
      one: 'استُوردت قاعدة واحدة',
      zero: 'لم تُستورد قواعد',
    );
    return '$_temp0';
  }

  @override
  String splitRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'تُخطي $count مدخل',
      many: 'تُخطي $count مدخلًا',
      few: 'تُخطيت $count مدخلات',
      two: 'تُخطي مدخلان',
      one: 'تُخطي مدخل واحد',
      zero: 'لم يُتخطَّ شيء',
    );
    return '$_temp0';
  }

  @override
  String splitRulesExportResolving(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'جارٍ البحث عن عناوين $count اسم لأجل AmneziaVPN...',
      many: 'جارٍ البحث عن عناوين $count اسمًا لأجل AmneziaVPN...',
      few: 'جارٍ البحث عن عناوين $count أسماء لأجل AmneziaVPN...',
      two: 'جارٍ البحث عن عناوين اسمين لأجل AmneziaVPN...',
      one: 'جارٍ البحث عن عناوين اسم واحد لأجل AmneziaVPN...',
      zero: 'جارٍ البحث عن عناوين $count اسم لأجل AmneziaVPN...',
    );
    return '$_temp0';
  }

  @override
  String ruleListNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count اسم',
      many: '$count اسمًا',
      few: '$count أسماء',
      two: 'اسمان',
      one: 'اسم واحد',
    );
    return '$_temp0';
  }

  @override
  String ruleListZones(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count نطاق',
      many: '$count نطاقًا',
      few: '$count نطاقات',
      two: 'نطاقان',
      one: 'نطاق واحد',
    );
    return '$_temp0';
  }

  @override
  String ruleManyRead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'القواعد: $count',
      one: 'قاعدة واحدة',
      zero: 'لم يُقرأ شيء بعد',
    );
    return '$_temp0';
  }

  @override
  String applicationTrustedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'الشبكات: $count',
      zero: 'لا شيء بعد',
    );
    return '$_temp0';
  }

  @override
  String xrayOwnSiteFiles(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ملف، $size',
      many: '$count ملفًا، $size',
      few: '$count ملفات، $size',
      two: 'ملفان، $size',
      one: 'ملف واحد، $size',
      zero: '$count ملف، $size',
    );
    return '$_temp0';
  }

  @override
  String sessionStateRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count اتصال مرّ دون قاعدة',
      many: '$count اتصالاً مرّ دون قاعدة',
      few: '$count اتصالات مرّت دون قاعدة',
      two: 'اتصالان مرّا دون قاعدة',
      one: 'اتصال واحد مرّ دون قاعدة',
      zero: 'لم يمر أي اتصال دون قاعدة',
    );
    return '$_temp0';
  }

  @override
  String sessionStateAppBlockShort(int named, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'تم حظر $named من أصل $total من التطبيقات',
    );
    return '$_temp0';
  }

  @override
  String keyAppsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count تطبيق',
      many: '$count تطبيقًا',
      few: '$count تطبيقات',
      two: 'تطبيقان',
      one: 'تطبيق واحد',
      zero: 'لا تطبيقات',
    );
    return '$_temp0';
  }

  @override
  String serverPatchLimits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count وصول له حد',
      many: '$count وصولًا لها حد',
      few: '$count أوصال لها حد',
      two: 'وصولان لهما حد',
      one: 'وصول واحد له حد',
      zero: 'لا حد على أي وصول',
    );
    return '$_temp0';
  }

  @override
  String serverPatchChained(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count وصولات تمر عبر السلسلة',
      one: 'وصول واحد يمر عبر السلسلة',
      zero: 'لا أحد يمر عبر السلسلة',
    );
    return '$_temp0';
  }

  @override
  String dpiFactServices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count خدمة',
      many: '$count خدمة',
      few: '$count خدمات',
      two: 'خدمتان',
      one: 'خدمة واحدة',
      zero: 'بلا خدمات',
    );
    return '$_temp0';
  }

  @override
  String dpiAutoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count اسم',
      many: '$count اسمًا',
      few: '$count أسماء',
      two: 'اسمان',
      one: 'اسم واحد',
      zero: 'لا شيء',
    );
    return '$_temp0';
  }

  @override
  String dpiSketchPieces(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'تخرج المصافحة في $count قطعة',
      many: 'تخرج المصافحة في $count قطعة',
      few: 'تخرج المصافحة في $count قطع',
      two: 'تخرج المصافحة في قطعتين',
    );
    return '$_temp0';
  }

  @override
  String splitRoutesNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'تصير هذه القواعد ≈$count مسار عند رفع النفق وتُزال معه.',
      many: 'تصير هذه القواعد ≈$count مسارًا عند رفع النفق وتُزال معه.',
      few: 'تصير هذه القواعد ≈$count مسارات عند رفع النفق وتُزال معه.',
      two: 'تصير هذه القواعد مسارين عند رفع النفق ويُزالان معه.',
      one: 'تصير هذه القواعد مسارًا واحدًا عند رفع النفق ويُزال معه.',
      zero: 'تصير هذه القواعد ≈$count مسارًا عند رفع النفق وتُزال معه.',
    );
    return '$_temp0';
  }

  @override
  String proxyClients(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'الأجهزة المتصلة: $count',
      one: 'جهاز واحد متصل',
      zero: 'لا أحد متصل',
    );
    return '$_temp0';
  }

  @override
  String geoCountriesSummary(int count, String ranges) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'البلدان: $count',
      one: 'بلد واحد',
    );
    return '$_temp0 · $ranges';
  }

  @override
  String geoCountriesRanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count نطاق',
      zero: 'لا نطاقات',
    );
    return '$_temp0';
  }

  @override
  String splitDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'حُذفت $count قاعدة',
      many: 'حُذفت $count قاعدة',
      few: 'حُذفت $count قواعد',
      two: 'حُذفت قاعدتان',
      one: 'حُذفت قاعدة واحدة',
      zero: 'حُذفت $count قاعدة',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count نسخة',
      many: '$count نسخة',
      few: '$count نسخ',
      two: 'نسختان',
      one: 'نسخة واحدة',
      zero: 'لا توجد نسخ',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'حُذفت $count نسخة',
      many: 'حُذفت $count نسخة',
      few: 'حُذفت $count نسخ',
      two: 'حُذفت نسختان',
      one: 'حُذفت نسخة واحدة',
    );
    return '$_temp0';
  }

  @override
  String aboutSecretHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count نقرة أخرى',
      many: '$count نقرة أخرى',
      few: '$count نقرات أخرى',
      two: 'نقرتان أخريان',
      one: 'نقرة واحدة أخرى',
      zero: 'لم يبقَ شيء',
    );
    return '$_temp0';
  }

  @override
  String profileDraftChanged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'تغيّر $count قسمًا، ولم يُطبَّق شيء بعد',
      few: 'تغيّرت $count أقسام، ولم يُطبَّق شيء بعد',
      two: 'تغيّر قسمان، ولم يُطبَّق شيء بعد',
      one: 'تغيّر قسم واحد، ولم يُطبَّق شيء بعد',
    );
    return '$_temp0';
  }
}

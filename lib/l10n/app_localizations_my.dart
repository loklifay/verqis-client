// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';
import 'string_tables.dart';

// ignore_for_file: type=lint

/// The translations for Burmese (`my`).
class AppLocalizationsMy extends AppLocalizations {
  AppLocalizationsMy(MessageTable messages, [String locale = 'my'])
    : super(locale, messages);

  @override
  String fallbackScopeReach(int ways, int servers) {
    String _temp0 = intl.Intl.pluralLogic(
      ways,
      locale: localeName,
      other: 'ဝင်ပေါက် $ways ခု',
    );
    return '$_temp0၊ ဆာဗာ: $servers';
  }

  @override
  String serverGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဆာဗာ $count ခု',
    );
    return '$_temp0';
  }

  @override
  String serversRemovedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဆာဗာ $count ခု ဖျက်ပြီး',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeReissue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'ထုတ်ပြီးသော ဝင်ရောက်ခွင့်: $count ခု။ ၎င်းတို့မှာ ရှိသည်အတိုင်း ဆက်အလုပ်လုပ်မည်။ ပြောင်းလဲမှု ရောက်စေရန် ပြန်ထုတ်ပါ။',
      zero: 'ဝင်ရောက်ခွင့် တစ်ခုမျှ မထုတ်ရသေးသဖြင့် ပြန်ထုတ်စရာ မရှိပါ။',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeIpv6PerAccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'ထုတ်ပြီးသော ဝင်ရောက်ခွင့်: $count ခု။ ၎င်းတို့သည် IPv4 ဖြင့် ဆက်အလုပ်လုပ်မည်။ ဝင်ရောက်ခွင့်ကတ်ရှိ «IPv6 ထည့်ရန်» က လိပ်စာ ပေးသည်။ ဤစက်တွင် ဖိုင်မရှိသော ဝင်ရောက်ခွင့်ကို ပြန်ထုတ်ရမည်။',
      zero: 'ဝင်ရောက်ခွင့် တစ်ခုမျှ မထုတ်ရသေးပါ။',
    );
    return '$_temp0';
  }

  @override
  String patchWarpAnswersCaught(String region, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'လိပ်စာ $count ခု',
    );
    return 'WARP တုံ့ပြန်သည် · $region · $_temp0';
  }

  @override
  String serverPatchIsolated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဝင်ရောက်ခွင့် $count ခု သီးခြားထားသည်',
      zero: 'ဘာမျှ သီးခြားမထားပါ',
    );
    return '$_temp0';
  }

  @override
  String portRangeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Port $count ခု',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingHops(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ခုန်ကူးမှု $count ကြိမ်',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingReverts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ကြိမ် ပြန်လှည့်',
    );
    return '$_temp0';
  }

  @override
  String importServersAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဆာဗာ $count ခု ထည့်ပြီး',
    );
    return '$_temp0';
  }

  @override
  String subscriptionDaysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ရက် ကျန်',
    );
    return '$_temp0';
  }

  @override
  String subscriptionIntervalHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '$hours နာရီတိုင်း',
    );
    return '$_temp0';
  }

  @override
  String subscriptionSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဆာဗာ $count ခု ချန်ထားသည်- မပံ့ပိုးပါ',
    );
    return '$_temp0';
  }

  @override
  String momentMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'လွန်ခဲ့သော $count မိနစ်',
    );
    return '$_temp0';
  }

  @override
  String momentHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'လွန်ခဲ့သော $count နာရီ',
    );
    return '$_temp0';
  }

  @override
  String momentDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'လွန်ခဲ့သော $count ရက်',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresIn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ရက်အတွင်း ကုန်ဆုံးမည်',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresInHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count နာရီအတွင်း ကုန်ဆုံးမည်',
    );
    return '$_temp0';
  }

  @override
  String serverPatchDeadlines(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'သက်တမ်းရှိသော ဝင်ရောက်ခွင့် $count ခု',
      zero: 'သက်တမ်းသတ်မှတ်ထားသော ဝင်ရောက်ခွင့် မရှိပါ',
    );
    return '$_temp0';
  }

  @override
  String backupRestoredSkippedLaterFormat(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဆာဗာ $count ခုကို ကျော်လိုက်သည်- အက်ပ်ဗားရှင်းအသစ် လိုအပ်သည်',
    );
    return '$_temp0';
  }

  @override
  String loggingSearchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ကြောင်း',
    );
    return '$_temp0';
  }

  @override
  String appGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'အက်ပ် $count ခု',
    );
    return '$_temp0';
  }

  @override
  String appSplitFolderPrograms(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဖိုင်တွဲထဲရှိ ပရိုဂရမ် $count ခု',
    );
    return '$_temp0';
  }

  @override
  String appSplitRemovedApps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'ရွေးထားသော အက်ပ် $count ခု မတပ်ဆင်ထားတော့သဖြင့် စာရင်းမှ ဖယ်ရှားလိုက်သည်',
    );
    return '$_temp0';
  }

  @override
  String appSplitMissingApps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'ရွေးထားသော app $count ခု ယခု ထည့်သွင်းမထားပါ။ စာရင်းက ၎င်းတို့ကို သိမ်းထားသည်- update က ခဏအတွင်း ပြန်ထည့်သွင်းပေးသည်။',
      one: 'ရွေးထားသော app 1 ခု ယခု ထည့်သွင်းမထားပါ။ စာရင်းက ၎င်းကို သိမ်းထားသည်- update က ခဏအတွင်း ပြန်ထည့်သွင်းပေးသည်။',
    );
    return '$_temp0';
  }

  @override
  String appListImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဤဖိုင်တွင် အက်ပ် $count ခု ရှိသည်။',
    );
    return '$_temp0';
  }

  @override
  String appListImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'အက်ပ် $count ခု သွင်းယူပြီး',
    );
    return '$_temp0';
  }

  @override
  String appListImportOtherPlatform(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'ဤဖိုင်တွင် အခြားပလက်ဖောင်း၏ ရွေးချယ်မှု $count ခု ပါပြီး ဤနေရာတွင် အဓိပ္ပာယ် မရှိပါ။',
    );
    return '$_temp0';
  }

  @override
  String appListMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ယင်းတို့အနက် $count ခုကို ဤနေရာတွင် မတွေ့သဖြင့် ထည့်မည် မဟုတ်ပါ:',
    );
    return '$_temp0';
  }

  @override
  String appListUnreachable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'ယင်းတို့အနက် $count ခုသည် ယခု မချိတ်ဆက်ထားသော ဒရိုက်ဗ်ပေါ်တွင် ရှိပြီး လမ်းကြောင်းများကို ရှိသည့်အတိုင်း ထားသည်:',
    );
    return '$_temp0';
  }

  @override
  String splitRuleCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'စည်းမျဉ်း $count ခု',
      one: 'စည်းမျဉ်း 1 ခု',
      zero: 'စည်းမျဉ်း မရှိပါ',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဤဖိုင်တွင် ဆိုက် $count ခု ရှိသည်။',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'စည်းမျဉ်း $count ခု သွင်းယူပြီး',
    );
    return '$_temp0';
  }

  @override
  String splitRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ခုကို ကျော်လိုက်သည်',
    );
    return '$_temp0';
  }

  @override
  String splitRulesExportResolving(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'AmneziaVPN အတွက် အမည် $count ခု၏ လိပ်စာများကို ရှာနေသည်...',
    );
    return '$_temp0';
  }

  @override
  String ruleListNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'အမည် $count ခု',
      one: 'အမည် 1 ခု',
    );
    return '$_temp0';
  }

  @override
  String ruleListZones(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဇုန် $count ခု',
      one: 'ဇုန် 1 ခု',
    );
    return '$_temp0';
  }

  @override
  String ruleManyRead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'စည်းမျဉ်း: $count',
      one: 'စည်းမျဉ်း တစ်ခု',
      zero: 'မဖတ်ရသေး',
    );
    return '$_temp0';
  }

  @override
  String applicationTrustedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ကွန်ရက်: $count',
      zero: 'မရှိသေး',
    );
    return '$_temp0';
  }

  @override
  String xrayOwnSiteFiles(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဖိုင် $count ခု၊ $size',
    );
    return '$_temp0';
  }

  @override
  String sessionStateRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'စည်းမျဉ်းမပါဘဲ ချိတ်ဆက်မှု $count ခု ဖြတ်သွားသည်',
      one: 'စည်းမျဉ်းမပါဘဲ ချိတ်ဆက်မှု ၁ ခု ဖြတ်သွားသည်',
    );
    return '$_temp0';
  }

  @override
  String sessionStateAppBlockShort(int named, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: 'အက်ပ် $total ခုအနက် $named ခုကို ပိတ်ထားသည်',
    );
    return '$_temp0';
  }

  @override
  String keyAppsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'အက်ပ် $count ခု',
      one: 'အက်ပ် 1 ခု',
      zero: 'အက်ပ် မရှိပါ',
    );
    return '$_temp0';
  }

  @override
  String serverPatchLimits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ကန့်သတ်ချက်ရှိသော ဝင်ရောက်ခွင့် $count ခု',
      one: 'ကန့်သတ်ချက်ရှိသော ဝင်ရောက်ခွင့် 1 ခု',
      zero: 'ကန့်သတ်ချက်ရှိသော ဝင်ရောက်ခွင့် မရှိပါ',
    );
    return '$_temp0';
  }

  @override
  String serverPatchChained(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဝင်ရောက်ခွင့် $count ခု ကွင်းဆက်ကို ဖြတ်သွားသည်',
      zero: 'ကွင်းဆက်ကို ဖြတ်သွားသူ မရှိပါ',
    );
    return '$_temp0';
  }

  @override
  String dpiFactServices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ဝန်ဆောင်မှု $count ခု',
      zero: 'ဝန်ဆောင်မှု မရှိ',
    );
    return '$_temp0';
  }

  @override
  String dpiAutoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'အမည် $count ခု',
      zero: 'မရှိပါ',
    );
    return '$_temp0';
  }

  @override
  String dpiSketchPieces(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'Handshake ကို အပိုင်း $count ပိုင်းဖြင့် ပို့သည်',
    );
    return '$_temp0';
  }

  @override
  String splitRoutesNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          'ဤစည်းမျဉ်းများသည် ဥမင်တက်လာချိန်တွင် လမ်းကြောင်း ≈$count ခုဖြစ်လာပြီး ဥမင်နှင့်အတူ ပြန်ဖယ်ရှားခံရသည်။',
    );
    return '$_temp0';
  }

  @override
  String proxyClients(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ချိတ်ဆက်ထားသော စက်: $count',
      one: 'စက်တစ်လုံး ချိတ်ဆက်ထား',
      zero: 'မည်သူမျှ မချိတ်ဆက်ထား',
    );
    return '$_temp0';
  }

  @override
  String geoCountriesSummary(int count, String ranges) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'နိုင်ငံ: $count',
      one: 'နိုင်ငံ တစ်ခု',
    );
    return '$_temp0 · $ranges';
  }

  @override
  String geoCountriesRanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'အပိုင်းအခြား $count ခု',
      zero: 'အပိုင်းအခြားမရှိ',
    );
    return '$_temp0';
  }

  @override
  String splitDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'စည်းမျဉ်း $count ခု ဖျက်ပြီး',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'မိတ္တူ $count ခု',
      zero: 'မိတ္တူ မရှိ',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'မိတ္တူ $count ခု ဖျက်ပြီး',
    );
    return '$_temp0';
  }

  @override
  String aboutSecretHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'နောက်ထပ် $count ကြိမ်',
    );
    return '$_temp0';
  }

  @override
  String profileDraftChanged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'အပိုင်း $count ခု ပြောင်းထားပြီး ဘာမှ အသုံးမပြုရသေးပါ',
    );
    return '$_temp0';
  }
}

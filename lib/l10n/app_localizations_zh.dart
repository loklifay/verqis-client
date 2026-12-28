// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';
import 'string_tables.dart';

// ignore_for_file: type=lint

/// The translations for Chinese (`zh`).
class AppLocalizationsZh extends AppLocalizations {
  AppLocalizationsZh(MessageTable messages, [String locale = 'zh'])
    : super(locale, messages);

  @override
  String fallbackScopeReach(int ways, int servers) {
    String _temp0 = intl.Intl.pluralLogic(
      ways,
      locale: localeName,
      other: '$ways 个入口',
    );
    return '$_temp0，服务器：$servers';
  }

  @override
  String serverGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 台服务器',
    );
    return '$_temp0';
  }

  @override
  String serversRemovedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已删除 $count 台服务器',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeReissue(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已发放的访问凭据：$count 个。它们会照旧工作；若要让改动生效，请重新发放。',
      zero: '尚未发放任何访问凭据，无需重新发放。',
    );
    return '$_temp0';
  }

  @override
  String serverPatchNoticeIpv6PerAccess(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other:
          '已发放的访问凭据：$count 个。它们会继续通过 IPv4 工作。访问卡片上的“添加 IPv6”可为其分配地址，文件不在本设备上的访问需要重新发放。',
      zero: '尚未发放任何访问凭据。',
    );
    return '$_temp0';
  }

  @override
  String patchWarpAnswersCaught(String region, int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个地址',
    );
    return 'WARP 有响应 · $region · $_temp0';
  }

  @override
  String serverPatchIsolated(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已隔离 $count 个访问',
      zero: '没有隔离任何访问',
    );
    return '$_temp0';
  }

  @override
  String portRangeCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个端口',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingHops(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '跳转 $count 次',
      zero: '尚未跳转',
    );
    return '$_temp0';
  }

  @override
  String portRangeHoppingReverts(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '其中 $count 次退回',
    );
    return '$_temp0';
  }

  @override
  String importServersAdded(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已添加 $count 台服务器',
    );
    return '$_temp0';
  }

  @override
  String subscriptionDaysLeft(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '剩余 $count 天',
    );
    return '$_temp0';
  }

  @override
  String subscriptionIntervalHours(int hours) {
    String _temp0 = intl.Intl.pluralLogic(
      hours,
      locale: localeName,
      other: '每 $hours 小时',
    );
    return '$_temp0';
  }

  @override
  String subscriptionSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已跳过 $count 台服务器：不受支持',
    );
    return '$_temp0';
  }

  @override
  String momentMinutesAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 分钟前',
    );
    return '$_temp0';
  }

  @override
  String momentHoursAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 小时前',
    );
    return '$_temp0';
  }

  @override
  String momentDaysAgo(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 天前',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresIn(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 天后到期',
    );
    return '$_temp0';
  }

  @override
  String clientsExpiresInHours(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 小时后到期',
    );
    return '$_temp0';
  }

  @override
  String serverPatchDeadlines(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '设有期限的访问：$count 个',
      zero: '没有访问设置了期限',
    );
    return '$_temp0';
  }

  @override
  String backupRestoredSkippedLaterFormat(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已跳过 $count 台服务器：需要更新版本的应用',
    );
    return '$_temp0';
  }

  @override
  String loggingSearchMatches(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 行',
    );
    return '$_temp0';
  }

  @override
  String appGroupCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个应用',
    );
    return '$_temp0';
  }

  @override
  String appSplitFolderPrograms(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '文件夹中有 $count 个程序',
    );
    return '$_temp0';
  }

  @override
  String appSplitRemovedApps(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已选择的 $count 个应用不再安装，已从列表中移除',
    );
    return '$_temp0';
  }

  @override
  String appSplitMissingApps(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '有 $count 个已选应用当前未安装。列表会保留它们：更新会在片刻后重新安装。',
      one: '有 1 个已选应用当前未安装。列表会保留它：更新会在片刻后重新安装。',
    );
    return '$_temp0';
  }

  @override
  String appListImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '文件里有 $count 个应用。',
    );
    return '$_temp0';
  }

  @override
  String appListImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已导入 $count 个应用',
    );
    return '$_temp0';
  }

  @override
  String appListImportOtherPlatform(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '文件里是另一个平台的选择：$count 条在这里没有意义。',
    );
    return '$_temp0';
  }

  @override
  String appListMissing(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '其中 $count 个在这里找不到，不会加入：',
    );
    return '$_temp0';
  }

  @override
  String appListUnreachable(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '其中 $count 个在当前未连接的卷上，路径按原样保留：',
    );
    return '$_temp0';
  }

  @override
  String splitRuleCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 条规则',
      one: '1 条规则',
      zero: '没有规则',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImportMessage(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '文件里有 $count 个站点。',
    );
    return '$_temp0';
  }

  @override
  String splitRulesImported(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已导入 $count 条规则',
    );
    return '$_temp0';
  }

  @override
  String splitRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已跳过 $count 条',
    );
    return '$_temp0';
  }

  @override
  String splitRulesExportResolving(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '正在为 AmneziaVPN 查找 $count 个名称的地址...',
    );
    return '$_temp0';
  }

  @override
  String ruleListNames(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个域名',
      one: '1 个域名',
    );
    return '$_temp0';
  }

  @override
  String ruleListZones(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个区域',
      one: '1 个区域',
    );
    return '$_temp0';
  }

  @override
  String ruleManyRead(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '规则：$count',
      one: '1 条规则',
      zero: '尚未识别',
    );
    return '$_temp0';
  }

  @override
  String applicationTrustedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '网络：$count',
      zero: '暂无',
    );
    return '$_temp0';
  }

  @override
  String xrayOwnSiteFiles(int count, String size) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个文件,$size',
    );
    return '$_temp0';
  }

  @override
  String sessionStateRulesSkipped(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 条连接未匹配规则',
      one: '1 条连接未匹配规则',
    );
    return '$_temp0';
  }

  @override
  String sessionStateAppBlockShort(int named, int total) {
    String _temp0 = intl.Intl.pluralLogic(
      total,
      locale: localeName,
      other: '已屏蔽 $named/$total 个应用',
    );
    return '$_temp0';
  }

  @override
  String keyAppsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个应用',
      one: '1 个应用',
      zero: '没有应用',
    );
    return '$_temp0';
  }

  @override
  String serverPatchLimits(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个访问设有限额',
      one: '1 个访问设有限额',
      zero: '没有访问设有限额',
    );
    return '$_temp0';
  }

  @override
  String serverPatchChained(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个访问经过链路',
      zero: '没有访问经过链路',
    );
    return '$_temp0';
  }

  @override
  String dpiFactServices(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个服务',
      zero: '无服务',
    );
    return '$_temp0';
  }

  @override
  String dpiAutoCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个名称',
      zero: '无',
    );
    return '$_temp0';
  }

  @override
  String dpiSketchPieces(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '握手分成 $count 段发出',
    );
    return '$_temp0';
  }

  @override
  String splitRoutesNotice(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '这些规则在隧道建立时会变成 ≈$count 条路由，并随隧道一起撤除。',
    );
    return '$_temp0';
  }

  @override
  String proxyClients(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已连接设备：$count',
      one: '已连接 1 台设备',
      zero: '无人连接',
    );
    return '$_temp0';
  }

  @override
  String geoCountriesSummary(int count, String ranges) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '国家：$count',
      one: '1 个国家',
    );
    return '$_temp0 · $ranges';
  }

  @override
  String geoCountriesRanges(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个区间',
      zero: '无区间',
    );
    return '$_temp0';
  }

  @override
  String splitDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已删除 $count 条规则',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count 个副本',
      zero: '没有副本',
    );
    return '$_temp0';
  }

  @override
  String backupCopiesDeleted(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已删除 $count 个副本',
    );
    return '$_temp0';
  }

  @override
  String aboutSecretHint(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '还差 $count 次',
    );
    return '$_temp0';
  }

  @override
  String profileDraftChanged(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '已更改 $count 个部分，尚未应用',
    );
    return '$_temp0';
  }
}

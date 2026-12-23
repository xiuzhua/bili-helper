// 系统自带的那些字（复制 / 粘贴、选日期、选时间、返回）换成中文，没有加新的依赖。
// 顺带把界面语言定成简体中文：不定的话，有些手机和 Windows 会拿日文字形来画「直、骨、门」这类字
import 'package:flutter/cupertino.dart'
    show CupertinoLocalizations, DefaultCupertinoLocalizations;
import 'package:flutter/foundation.dart' show SynchronousFuture;
import 'package:flutter/material.dart';

const zhLocale = Locale.fromSubtags(
  languageCode: 'zh',
  scriptCode: 'Hans',
  countryCode: 'CN',
);

const zhDelegates = <LocalizationsDelegate<dynamic>>[
  _Zh(),
  _ZhCupertino(),
  DefaultWidgetsLocalizations.delegate,
];

class _Zh extends LocalizationsDelegate<MaterialLocalizations> {
  const _Zh();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<MaterialLocalizations> load(Locale locale) =>
      // 立刻给，不然打开 App 的第一帧是空的
      SynchronousFuture(const ZhMaterial());
  @override
  bool shouldReload(_) => false;
}

class _ZhCupertino extends LocalizationsDelegate<CupertinoLocalizations> {
  const _ZhCupertino();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      DefaultCupertinoLocalizations.load(locale);
  @override
  bool shouldReload(_) => false;
}

String _p2(int n) => n.toString().padLeft(2, '0');
const _week = ['日', '一', '二', '三', '四', '五', '六'];

class ZhMaterial extends DefaultMaterialLocalizations {
  const ZhMaterial();

  // ---- 按钮 ----
  @override
  String get okButtonLabel => '确定';
  @override
  String get cancelButtonLabel => '取消';
  @override
  String get closeButtonLabel => '关闭';
  @override
  String get continueButtonLabel => '继续';
  @override
  String get saveButtonLabel => '保存';
  @override
  String get copyButtonLabel => '复制';
  @override
  String get cutButtonLabel => '剪切';
  @override
  String get pasteButtonLabel => '粘贴';
  @override
  String get selectAllButtonLabel => '全选';
  @override
  String get lookUpButtonLabel => '查询';
  @override
  String get searchWebButtonLabel => '搜索';
  @override
  String get shareButtonLabel => '分享';
  @override
  String get scanTextButtonLabel => '扫描文字';

  // ---- 提示和读屏 ----
  @override
  String get backButtonTooltip => '返回';
  @override
  String get closeButtonTooltip => '关闭';
  @override
  String get clearButtonTooltip => '清空';
  @override
  String get deleteButtonTooltip => '删除';
  @override
  String get moreButtonTooltip => '更多';
  @override
  String get showMenuTooltip => '打开菜单';
  @override
  String get openAppDrawerTooltip => '打开侧栏';
  @override
  String get popupMenuLabel => '菜单';
  @override
  String get dialogLabel => '对话框';
  @override
  String get alertDialogLabel => '提醒';
  @override
  String get bottomSheetLabel => '底部面板';
  @override
  String get drawerLabel => '侧栏';
  @override
  String get scrimLabel => '遮罩';
  @override
  String get modalBarrierDismissLabel => '关闭';
  @override
  String get menuDismissLabel => '关闭菜单';
  @override
  String scrimOnTapHint(String modalRouteContentName) =>
      '关闭$modalRouteContentName';
  @override
  String get searchFieldLabel => '搜索';
  @override
  String get refreshIndicatorSemanticLabel => '刷新';
  @override
  String get expandedIconTapHint => '收起';
  @override
  String get collapsedIconTapHint => '展开';
  @override
  String tabLabel({required int tabIndex, required int tabCount}) =>
      '第 $tabIndex 个标签，共 $tabCount 个';
  @override
  String get reorderItemUp => '上移';
  @override
  String get reorderItemDown => '下移';
  @override
  String get reorderItemToStart => '移到最前';
  @override
  String get reorderItemToEnd => '移到最后';

  // ---- 选日期 ----
  @override
  String get datePickerHelpText => '选日期';
  @override
  String get dateInputLabel => '输入日期';
  @override
  String get dateHelpText => '月/日/年';
  @override
  String get unspecifiedDate => '日期';
  @override
  String get invalidDateFormatLabel => '格式不对';
  @override
  String get dateOutOfRangeLabel => '超出可选范围';
  @override
  String get calendarModeButtonLabel => '换成日历';
  @override
  String get inputDateModeButtonLabel => '换成手动输入';
  @override
  String get nextMonthTooltip => '下个月';
  @override
  String get previousMonthTooltip => '上个月';
  @override
  String get selectYearSemanticsLabel => '选年份';
  @override
  String get currentDateLabel => '今天';
  @override
  String get selectedDateLabel => '已选';
  @override
  String formatYear(DateTime date) => '${date.year}年';
  @override
  String formatShortDate(DateTime date) =>
      '${date.year}年${date.month}月${date.day}日';
  @override
  String formatMediumDate(DateTime date) =>
      '${date.month}月${date.day}日 周${_week[date.weekday % 7]}';
  @override
  String formatFullDate(DateTime date) =>
      '${date.year}年${date.month}月${date.day}日 星期${_week[date.weekday % 7]}';
  @override
  String formatMonthYear(DateTime date) => '${date.year}年${date.month}月';
  @override
  String formatShortMonthDay(DateTime date) => '${date.month}月${date.day}日';
  @override
  List<String> get narrowWeekdays => _week;
  @override
  int get firstDayOfWeekIndex => 1; // 周一打头

  // ---- 选时间：一律 24 小时制 ----
  @override
  TimeOfDayFormat timeOfDayFormat({bool alwaysUse24HourFormat = false}) =>
      TimeOfDayFormat.HH_colon_mm;
  @override
  String formatHour(
    TimeOfDay timeOfDay, {
    bool alwaysUse24HourFormat = false,
  }) => _p2(timeOfDay.hour);
  @override
  String formatTimeOfDay(
    TimeOfDay timeOfDay, {
    bool alwaysUse24HourFormat = false,
  }) => '${_p2(timeOfDay.hour)}:${_p2(timeOfDay.minute)}';
  @override
  String get anteMeridiemAbbreviation => '上午';
  @override
  String get postMeridiemAbbreviation => '下午';
  @override
  String get timePickerDialHelpText => '选时间';
  @override
  String get timePickerInputHelpText => '输入时间';
  @override
  String get timePickerHourLabel => '时';
  @override
  String get timePickerMinuteLabel => '分';
  @override
  String get invalidTimeLabel => '时间不对';
  @override
  String get dialModeButtonLabel => '换成表盘';
  @override
  String get inputTimeModeButtonLabel => '换成手动输入';
  @override
  String get timePickerHourModeAnnouncement => '选几点';
  @override
  String get timePickerMinuteModeAnnouncement => '选几分';
}

// iPhone 上长按输入框弹的菜单、选字的菜单，用的是另外两套字（系统那套和 Cupertino 那套），
// zh_text.dart 里没换到，默认是英文。这里补成中文，只给 iPhone 版用
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show SynchronousFuture;

import 'zh_text.dart';

/// 给 MaterialApp 的 localizationsDelegates。排在前面的先用，后面两套英文的就轮不到了
const zhIosDelegates = <LocalizationsDelegate<dynamic>>[
  _Cupertino(),
  _Widgets(),
  ...zhDelegates,
];

class _Cupertino extends LocalizationsDelegate<CupertinoLocalizations> {
  const _Cupertino();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<CupertinoLocalizations> load(Locale locale) =>
      SynchronousFuture(const ZhCupertino());
  @override
  bool shouldReload(_) => false;
}

class _Widgets extends LocalizationsDelegate<WidgetsLocalizations> {
  const _Widgets();
  @override
  bool isSupported(Locale locale) => true;
  @override
  Future<WidgetsLocalizations> load(Locale locale) =>
      SynchronousFuture(const ZhWidgets());
  @override
  bool shouldReload(_) => false;
}

class ZhCupertino extends DefaultCupertinoLocalizations {
  const ZhCupertino();

  @override
  String get cutButtonLabel => '剪切';
  @override
  String get copyButtonLabel => '复制';
  @override
  String get pasteButtonLabel => '粘贴';
  @override
  String get clearButtonLabel => '清空';
  @override
  String get selectAllButtonLabel => '全选';
  @override
  String get lookUpButtonLabel => '查询';
  @override
  String get searchWebButtonLabel => '搜索';
  @override
  String get shareButtonLabel => '分享…';
  @override
  String get noSpellCheckReplacementsLabel => '没有别的写法';
  @override
  String get searchTextFieldPlaceholderLabel => '搜索';
  @override
  String get cancelButtonLabel => '取消';
  @override
  String get backButtonLabel => '返回';
  @override
  String get todayLabel => '今天';
  @override
  String get alertDialogLabel => '提醒';
  @override
  String get modalBarrierDismissLabel => '关闭';
  @override
  String get menuDismissLabel => '关闭菜单';
}

class ZhWidgets extends DefaultWidgetsLocalizations {
  const ZhWidgets();

  @override
  String get cutButtonLabel => '剪切';
  @override
  String get copyButtonLabel => '复制';
  @override
  String get pasteButtonLabel => '粘贴';
  @override
  String get selectAllButtonLabel => '全选';
  @override
  String get lookUpButtonLabel => '查询';
  @override
  String get searchWebButtonLabel => '搜索';
  @override
  String get shareButtonLabel => '分享…';
  @override
  String get searchResultsFound => '找到了';
  @override
  String get noResultsFound => '没找到';
  @override
  String get reorderItemUp => '上移';
  @override
  String get reorderItemDown => '下移';
  @override
  String get reorderItemLeft => '左移';
  @override
  String get reorderItemRight => '右移';
  @override
  String get reorderItemToStart => '移到最前';
  @override
  String get reorderItemToEnd => '移到最后';
  @override
  String get radioButtonUnselectedLabel => '没选中';
}

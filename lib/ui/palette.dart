import '../data/settings.dart';

/// 强调色预设（取值, 名字）。
///
/// `0` 是跟随壁纸 Monet（取不到时退回贴吧蓝），[accentHueCycle] 是色相循环；
/// 其余都是不透明 ARGB。外观页和自定义调色盘页读同一份，两处不能各说各话。
const accentPresets = <(int, String)>[
  (0, '跟随壁纸 (Monet) / 贴吧蓝'),
  (0xFF4E9EF5, '贴吧蓝'),
  (0xFF0A84FF, '海蓝'),
  (0xFF30D158, '翠绿'),
  (0xFFFF9F0A, '琥珀'),
  (0xFFFF375F, '玫红'),
  (0xFFBF5AF2, '紫罗兰'),
  (accentHueCycle, '色相循环'),
];

/// 「主题强调色」选项列表里「打开自定义调色盘」那一项的取值。
///
/// 真正的强调色只有三种形态：0（Monet）、-1（色相循环）、正数 ARGB，所以负数
/// 里只剩这一个空位；用它当哨兵，选中后跳页而不是设色。
const accentOpenPaletteChoice = -999;

/// 预设名字，查不到就是「自定义」。
String accentPresetLabel(int accentColor) {
  for (final (value, label) in accentPresets) {
    if (value == accentColor) return label;
  }
  return '自定义';
}

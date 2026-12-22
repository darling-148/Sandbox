import 'dart:math' as math;

import 'package:flutter/material.dart';

/// 「选中颜色同步」+ 导航栏选中黑色时，主页等默认字体使用的蓝色。
const Color kSyncBlackBlueFontColor = Color(0xFF2196F3);

/// 全局开关：由 HomeController 在读取 / 修改玻璃风格与选中色时同步。
final ValueNotifier<bool> syncBlackBlueFontEnabled = ValueNotifier<bool>(
  false,
);

/// 导航栏选中色是否为黑色（色阶条左端 #141414 / 历史纯黑都算）。
bool isNavSelectionBlack(int argb) {
  final r = (argb >> 16) & 0xFF;
  final g = (argb >> 8) & 0xFF;
  final b = argb & 0xFF;
  final maxChannel = math.max(r, math.max(g, b));
  final minChannel = math.min(r, math.min(g, b));
  return maxChannel <= 0x28 && (maxChannel - minChannel) <= 0x10;
}

/// 仅把文本相关颜色替换为蓝色，不改图标、背景与玻璃材质。
ThemeData applySyncBlackBlueFont(ThemeData base) {
  const blue = kSyncBlackBlueFontColor;
  return base.copyWith(
    colorScheme: base.colorScheme.copyWith(
      onSurface: blue,
      onSurfaceVariant: blue,
    ),
    textTheme: base.textTheme.apply(bodyColor: blue, displayColor: blue),
    primaryTextTheme: base.primaryTextTheme.apply(
      bodyColor: blue,
      displayColor: blue,
    ),
  );
}

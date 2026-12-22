import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/terminal_controller.dart';
import 'sync_black_font_style.dart';

/// 顶部玻璃栏的图标尺寸。
/// 主页 / 设置 / 终端 / WebUI 共用，仅用于已有玻璃栏，不改变无气泡图标。
const double kTopBarIconSize = 22;

/// 顶部已有气泡的按键统一尺寸（标签胶囊 / 关闭按钮等）。
/// 无气泡的普通图标不改，这里只保证“有气泡的控件”彼此一样大。
const double kTopBubbleSize = 40;

/// 应用内的 [HomeController]；未注册时返回 null。
///
/// 控件在冷启动阶段（控制器尚未注册）也能安全构建。
HomeController? homeControllerOrNull() =>
    Get.isRegistered<HomeController>() ? Get.find<HomeController>() : null;

/// 导航选中色：顶部标签、底部导航与 Lua 气泡按键共用同一个颜色源。
Color topBarAccent(BuildContext context) {
  final home = homeControllerOrNull();
  return home?.navSelectionColorValue ?? Theme.of(context).colorScheme.primary;
}

/// 当前卡片玻璃浓度，供顶部标签、底部导航与 Lua 气泡共用。
double topBarGlassOpacity() =>
    homeControllerOrNull()?.cardGlassOpacity.value ?? 0.26;

/// 选中气泡内的文字/图标颜色。
///
/// 现在所有玻璃类型的气泡底色都偏浅（紫玻璃 / 白玻璃 / 米色 / 通透 /
/// 水玻璃 / 毛玻璃 / 水晶 / 自定义），统一使用深色字保证可读性。
Color topBarBubbleForeground() => syncBlackBlueFontEnabled.value
    ? kSyncBlackBlueFontColor
    : const Color(0xFF151515);

/// 选中气泡底色：颜色跟随导航选中色，浓度仍由玻璃浓度控制。
Color topBarBubbleFill(Color accent, double glassOpacity) {
  final strength = accent.a.clamp(0.0, 1.0);
  final alpha = ((0.10 + glassOpacity * 0.42) * strength).clamp(0.0, 0.58);
  return accent.withValues(alpha: alpha);
}

/// 选中气泡描边：与底色使用同一色相。
Color topBarBubbleBorder(Color accent, double glassOpacity) {
  final strength = accent.a.clamp(0.0, 1.0);
  final alpha = ((0.26 + glassOpacity * 0.20) * strength).clamp(0.0, 0.55);
  return accent.withValues(alpha: alpha);
}

import 'package:flutter/foundation.dart';
import 'package:settings/settings.dart';

class UiPreferences {
  /// 首次启动隐私政策同意标记。未同意前不进入主界面。
  static SettingNode get _privacyConsent => 'privacy_consent_v1'.setting;

  static SettingNode get _homeBackgroundPath => 'home_background_path'.setting;
  static SettingNode get _homeBackgroundPaths =>
      'home_background_paths'.setting;
  static SettingNode get _cardGlassOpacity => 'card_glass_opacity'.setting;
  static SettingNode get _glassBlurAmount => 'glass_blur_amount'.setting;
  static SettingNode get _homeCardBlurAmount => 'home_card_blur_amount'.setting;
  static SettingNode get _antiShakeEnabled => 'anti_shake_enabled'.setting;
  static SettingNode get _navBarBlurAmount => 'nav_bar_blur_amount'.setting;
  static SettingNode get _navSelectionColor => 'nav_selection_color'.setting;
  static SettingNode get _navSelectionOpacity =>
      'nav_selection_opacity'.setting;
  static SettingNode get _statusOverlayOpacity =>
      'status_overlay_opacity'.setting;
  static SettingNode get _terminalOverlayOpacity =>
      'terminal_overlay_opacity'.setting;

  // 液态玻璃高级参数（参考泡泡版外观设置）
  static SettingNode get _glassDepth => 'glass_depth_px'.setting;
  static SettingNode get _glassBorderStrength =>
      'glass_border_strength'.setting;
  static SettingNode get _glassSaturation => 'glass_saturation'.setting;
  static SettingNode get _glassRefraction => 'glass_refraction'.setting;
  static SettingNode get _purpleGlassMix => 'purple_glass_mix'.setting;
  static SettingNode get _whiteGlassMix => 'white_glass_mix'.setting;
  static SettingNode get _beigeGlassMix => 'beige_glass_mix'.setting;
  static SettingNode get _customGlassMix => 'custom_glass_mix'.setting;
  static SettingNode get _purpleGlassBlurDefaultMigrated =>
      'purple_glass_blur_default_migrated_v1'.setting;
  static SettingNode get _customGlassMixDefaultMigrated =>
      'custom_glass_mix_default_40_migrated_v1'.setting;
  static SettingNode get _notificationPermissionPrompted =>
      'notification_permission_prompted_v1'.setting;

  /// 玻璃类型（玻璃材质）：
  /// 0 选中颜色同步 / 3 米色 / 4 通透 / 5 水玻璃 / 6 毛玻璃 / 7 水晶。
  /// 旧编号 1（紫玻璃）/ 2（白玻璃）已移除，读取时回退到 0。
  static SettingNode get _glassStyle => 'glass_style'.setting;

  static bool get privacyConsentAccepted => _privacyConsent.get() == true;

  static void savePrivacyConsentAccepted() {
    _privacyConsent.set(true);
  }

  /// 是否已经自动弹过一次系统通知权限授权框。
  static bool get notificationPermissionPrompted =>
      _notificationPermissionPrompted.get() == true;

  static void markNotificationPermissionPrompted() {
    _notificationPermissionPrompted.set(true);
  }

  /// 默认背景图（鲸鱼水景）。
  static const String defaultHomeBackground =
      'assets/backgrounds/background_opal.jpg';

  /// 旧版本默认背景：升级时迁移到鲸鱼水景。
  static const String legacyDefaultHomeBackground =
      'assets/backgrounds/background_city_girl.jpg';

  static String get homeBackgroundPath =>
      _homeBackgroundPath.get()?.toString() ?? '';

  /// 旧版本覆盖安装升级时迁移旧默认值（可重复调用）：
  /// - 旧默认饱和度 1.0（或从未保存）→ 1.5；
  /// - 旧默认壁纸（城市少女）或空值 → 鲸鱼水景。
  ///
  /// 只迁移「仍是旧默认」的值，用户手动改过的其它颜色/壁纸保持不变。
  static void migrateDefaultsOnUpgrade() {
    migrateGlassSaturationDefault();
    migratePurpleGlassBlurDefault();
    migrateCustomGlassMixDefault();
    migrateRemovedGlassStyles();
    final bg = homeBackgroundPath;
    if (bg.isEmpty || bg == legacyDefaultHomeBackground) {
      saveHomeBackgroundPath(defaultHomeBackground);
    }
  }

  /// 紫玻璃 / 白玻璃已从组件类型中移除：旧选择迁移到「选中颜色同步」。
  static void migrateRemovedGlassStyles() {
    final style = _readInt(_glassStyle, 5);
    if (style == 1 || style == 2) {
      saveGlassStyle(0);
    }
  }

  /// 「选中颜色同步」色调浓度默认值从 30% 迁移到 40%。
  /// 使用一次性标记，避免用户之后手动调回 30% 时每次启动又被重置。
  static void migrateCustomGlassMixDefault() {
    if (_customGlassMixDefaultMigrated.get() == true) return;
    _customGlassMixDefaultMigrated.set(true);
    final value = _customGlassMix.get();
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    if (parsed == null || (parsed - 0.30).abs() < 0.001) {
      saveCustomGlassMix(0.40);
    }
  }

  /// 紫玻璃「二层弹窗卡片模糊」默认值从旧版 0.0 迁移到 0.3。
  /// 使用一次性标记，避免用户之后手动调回 0 时每次启动又被重置。
  static void migratePurpleGlassBlurDefault() {
    if (_purpleGlassBlurDefaultMigrated.get() == true) return;
    _purpleGlassBlurDefaultMigrated.set(true);
    if (glassStyle == 1 && glassBlurAmount <= 0.001) {
      saveGlassBlurAmount(0.30);
    }
  }

  /// 最近使用过的背景图，作为可横向滑动的展示位（最新在前）。
  static List<String> get homeBackgroundPaths {
    final value = _homeBackgroundPaths.get();
    if (value is! List) return const <String>[];
    return value
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);
  }

  /// 默认使用水玻璃预设（清透水蓝、厚玻璃着色器与折射）。
  static double get cardGlassOpacity => _readOpacity(_cardGlassOpacity, 0.42);
  static double get glassBlurAmount => _readPercent(_glassBlurAmount, 0.55);

  /// 主页卡片模糊度（0 ~ 1），默认关闭（0）。
  static double get homeCardBlurAmount {
    final value = _homeCardBlurAmount.get();
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    if (parsed == null) return 0.0;
    return _normalizePercent(parsed);
  }

  /// 顶部 / 底部导航栏模糊度（0 ~ 1），默认关闭（0）。
  static double get navBarBlurAmount => _readPercent(_navBarBlurAmount, 0.0);
  static int get navSelectionColor => _readInt(_navSelectionColor, 0xFFFFFFFF);
  static double get navSelectionOpacity =>
      _readPercent(_navSelectionOpacity, 0.5);
  static double get statusOverlayOpacity =>
      _readOpacity(_statusOverlayOpacity, 0.38);
  static double get terminalOverlayOpacity =>
      _readOpacity(_terminalOverlayOpacity, 0.65);
  static double get glassDepth => _readRange(_glassDepth, 16, 0, 64);
  static double get glassBorderStrength =>
      _readPercent(_glassBorderStrength, 1.0);
  /// 默认色彩饱和度 1.5（背景更浓烈）
  static double get glassSaturation => _readRange(_glassSaturation, 1.5, 0, 2);
  static double get glassRefraction =>
      _readRange(_glassRefraction, 1.18, 1.0, 2.0);

  /// 紫玻璃浓度：紫色玻璃体的可见程度（30% ~ 70%）。
  static double get purpleGlassMix =>
      _readRange(_purpleGlassMix, 0.30, 0.30, 0.70);

  /// 白玻璃浓度：白色玻璃体的可见程度（30% ~ 70%）。
  static double get whiteGlassMix =>
      _readRange(_whiteGlassMix, 0.30, 0.30, 0.70);

  /// 米色玻璃浓度：米色玻璃体的可见程度（30% ~ 70%）。
  static double get beigeGlassMix =>
      _readRange(_beigeGlassMix, 0.30, 0.30, 0.70);

  /// 自定义玻璃色调浓度：跟随导航栏气泡选中色（默认 40%，30% ~ 70% 可调）。
  static double get customGlassMix =>
      _readRange(_customGlassMix, 0.40, 0.30, 0.70);

  static int get glassStyle {
    final style = _readInt(_glassStyle, 5).clamp(0, 7);
    // 紫玻璃 / 白玻璃已移除，旧值回退到「选中颜色同步」。
    return style == 1 || style == 2 ? 0 : style;
  }

  static void saveHomeBackgroundPath(String path) {
    _homeBackgroundPath.set(path);
  }

  static void clearHomeBackgroundPath() {
    _homeBackgroundPath.set('');
  }

  static void saveHomeBackgroundPaths(List<String> paths) {
    _homeBackgroundPaths.set(paths);
  }

  static void saveCardGlassOpacity(double value) {
    _cardGlassOpacity.set(_normalizeOpacity(value));
  }

  static void saveGlassBlurAmount(double value) {
    _glassBlurAmount.set(_normalizePercent(value));
  }

  static void saveHomeCardBlurAmount(double value) {
    _homeCardBlurAmount.set(_normalizePercent(value));
  }

  /// 防抖动开关：默认关闭（默认保留上下拉升回弹与水玻璃按压晃动）；
  /// 开启后同时取消列表上下拉升回弹、水玻璃卡片/按键的按压抖动。
  static bool get antiShakeEnabled => _antiShakeEnabled.get() == true;

  static void saveAntiShakeEnabled(bool value) {
    _antiShakeEnabled.set(value);
  }

  static void saveNavBarBlurAmount(double value) {
    _navBarBlurAmount.set(_normalizePercent(value));
  }

  static void saveNavSelectionColor(int value) {
    _navSelectionColor.set(value);
  }

  static void saveNavSelectionOpacity(double value) {
    _navSelectionOpacity.set(_normalizePercent(value));
  }

  static void saveStatusOverlayOpacity(double value) {
    _statusOverlayOpacity.set(_normalizeOpacity(value));
  }

  static void saveTerminalOverlayOpacity(double value) {
    _terminalOverlayOpacity.set(_normalizeOpacity(value));
  }

  static void saveGlassDepth(double value) {
    _glassDepth.set(_normalizeRange(value, 0, 64));
  }

  static void saveGlassBorderStrength(double value) {
    _glassBorderStrength.set(_normalizePercent(value));
  }

  static void saveGlassSaturation(double value) {
    _glassSaturation.set(_normalizeRange(value, 0, 2));
  }

  /// 旧版本的默认饱和度是 1.0，升级后统一迁移到 1.5；
  /// 用户手动调过的其它数值保持不变。
  static void migrateGlassSaturationDefault() {
    final value = _glassSaturation.get();
    if (value == null ||
        (value is num && (value.toDouble() - 1.0).abs() < 0.01)) {
      saveGlassSaturation(1.5);
    }
  }

  static void saveGlassRefraction(double value) {
    _glassRefraction.set(_normalizeRange(value, 1.0, 2.0));
  }

  static void savePurpleGlassMix(double value) {
    _purpleGlassMix.set(_normalizeRange(value, 0.30, 0.70));
  }

  static void saveWhiteGlassMix(double value) {
    _whiteGlassMix.set(_normalizeRange(value, 0.30, 0.70));
  }

  static void saveBeigeGlassMix(double value) {
    _beigeGlassMix.set(_normalizeRange(value, 0.30, 0.70));
  }

  static void saveCustomGlassMix(double value) {
    _customGlassMix.set(_normalizeRange(value, 0.30, 0.70));
  }

  /// 玻璃样式变更通知：根 MaterialApp.builder 据此在「水玻璃」下切换
  /// 全局 no-flash 主题（覆盖 Navigator 弹出的菜单 / 日期选择等路由）。
  static final ValueNotifier<int> glassStyleRevision = ValueNotifier<int>(0);

  static void saveGlassStyle(int value) {
    final style = value.clamp(0, 7);
    // 紫玻璃 / 白玻璃已移除：不再写入这两个编号。
    _glassStyle.set(style == 1 || style == 2 ? 0 : style);
    glassStyleRevision.value++;
  }

  static double _readOpacity(SettingNode node, double fallback) {
    final value = node.get();
    final opacity = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    if (opacity == null) return fallback;
    return _normalizeOpacity(opacity);
  }

  static double _readPercent(SettingNode node, double fallback) {
    final value = node.get();
    final percent = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    if (percent == null) return fallback;
    return _normalizePercent(percent);
  }

  static int _readInt(SettingNode node, int fallback) {
    final value = node.get();
    if (value is num) return value.toInt();
    return int.tryParse(value?.toString() ?? '') ?? fallback;
  }

  static double _normalizeOpacity(double value) {
    return value.clamp(0.0, 0.95).toDouble();
  }

  static double _normalizePercent(double value) {
    return value.clamp(0.0, 1.0).toDouble();
  }

  static double _readRange(
    SettingNode node,
    double fallback,
    double min,
    double max,
  ) {
    final value = node.get();
    final parsed = value is num
        ? value.toDouble()
        : double.tryParse(value?.toString() ?? '');
    if (parsed == null) return fallback;
    return _normalizeRange(parsed, min, max);
  }

  static double _normalizeRange(double value, double min, double max) {
    return value.clamp(min, max).toDouble();
  }
}

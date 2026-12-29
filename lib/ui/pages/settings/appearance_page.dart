import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../core/config/ui_preferences.dart';
import '../../controllers/terminal_controller.dart';
import '../../widgets/glass_panel.dart';
import '../../widgets/sync_black_font_style.dart';
import '../../widgets/water_glass_effects.dart';

/// 外观设置页。
///
/// 布局与分组参考泡泡版（背景图库 / 液态玻璃调节 / 质量预设 / 组件类型 /
/// 预览 / 材质质量 / 色调浓度 / 二层弹窗卡片模糊 / 导航栏模糊 / 玻璃厚度 /
/// 色彩饱和度 / 折射率），所有参数都持久化并真实作用于本项目的毛玻璃背景与面板。
class AppearanceSettingsPage extends StatefulWidget {
  const AppearanceSettingsPage({super.key});

  @override
  State<AppearanceSettingsPage> createState() => _AppearanceSettingsPageState();
}

class _AppearanceSettingsPageState extends State<AppearanceSettingsPage> {
  // 组件类型：紫玻璃 / 白玻璃已移除，旧选择会在加载时回退到「选中颜色同步」。
  static const List<int> _styleOrder = [0, 3, 4, 5, 6, 7];
  static const Map<int, String> _styleLabels = {
    0: '选中颜色同步',
    3: '米色',
    4: '通透',
    5: '水玻璃',
    6: '毛玻璃',
    7: '水晶',
  };
  static const List<String> _builtInBackgrounds = [
    'assets/backgrounds/background_opal.jpg',
    'assets/backgrounds/background_city_girl.jpg',
  ];

  int _styleIndex = 5; // 默认水玻璃
  // 防止再次进入时沿用上一次的滚动位置。
  final ScrollController _scrollController = ScrollController(
    keepScrollOffset: false,
  );

  // 背景图库横向滚动位置：切换/选中背景时不重置、不跳动。
  final ScrollController _galleryScrollController = ScrollController();

  // 进入页面后的短暂时间忽略内容点击，避免路由切换时同一次点击
  // 的抬手事件穿透到背景图库/预设按钮上。
  bool _contentReady = false;

  HomeController get _home => Get.find<HomeController>();

  @override
  void initState() {
    super.initState();
    // 恢复上次选择的组件类型（玻璃渲染方式）。
    _styleIndex = UiPreferences.glassStyle;
    // 紫玻璃(1) / 白玻璃(2) 已移除：旧数据回退到「选中颜色同步」。
    if (_styleIndex == 1 || _styleIndex == 2) _styleIndex = 0;
    if (!_styleOrder.contains(_styleIndex)) {
      _styleIndex = 5; // 旧值（含液态玻璃）回退到默认的水玻璃
    }
    Future.delayed(const Duration(milliseconds: 500), () {
      if (mounted) setState(() => _contentReady = true);
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _galleryScrollController.dispose();
    super.dispose();
  }

  Future<void> _pickBackground() async {
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.image,
        allowMultiple: false,
      );
      final path = result?.files.single.path;
      if (path == null || path.isEmpty) return;
      // 添加到图库，同时立即同步为主页 / 设置页 / 预览共用的应用背景。
      _home.setHomeBackgroundPath(path);
      if (!mounted) return;
      // 图片追加在图库末尾，滚动到末尾让用户直接看到新背景已选中。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_galleryScrollController.hasClients) return;
        _galleryScrollController.animateTo(
          _galleryScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOut,
        );
      });
      Get.snackbar(
        '已添加',
        '图片已加入图库，并同步为应用背景',
        snackPosition: SnackPosition.BOTTOM,
        duration: const Duration(milliseconds: 1400),
      );
    } catch (e) {
      Get.snackbar(
        '选择失败',
        e.toString(),
        snackPosition: SnackPosition.BOTTOM,
        backgroundColor: Colors.red,
        colorText: Colors.white,
      );
    }
  }

  void _applyStyle(int index) {
    setState(() => _styleIndex = index);
    // 组件类型持久化：GlassPanel 据此切换普通毛玻璃等渲染。
    _home.setGlassStyle(index);
    // 导航栏模糊与二层弹窗卡片模糊独立：切换风格时默认关闭导航栏模糊，
    // 主页卡片模糊度同样恢复默认 0。
    _home.setNavBarBlurAmount(0.0);
    _home.setHomeCardBlurAmount(0.0);
    switch (index) {
      case 0: // 选中颜色同步：跟随导航栏气泡颜色，30% ~ 70% 色调浓度
        _home.setCardGlassOpacity(0.32);
        _home.setGlassBlurAmount(0.30);
        _home.setGlassRefraction(1.10);
        _home.setGlassBorderStrength(1.0);
        _home.setCustomGlassMix(0.40);
        break;
      case 3: // 米色：通透暖米色底，低模糊
        _home.setCardGlassOpacity(0.40);
        _home.setGlassBlurAmount(0.26);
        _home.setGlassRefraction(1.05);
        _home.setGlassBorderStrength(1.0);
        break;
      case 4: // 通透：低折射、无边界，完全靠底色与内容区隔
        _home.setCardGlassOpacity(0.08);
        _home.setGlassBlurAmount(0.05);
        _home.setGlassRefraction(1.0);
        _home.setGlassBorderStrength(0.0);
        break;
      case 5: // 水玻璃：清透水蓝 + 实体玻璃特效（倒角/色散/内侧阴影）
        _home.setCardGlassOpacity(0.42);
        _home.setGlassBlurAmount(0.55);
        _home.setGlassRefraction(1.18);
        _home.setGlassBorderStrength(1.0);
        break;
      case 6: // 毛玻璃：中等模糊、轻微主题色偏
        _home.setCardGlassOpacity(0.46);
        _home.setGlassBlurAmount(0.52);
        _home.setGlassRefraction(1.15);
        _home.setGlassBorderStrength(1.0);
        break;
      case 7: // 水晶：低模糊、强描边高光（通透晶面）
        _home.setCardGlassOpacity(0.26);
        _home.setGlassBlurAmount(0.24);
        _home.setGlassRefraction(1.35);
        _home.setGlassBorderStrength(1.0);
        break;
      default: // 未知编号兜底按自定义默认
        _home.setCardGlassOpacity(0.32);
        break;
    }
  }

  /// 外观页固定文字颜色：默认黑色；「选中颜色同步 + 黑色」时跟随主页切成蓝色。
  Color get _ink =>
      syncBlackBlueFontEnabled.value ? kSyncBlackBlueFontColor : Colors.black;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // 与主页/设置页共用同一背景，不再叠加白色遮罩，进入外观页时背景无缝衔接。
      _home.glassSaturation.value;
      _home.glassStyle.value;
      _home.antiShakeEnabled.value;
      _home.navSelectionColor.value;
      final page = BubbleBackground(
        imagePath: _home.homeBackgroundPath.value,
        child: Scaffold(
          backgroundColor: Colors.transparent,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            foregroundColor: Colors.black,
            leading: WaterGlassInteractive(
              kind: WaterGlassPressKind.icon,
              glowClipRadius: 22,
              child: IconButton(
                tooltip: '返回',
                icon: const Icon(Icons.arrow_back),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            title: Text('外观设置', style: TextStyle(color: _ink)),
            elevation: 0,
            scrolledUnderElevation: 0,
          ),
          body: IgnorePointer(
            ignoring: !_contentReady,
            // 同层玻璃卡片共享一次背板读取，滚动时显著减少全屏拷贝。
            child: BackdropGroup(
              child: ListView(
                controller: _scrollController,
                padding: const EdgeInsets.only(bottom: 28),
                children: [
                  Obx(
                    () => _sectionHeader(
                      '背景图库',
                      trailing:
                          '${_home.homeBackgroundPaths.where((p) => !p.startsWith('assets/')).length + _builtInBackgrounds.length + 1} 个展示位',
                    ),
                  ),
                  _backgroundGallery(),
                  _sectionHeader('导航栏气泡'),
                  _navTuningCard(),
                  _sectionHeader('玻璃调节'),
                  _glassTuningCard(),
                ],
              ),
            ),
          ),
        ),
      );
      // 保持 Theme 包裹层结构稳定，仅切换 data，避免切换玻璃样式时页面重挂载。
      return glassTapFlashScope(
        context,
        page,
        enabled: _home.glassStyle.value == 5,
      );
    });
  }

  Widget _sectionHeader(String title, {String? trailing}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: _ink,
              ),
            ),
          ),
          if (trailing != null)
            Text(
              trailing,
              style: TextStyle(fontSize: 13, color: _ink),
            ),
        ],
      ),
    );
  }

  Widget _backgroundGallery() {
    return SizedBox(
      height: 156,
      child: Obx(() {
        final current = _home.homeBackgroundPath.value;
        final paths = _home.homeBackgroundPaths
            .where((p) => !p.startsWith('assets/'))
            .toList(growable: false);
        final builtIns = _builtInBackgrounds;
        final slots = <Widget>[
          for (final path in builtIns)
            _backgroundImageSlot(
              path: path,
              title: '',
              selected: path == current,
              onTap: () => _home.setHomeBackgroundPath(path),
            ),
          for (final path in paths)
            _backgroundImageSlot(
              path: path,
              title: '自定义背景',
              selected: path == current,
              onTap: () => _home.setHomeBackgroundPath(path),
              onRemove: () => _home.removeHomeBackgroundPath(path),
            ),
          _addImageSlot(),
        ];
        // 一次构建并保留全部展示位，左右滑动时不再销毁/重建图片，
        // 从根源避免“右滑闪图”。
        return ScrollConfiguration(
          // 图库是横向浏览：关闭边缘拉伸，避免右滑到起点时整排卡片被压缩/闪烁。
          behavior: const MaterialScrollBehavior().copyWith(overscroll: false),
          child: SingleChildScrollView(
            controller: _galleryScrollController,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                for (var i = 0; i < slots.length; i++) ...[
                  if (i > 0) const SizedBox(width: 10),
                  slots[i],
                ],
              ],
            ),
          ),
        );
      }),
    );
  }

  /// 图库末尾的“添加图片”位：与卡片/导航一致的玻璃材质，
  /// 点击后打开系统图片选择器，并把所选图片加入图库且同步为应用背景。
  Widget _addImageSlot() {
    return SizedBox(
      width: 96,
      child: GlassPanel(
        borderRadius: BorderRadius.circular(16),
        opacity: _home.cardGlassOpacity.value,
        blur: _home.glassHomeCardBlurSigma,
        homeCard: true,
        waterPress: WaterGlassPressKind.card,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: _pickBackground,
            borderRadius: BorderRadius.circular(16),
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.add_photo_alternate_outlined,
                      color: Theme.of(context).colorScheme.primary,
                      size: 28,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      '添加图片',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: _ink,
                        fontWeight: FontWeight.bold,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 竖向长条展示位：图片铺满展示位并与外框贴齐；高度沿用图库固定高度。
  Widget _backgroundImageSlot({
    required String path,
    required String title,
    required bool selected,
    required VoidCallback onTap,
    VoidCallback? onRemove,
  }) {
    return _backgroundSlot(
      width: 96,
      selected: selected,
      onTap: onTap,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: Colors.black.withValues(alpha: 0.16)),
          appBackgroundImage(
            path,
            fit: BoxFit.cover,
            // 缩略图按展示位宽度解码，避免原图反复解码/被缓存淘汰导致右滑闪图。
            cacheWidth: 320,
            fallback: const ColoredBox(color: Colors.black12),
          ),
          if (title.isNotEmpty)
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.white.withValues(alpha: 0.55),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (onRemove != null)
            Positioned(
              top: 4,
              right: 4,
              child: Material(
                color: Colors.black38,
                shape: const CircleBorder(),
                child: WaterGlassInteractive(
                  kind: WaterGlassPressKind.icon,
                  glowClipRadius: 12,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: onRemove,
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.close, size: 16, color: Colors.white),
                    ),
                  ),
                ),
              ),
            ),
          if (title.isNotEmpty)
            Positioned(
              left: 10,
              right: 34,
              bottom: 8,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _ink,
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 背景图展示位：固定宽度、胶囊圆角；选中状态只在右下角打勾，
  /// 不再绘制选中边框，避免图库出现一排“选中框”。
  Widget _backgroundSlot({
    required double width,
    required Widget child,
    bool selected = false,
    VoidCallback? onTap,
  }) {
    final active = Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: width,
      child: WaterGlassInteractive(
        kind: WaterGlassPressKind.tile,
        glowClipRadius: 16,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(16),
          child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              child,
              if (selected)
                Positioned(
                  right: 6,
                  bottom: 6,
                  child: IgnorePointer(
                    child: Container(
                      width: 22,
                      height: 22,
                      decoration: BoxDecoration(
                        color: active,
                        shape: BoxShape.circle,
                        border: Border.all(color: Colors.white, width: 1.6),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.22),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: const Icon(
                        Icons.check,
                        size: 15,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 导航栏气泡：仅控制顶部标签栏与底部导航的选中气泡颜色/强度，
  /// 默认白色、100% 强度。不会影响设置页其它控件。
  Widget _navTuningCard() {
    return Obx(() {
      final c = _home;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: GlassPanel(
          borderRadius: BorderRadius.circular(18),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
          opacity: c.cardGlassOpacity.value,
          blur: c.glassHomeCardBlurSigma,
          homeCard: true,
          waterPress: WaterGlassPressKind.card,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.palette_outlined,
                    size: 18,
                    color: Colors.black,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '选中颜色',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: _ink,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              _colorScaleBar(c.navSelectionColor.value),
              const SizedBox(height: 8),
              _valueSlider(
                title: '气泡强度',
                subtitle: '控制顶部标签栏与底部导航选中气泡的浓度',
                icon: Icons.highlight_outlined,
                value: c.navSelectionOpacity.value,
                min: 0,
                max: 1,
                divisions: 20,
                display: (v) => '${(v * 100).round()}%',
                onChanged: c.setNavSelectionOpacity,
              ),
            ],
          ),
        ),
      );
    });
  }

  Widget _glassTuningCard() {
    return Obx(() {
      final c = _home;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        // 与主页/Lua 卡片相同的玻璃控件效果，并实时跟随调节参数。
        child: GlassPanel(
          borderRadius: BorderRadius.circular(18),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
          opacity: c.cardGlassOpacity.value,
          blur: c.glassHomeCardBlurSigma,
          homeCard: true,
          waterPress: WaterGlassPressKind.card,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _label('组件类型'),
              const SizedBox(height: 8),
              _segmentRow(
                items: [
                  for (final style in _styleOrder)
                    _styleLabels[style] ?? '选中颜色同步',
                ],
                selectedIndex: _styleOrder.indexOf(_styleIndex),
                onSelected: (i) => _applyStyle(_styleOrder[i]),
                wrap: true,
              ),
              if (_styleIndex != 6) ...[
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Icon(Icons.vibration, size: 18, color: Colors.black),
                    const SizedBox(width: 8),
                    Text(
                      '防抖动',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: _ink,
                      ),
                    ),
                    const SizedBox(width: 8),
                    WaterGlassInteractive(
                      kind: WaterGlassPressKind.chip,
                      glowClipRadius: 20,
                      child: Switch(
                        value: c.antiShakeEnabled.value,
                        onChanged: c.setAntiShakeEnabled,
                      ),
                    ),
                  ],
                ),
              ],
              const Divider(height: 28),
              Obx(() {
                final c = _home;
                return Column(
                  children: [
                    if (_styleIndex == 0)
                      _valueSlider(
                        title: '色调浓度',
                        subtitle: '跟随导航栏气泡选中颜色（默认 40%）',
                        icon: Icons.opacity,
                        value: c.customGlassMix.value,
                        min: 0.30,
                        max: 0.70,
                        divisions: 8,
                        display: (v) => '${(v * 100).round()}%',
                        onChanged: c.setCustomGlassMix,
                      )
                    else if (_styleIndex == 3)
                      _valueSlider(
                        title: '色调浓度',
                        subtitle: '米色玻璃体的可见程度（30% 米色 / 70% 通透）',
                        icon: Icons.opacity,
                        value: c.beigeGlassMix.value,
                        min: 0.30,
                        max: 0.70,
                        divisions: 8,
                        display: (v) => '${(v * 100).round()}%',
                        onChanged: c.setBeigeGlassMix,
                      )
                    else
                      _valueSlider(
                        title: '色调浓度',
                        subtitle: '控制玻璃表面颜色的可见程度',
                        icon: Icons.opacity,
                        value: c.cardGlassOpacity.value,
                        min: 0,
                        max: 0.95,
                        divisions: 19,
                        display: (v) => '${(v * 100).round()}%',
                        onChanged: c.setCardGlassOpacity,
                      ),
                    if (_styleIndex != 6)
                      _valueSlider(
                        title: '主页卡片模糊度',
                        subtitle: '调整主页卡片上的背景模糊程度',
                        icon: Icons.blur_on,
                        value: c.homeCardBlurAmount.value,
                        min: 0,
                        max: 1,
                        divisions: 20,
                        display: (v) => v.toStringAsFixed(1),
                        onChanged: c.setHomeCardBlurAmount,
                      ),
                    if (_styleIndex == 6)
                      _valueSlider(
                        title: '背景模糊',
                        subtitle: '增大后玻璃后方的内容会更柔和',
                        icon: Icons.filter_b_and_w_outlined,
                        value: c.glassBlurAmount.value,
                        min: 0,
                        max: 1,
                        divisions: 20,
                        display: (v) => v.toStringAsFixed(1),
                        onChanged: c.setGlassBlurAmount,
                      )
                    else ...[
                      _valueSlider(
                        title: '二层弹窗卡片模糊',
                        subtitle: '调整二层卡片与弹窗内卡片的模糊程度',
                        icon: Icons.filter_b_and_w_outlined,
                        value: c.glassBlurAmount.value,
                        min: 0,
                        max: 1,
                        divisions: 20,
                        display: (v) => v.toStringAsFixed(1),
                        onChanged: c.setGlassBlurAmount,
                      ),
                      _valueSlider(
                        title: '导航栏模糊',
                        subtitle: '调整顶部与底部导航栏的背景模糊程度',
                        icon: Icons.blur_on,
                        value: c.navBarBlurAmount.value,
                        min: 0,
                        max: 1,
                        divisions: 20,
                        display: (v) => v.toStringAsFixed(1),
                        onChanged: c.setNavBarBlurAmount,
                      ),
                    ],
                    const Divider(height: 28),
                    _label('高级设置'),
                    const SizedBox(height: 4),
                    _valueSlider(
                      title: '玻璃厚度',
                      subtitle: '调整玻璃边缘的厚度与高光',
                      icon: Icons.crop_square,
                      value: c.glassDepth.value,
                      min: 0,
                      max: 64,
                      divisions: 32,
                      display: (v) => '${v.round()} px',
                      onChanged: c.setGlassDepth,
                    ),
                    _valueSlider(
                      title: '色彩饱和度',
                      subtitle: '调整背景图片的色彩浓烈程度',
                      icon: Icons.palette_outlined,
                      value: c.glassSaturation.value,
                      min: 0,
                      max: 2,
                      divisions: 40,
                      display: (v) => v.toStringAsFixed(1),
                      onChanged: c.setGlassSaturation,
                    ),
                    _valueSlider(
                      title: '折射率',
                      subtitle: '调整玻璃边缘的折射高光强度',
                      icon: Icons.blur_circular,
                      value: c.glassRefraction.value,
                      min: 1.0,
                      max: 2.0,
                      divisions: 50,
                      display: (v) => v.toStringAsFixed(2),
                      onChanged: c.setGlassRefraction,
                    ),
                    _valueSlider(
                      title: '玻璃边界',
                      subtitle: '调整玻璃边缘描边/高光的强度，按键边界同步',
                      icon: Icons.border_outer,
                      value: c.glassBorderStrength.value,
                      min: 0,
                      max: 1,
                      divisions: 20,
                      display: (v) => '${(v * 100).round()}%',
                      onChanged: (v) => c.setGlassBorderStrength(v),
                    ),
                    _valueSlider(
                      title: '终端黑色遮罩',
                      subtitle: '调整终端背景黑色遮罩浓度',
                      icon: Icons.contrast,
                      value: c.terminalOverlayOpacity.value,
                      min: 0,
                      max: 0.95,
                      divisions: 19,
                      display: (v) => '${(v * 100).round()}%',
                      onChanged: c.setTerminalOverlayOpacity,
                    ),
                  ],
                );
              }),
            ],
          ),
        ),
      );
    });
  }

  Widget _label(String text) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.bold,
        color: _ink,
      ),
    );
  }

  Widget _valueSlider({
    required String title,
    required String subtitle,
    required IconData icon,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String Function(double) display,
    required ValueChanged<double> onChanged,
  }) {
    final clamped = value.clamp(min, max).toDouble();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: Colors.black),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: _ink,
                ),
              ),
            ),
            Text(
              display(clamped),
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: _ink,
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.only(left: 26),
          child: Text(
            subtitle,
            style: TextStyle(fontSize: 12, color: _ink),
          ),
        ),
        Slider(
          value: clamped,
          min: min,
          max: max,
          divisions: divisions,
          label: display(clamped),
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _segmentRow({
    required List<String> items,
    required int selectedIndex,
    required ValueChanged<int> onSelected,
    bool wrap = false,
  }) {
    final active = Theme.of(context).colorScheme.primary;
    // 组件类型较多时收窄内边距与字号，并允许换行，保证窄屏也能完整显示。
    final compact = items.length > 5;
    final fillAlpha = (0.08 + _home.cardGlassOpacity.value * 0.18).clamp(
      0.08,
      0.26,
    );
    final borderAlpha = (0.24 + (_home.glassRefraction.value - 1.0) * 0.35)
        .clamp(0.24, 0.55);

    Widget chip(int i) {
      final selected = selectedIndex == i;
      return WaterGlassInteractive(
        kind: WaterGlassPressKind.chip,
        glowClipRadius: 20,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => onSelected(i),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: EdgeInsets.symmetric(
              vertical: 10,
              horizontal: compact ? 4 : 6,
            ),
            decoration: BoxDecoration(
              color: selected
                  ? active.withValues(alpha: fillAlpha)
                  : Colors.white.withValues(alpha: 0.05),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: selected
                    ? active.withValues(alpha: borderAlpha)
                    : Colors.black12,
                width: selected ? 1.4 : 1,
              ),
              boxShadow: selected
                  ? [
                      BoxShadow(
                        color: active.withValues(alpha: 0.18),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ]
                  : null,
            ),
            child: Text(
              items[i],
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: compact ? 10.5 : 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: _ink,
              ),
            ),
          ),
        ),
      );
    }

    if (wrap) {
      return LayoutBuilder(
        builder: (context, constraints) {
          const perRow = 4;
          const spacing = 6.0;
          final width =
              (constraints.maxWidth - spacing * (perRow - 1)) / perRow;
          return Wrap(
            spacing: spacing,
            runSpacing: 6,
            children: [
              for (var i = 0; i < items.length; i++)
                SizedBox(width: width, child: chip(i)),
            ],
          );
        },
      );
    }

    return Row(
      children: List.generate(items.length, (i) {
        return Expanded(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: items.length > 1 ? 3 : 0),
            child: chip(i),
          ),
        );
      }),
    );
  }

  /// 色阶条：横向滑动直接选取导航栏气泡颜色。
  /// 色阶从黑色起头，过渡完整色相环，末尾以白色收尾。
  Widget _colorScaleBar(int selected) {
    final current = Color(selected);
    final barColors = <Color>[
      const Color(0xFF141414),
      for (var i = 0; i <= 12; i++)
        HSVColor.fromAHSV(1, (i * 30.0) % 360.0, 0.72, 0.95).toColor(),
      const Color(0xFFFFFFFF),
    ];

    Color colorAt(double t) {
      final scaled = t * (barColors.length - 1);
      final i = scaled.floor().clamp(0, barColors.length - 2);
      final f = scaled - i;
      return Color.lerp(barColors[i], barColors[i + 1], f)!;
    }

    // 用最近采样点定位滑块，兼容历史保存的任意颜色。
    double nearestT() {
      const samples = 240;
      var bestT = 0.0;
      var bestD = double.infinity;
      for (var i = 0; i <= samples; i++) {
        final t = i / samples;
        final c = colorAt(t);
        final dr = c.r - current.r;
        final dg = c.g - current.g;
        final db = c.b - current.b;
        final d = dr * dr + dg * dg + db * db;
        if (d < bestD) {
          bestD = d;
          bestT = t;
        }
      }
      return bestT;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final knobMax = (width - 22).clamp(0.0, double.infinity).toDouble();
        final t = nearestT();
        void selectAt(double dx) {
          final ratio = width <= 0 ? 0.0 : (dx / width).clamp(0.0, 1.0);
          _home.setNavSelectionColor(colorAt(ratio).toARGB32());
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (d) => selectAt(d.localPosition.dx),
              onHorizontalDragUpdate: (d) => selectAt(d.localPosition.dx),
              child: SizedBox(
                height: 30,
                child: Stack(
                  alignment: Alignment.centerLeft,
                  children: [
                    Container(
                      height: 14,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        gradient: LinearGradient(colors: barColors),
                        border: Border.all(color: Colors.white24),
                      ),
                    ),
                    Positioned(
                      left: (t * knobMax).clamp(0.0, knobMax),
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: colorAt(t),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2.5),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.25),
                              blurRadius: 4,
                              offset: const Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              '#${selected.toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}',
              style: TextStyle(fontSize: 12, color: _ink),
            ),
          ],
        );
      },
    );
  }
}

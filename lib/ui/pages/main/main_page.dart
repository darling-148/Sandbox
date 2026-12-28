import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../../core/lua/lua_engine.dart';
import '../../../core/lua/script_manager.dart';
import '../../controllers/terminal_controller.dart';
import '../../lua/lua_view.dart';
import '../../widgets/glass_panel.dart';
import '../../widgets/top_bar_style.dart';
import '../../widgets/water_glass_effects.dart';
import '../settings/settings_page.dart';
import '../terminal/terminal_tab_view.dart';
import '../webview/webview_tab_view.dart';
import '../love/love_game_view.dart';
import '../logs/lua_log_page.dart';

class MainPage extends StatefulWidget {
  const MainPage({super.key});

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> {
  final HomeController homeController = Get.put(HomeController());
  Worker? _mainTabWorker;
  int _currentIndex = 0;
  bool _showSettings = false;
  DateTime? _lastBackPressedAt;

  static const MethodChannel _sandboxChannel = MethodChannel('sandbox_channel');

  /// 由 Lua 脚本定义的导航 tab; 为空(main.lua 缺失/损坏)时回退到内置三页:
  /// 主页(空白) / Web(空) / 终端 —— 保证脚本挂掉也能进终端与设置自救。
  List<Map<String, dynamic>> get _tabs {
    final t = ScriptManager.instance.navTabs;
    if (t.isEmpty) {
      return [
        {'title': '主页', 'icon': 'home', 'page': 'home'},
        {
          'title': 'Web',
          'icon': 'language',
          'page': {'type': 'webview'},
        },
        {'title': '终端', 'icon': 'terminal', 'page': 'terminal'},
      ];
    }
    return t;
  }

  @override
  void initState() {
    super.initState();
    _sandboxChannel.setMethodCallHandler(_onNativeBack);
    _mainTabWorker = ever<int?>(homeController.pendingMainTabIndex, (index) {
      if (index == null || index < 0 || index >= _tabs.length) return;
      _switchTab(index);
      homeController.clearPendingMainTabIndex(index);
    });
    // 升级后若自动备份过用户脚本, 首次进入时弹窗告知 (仅一次)。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final backupPath = ScriptManager.instance.consumeUpgradeBackupNotice();
      if (backupPath != null) _showUpgradeBackupDialog(backupPath);
    });
  }

  /// 版本升级自动替换脚本 + 备份原脚本后的一次性提示。
  void _showUpgradeBackupDialog(String backupPath) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // 只从 Download 起显示, 去掉冗长的 /storage/emulated/0/ 前缀。
    const extPrefix = '/storage/emulated/0/';
    final shownPath = backupPath.startsWith(extPrefix)
        ? backupPath.substring(extPrefix.length)
        : backupPath;

    Get.dialog(
      transitionDuration: const Duration(milliseconds: 100),
      PopScope(
        canPop: false,
        child: AlertDialog(
          icon: Icon(Icons.auto_awesome_rounded, color: cs.primary, size: 28),
          title: const Text('脚本已更新'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '已自动将脚本替换为新版 App 的演示脚本，方便你了解并体验最新特性。',
                  style: TextStyle(height: 1.5, color: cs.onSurfaceVariant),
                ),
                const SizedBox(height: 18),
                Text(
                  '原脚本已自动备份到',
                  style: theme.textTheme.labelMedium?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: cs.outlineVariant),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.folder_zip_outlined,
                        size: 18,
                        color: cs.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: SelectableText(
                          shownPath,
                          style: const TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12,
                            height: 1.4,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Text.rich(
                  TextSpan(
                    style: TextStyle(height: 1.5, color: cs.onSurfaceVariant),
                    children: [
                      const TextSpan(text: '如需恢复，点击设置页顶栏的 '),
                      WidgetSpan(
                        alignment: PlaceholderAlignment.middle,
                        child: Icon(
                          Icons.file_download_outlined,
                          size: 18,
                          color: cs.primary,
                        ),
                      ),
                      const TextSpan(text: ' 按钮重新导入即可。'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          actions: [
            WaterGlassInteractive(
              kind: WaterGlassPressKind.button,
              glowClipRadius: 22,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  foregroundColor: Colors.black,
                  overlayColor: glassTapOverlayColor(),
                ),
                onPressed: () => Get.back(),
                child: const Text('知道了'),
              ),
            ),
          ],
        ),
      ),
      barrierDismissible: false,
    );
  }

  @override
  void dispose() {
    _sandboxChannel.setMethodCallHandler(null);
    _mainTabWorker?.dispose();
    super.dispose();
  }

  /// 系统返回键统一由 Java 转发到这里：优先关闭路由/弹窗，
  /// 根页面再处理设置页、键盘与双击返回桌面。
  Future<void> _onNativeBack(MethodCall call) async {
    if (call.method != 'handle_back') return;
    final navigator = Get.key.currentState;
    if (navigator != null && navigator.canPop()) {
      navigator.pop();
      return;
    }
    _handleRootBack();
  }

  void _switchTab(int index) {
    setState(() {
      _showSettings = false;
      _currentIndex = index;
    });
  }

  /// 底部导航点击: 若点的是当前已选中的页, 视为"再次点击"事件。
  void _onNavTap(int index) {
    final tabs = _tabs;
    final reTap = !_showSettings && index == _currentIndex;
    _switchTab(index);
    if (!reTap || index < 0 || index >= tabs.length) return;
    final page = tabs[index]['page'];
    final isTerminal =
        page == 'terminal' || (page is Map && '${page['type']}' == 'terminal');
    final isWebview = page is Map && '${page['type']}' == 'webview';
    if (isTerminal) {
      homeController.terminalToolbarVisible.toggle();
    } else if (isWebview) {
      homeController.webviewToolbarVisible.toggle();
    } else {
      ScriptManager.instance.fireNavReTap(index);
    }
  }

  void _openSettings() => setState(() => _showSettings = true);
  void _closeSettings() => setState(() => _showSettings = false);

  /// 根页面的返回键处理：先关设置 / 收键盘，再双击返回桌面。
  /// 推入的路由（如外观设置）由 Flutter 导航栈自行 pop，不会走到这里。
  void _handleRootBack() {
    if (_showSettings) {
      _closeSettings();
      return;
    }
    if (homeController.webviewToolbarVisible.value) {
      homeController.webviewToolbarVisible.value = false;
      return;
    }
    if (homeController.terminalToolbarVisible.value) {
      homeController.terminalToolbarVisible.value = false;
      return;
    }
    final focus = FocusManager.instance.primaryFocus;
    if (focus != null &&
        focus.hasFocus &&
        MediaQuery.of(context).viewInsets.bottom > 0) {
      focus.unfocus();
      return;
    }
    final now = DateTime.now();
    if (_lastBackPressedAt != null &&
        now.difference(_lastBackPressedAt!) <= const Duration(seconds: 2)) {
      _lastBackPressedAt = null;
      _sandboxChannel.invokeMethod('move_task_to_back');
      return;
    }
    _lastBackPressedAt = now;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(
          content: Text('再按一次返回桌面'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  /// 导出整个脚本释放目录为 zip 到系统下载目录。
  Future<void> _exportScripts() async {
    final path = await ScriptManager.instance.exportScriptsZip();
    if (!mounted) return;
    Get.snackbar(
      path != null ? '导出成功' : '导出失败',
      path != null ? '已保存到 $path' : '请检查存储权限',
      snackPosition: SnackPosition.BOTTOM,
      duration: const Duration(seconds: 3),
    );
  }

  /// 选择一个 zip, 替换整个脚本释放目录并重载。
  Future<void> _importScripts() async {
    final confirmed = await Get.dialog<bool>(
      transitionDuration: const Duration(milliseconds: 100),
      Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 36, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: GlassDialogCard(
            imagePath: homeController.homeBackgroundPath.value,
            opacity: homeController.cardGlassOpacity.value,
            blur: homeController.glassBlurSigma,
            child: MediaQuery.withNoTextScaling(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 22, 22, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      '导入脚本',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      '将用所选 zip 覆盖替换整个脚本目录 (含 main.lua / agent / 文档), '
                      '当前内容会被清空。建议先导出备份。是否继续?',
                      style: TextStyle(height: 1.5),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        WaterGlassInteractive(
                          kind: WaterGlassPressKind.button,
                          glowClipRadius: 22,
                          child: TextButton(
                            style: TextButton.styleFrom(
                              shape: const StadiumBorder(),
                              foregroundColor: Colors.black,
                              overlayColor: glassTapOverlayColor(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 10,
                              ),
                            ),
                            onPressed: () => Get.back(result: false),
                            child: const Text('取消'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        // 确认键不再包 GlassButtonSurface（会触发玻璃重采样闪屏），
                        // 直接使用固定半透明主题色 Material 按钮。
                        WaterGlassInteractive(
                          kind: WaterGlassPressKind.button,
                          glowClipRadius: 22,
                          child: FilledButton(
                            style: FilledButton.styleFrom(
                              backgroundColor: glassActionTint(
                                context,
                                homeController.cardGlassOpacity.value,
                              ),
                              foregroundColor: Colors.black,
                              overlayColor:
                                  glassTapOverlayColor() ??
                                  Theme.of(context).colorScheme.onSurface
                                      .withValues(alpha: 0.10),
                              shadowColor: Colors.transparent,
                              surfaceTintColor: Colors.transparent,
                              elevation: 0,
                              shape: const StadiumBorder(),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 10,
                              ),
                            ),
                            onPressed: () => Get.back(result: true),
                            child: const Text('选择 zip'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      barrierColor: Colors.black.withValues(alpha: 0.06),
      useSafeArea: false,
    );
    if (confirmed != true) return;
    final res = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['zip'],
      allowMultiple: false,
    );
    final path = res?.files.single.path;
    if (path == null) return;
    final ok = await ScriptManager.instance.importScriptsZip(path);
    if (!mounted) return;
    if (ok) setState(() {});
    Get.snackbar(
      ok ? '导入成功' : '导入失败',
      ok ? '脚本已替换并重载' : (ScriptManager.instance.lastError ?? '请检查 zip 内容'),
      snackPosition: SnackPosition.BOTTOM,
      duration: const Duration(seconds: 3),
    );
  }

  /// 由 Lua 注册的主页顶栏自定义按钮 (设置按钮左侧, 可多个)。
  /// 顺序: agent 入口按钮 (受保护, 最左) → 用户 app.actions 按钮。
  List<Widget> _buildLuaActions() {
    Widget btn(Map act) => IconButton(
      tooltip: act['tooltip'] == null ? null : '${act['tooltip']}',
      icon: Icon(luaIconFor(act['icon']) ?? Icons.extension),
      onPressed: () {
        final fn = act['onTap'];
        if (fn is LuaFunctionRef) fn.call();
        ScriptManager.instance.stateRevision.value++;
      },
    );
    return [
      for (final act in ScriptManager.instance.agentActions) btn(act),
      for (final act in ScriptManager.instance.homeActions) btn(act),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      // 背景饱和度变化时同步重建，保证主页/设置页背景与外观设置一致。
      homeController.glassSaturation.value;
      // 玻璃类型切换时，导航栏/卡片一起刷新。
      homeController.glassStyle.value;
      // 玻璃边界强度变化时，所有玻璃面板实时刷新。
      homeController.glassBorderStrength.value;
      final body = BubbleBackground(
        imagePath: homeController.homeBackgroundPath.value,
        child: Scaffold(
          resizeToAvoidBottomInset: false,
          backgroundColor: Colors.transparent,
          body: IndexedStack(
            index: _showSettings ? 1 : 0,
            children: [_buildMainTabs(), _buildSettingsPage()],
          ),
          bottomNavigationBar: _showSettings ? null : _buildBottomNav(context),
        ),
      );
      // 水玻璃样式下整页禁用 Material 点击白底（水波纹 / 高亮 / overlay）；
      // 其它样式原样返回，保持原有交互反馈。
      if (homeController.glassStyle.value == 5) {
        return withoutGlassTapFlash(context, body);
      }
      return body;
    });
  }

  Widget _buildSettingsPage() {
    // 设置页直接使用主背景，不再叠加白色遮罩，与主页保持一致。
    return Column(
      children: [
        GlassAppBar(
          title: '设置',
          opacity: homeController.cardGlassOpacity.value,
          blur: homeController.glassNavBlurSigma,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _closeSettings,
          ),
          actions: [
            IconButton(
              tooltip: '导入脚本 (zip)',
              icon: const Icon(Icons.file_download_outlined),
              onPressed: _importScripts,
            ),
            IconButton(
              tooltip: '导出脚本 (zip)',
              icon: const Icon(Icons.file_upload_outlined),
              onPressed: _exportScripts,
            ),
            IconButton(
              tooltip: 'Lua 日志',
              icon: const Icon(Icons.article_outlined),
              onPressed: () => Navigator.of(
                context,
              ).push(MaterialPageRoute(builder: (_) => const LuaLogPage())),
            ),
          ],
        ),
        Expanded(child: SettingsPage()),
      ],
    );
  }

  /// 判断某 tab 是否为特殊的"主页"。
  bool _isHome(Object? page) {
    if (page is String) return page == 'home';
    if (page is Map)
      return '${page['type']}' == 'home' || '${page['page']}' == 'home';
    return false;
  }

  /// 根据 Lua 定义的 page 规格构造对应页面。
  /// home / terminal 为特殊内置页; 其余(webview/游戏/自定义 Lua 页)为普通页。
  Widget _pageFor(Map<String, dynamic> tab) {
    final page = tab['page'];

    // 特殊内置页: 主页 (携带固定齿轮顶栏)
    if (_isHome(page)) {
      final pageName = page is Map ? '${page['page'] ?? 'home'}' : 'home';
      return Column(
        children: [
          GlassAppBar(
            title: '${tab['title'] ?? '主页'}',
            opacity: homeController.cardGlassOpacity.value,
            blur: homeController.glassNavBlurSigma,
            titleSuffix: _isHome(page)
                ? IconButton(
                    tooltip: '应用脚本更改',
                    icon: const Icon(Icons.refresh),
                    onPressed: () => ScriptManager.instance.reloadWithGuard(),
                  )
                : null,
            actions: [
              ..._buildLuaActions(),
              IconButton(
                tooltip: '设置',
                icon: const Icon(Icons.settings),
                onPressed: _openSettings,
              ),
            ],
          ),
          Expanded(child: LuaPage(pageName: pageName)),
        ],
      );
    }

    // 特殊内置页: 终端
    if (page == 'terminal' ||
        (page is Map && '${page['type']}' == 'terminal')) {
      return const TerminalTabView();
    }

    // 普通页: webview (通用多标签, 默认无标签)
    if (page is Map && '${page['type']}' == 'webview') {
      return const WebViewTabView();
    }

    // 普通页: 自定义 Lua 页面 (游戏 / 其它)
    final name = page is Map ? '${page['page'] ?? page['type']}' : '$page';
    return LuaPage(pageName: name);
  }

  Widget _buildMainTabs() {
    final tabs = _tabs;
    final index = _currentIndex.clamp(0, tabs.length - 1);
    return SafeArea(
      bottom: false,
      child: IndexedStack(
        index: index,
        children: [
          for (int i = 0; i < tabs.length; i++)
            LovePageActive(active: i == index, child: _pageFor(tabs[i])),
        ],
      ),
    );
  }

  Widget _buildBottomNav(BuildContext context) {
    final tabs = _tabs;
    final index = _currentIndex.clamp(0, tabs.length - 1);
    final glassOpacity = homeController.cardGlassOpacity.value;
    final fill = topBarBubbleFill(
      homeController.navSelectionColorValue,
      glassOpacity,
    );
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 0, 8, 12),
        child: GlassPanel(
          chrome: true,
          borderRadius: BorderRadius.circular(24),
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          opacity: glassOpacity,
          blur: homeController.glassNavBlurSigma,
          // 水玻璃下底部导航栏与卡片保持同一套按压倾斜 / 拉伸 / 回弹动效，
          // 并同步受防抖动开关控制；其它玻璃风格不附加额外包装层。
          waterPress: WaterGlassPressKind.card,
          child: MediaQuery.withNoTextScaling(
            child: SizedBox(
              height: 56,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final slotWidth = constraints.maxWidth / tabs.length;
                  return _FlowingNavIndicator(
                    index: index,
                    slotWidth: slotWidth,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: GlassButtonSurface(
                        chrome: true,
                        borderRadius: BorderRadius.circular(18),
                        opacity: glassOpacity,
                        blur: homeController.glassNavBlurSigma,
                        color: fill,
                        stacked: true,
                        glow: 0.62,
                        child: const SizedBox.expand(),
                      ),
                    ),
                    builder: (context, position, stretch, bubble) {
                      // 气泡位置以「槽位」为单位（可为小数）。点击后不做任何
                      // 即时高亮/缩放，图标与文字按气泡抵达程度逐渐点亮。
                      return Stack(
                        children: [
                          Positioned(
                            left: position * slotWidth - stretch / 2,
                            top: 3,
                            bottom: 3,
                            width: slotWidth + stretch,
                            child: bubble!,
                          ),
                          Row(
                            children: [
                              for (int i = 0; i < tabs.length; i++)
                                Expanded(
                                  child: _buildBottomNavItem(
                                    context,
                                    emphasis: (1 - (position - i).abs())
                                        .clamp(0.0, 1.0)
                                        .toDouble(),
                                    tab: tabs[i],
                                    onTap: () => _onNavTap(i),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      );
                    },
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 底部导航项：图标与文字按 [emphasis]（0..1，气泡抵达程度）逐渐点亮。
  /// 气泡由外层的 [_FlowingNavIndicator] 统一绘制并负责滑动动画；
  /// 点击本身不产生水波纹 / 高亮等即时效果。
  Widget _buildBottomNavItem(
    BuildContext _, {
    required double emphasis,
    required Map tab,
    required VoidCallback onTap,
  }) {
    return Builder(
      builder: (context) {
        // 气泡底色偏浅，选中气泡统一使用深色字。
        final idle = Theme.of(context).colorScheme.onSurface;
        final active = topBarBubbleForeground();
        final fg = Color.lerp(idle, active, emphasis)!;

        return WaterGlassInteractive(
          kind: WaterGlassPressKind.chip,
          glowClipRadius: 18,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(18),
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 3),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Transform.scale(
                    scale: 1.0 + 0.14 * emphasis,
                    child: Icon(
                      luaIconFor(tab['icon']) ?? Icons.circle_outlined,
                      size: 22,
                      color: fg,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${tab['title'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 底部导航的「流水」选中气泡。
///
/// 切换选项时气泡从上一项平滑滑向目标项；移动过程中按正弦曲线轻微横向
/// 拉伸（两端为 0、中途最大），停下后恢复成与槽位等宽的规整胶囊。
///
/// 气泡位置以「槽位」为单位通过 [builder] 暴露（可为小数），调用方据此
/// 同步驱动导航项的点亮程度，避免点击瞬间出现独立于气泡的变化。
class _FlowingNavIndicator extends StatefulWidget {
  const _FlowingNavIndicator({
    required this.index,
    required this.slotWidth,
    required this.builder,
    this.child,
  });

  final int index;
  final double slotWidth;

  /// (context, 气泡位置(槽位), 横向拉伸(px), 气泡) → 导航栏内容
  final Widget Function(
    BuildContext context,
    double position,
    double stretch,
    Widget? child,
  ) builder;

  /// 气泡本体（不含位置），由外部构建一次后复用。
  final Widget? child;

  @override
  State<_FlowingNavIndicator> createState() => _FlowingNavIndicatorState();
}

class _FlowingNavIndicatorState extends State<_FlowingNavIndicator>
    with SingleTickerProviderStateMixin {
  static const Duration _duration = Duration(milliseconds: 420);
  static const double _stretchRatio = 0.10;

  late final AnimationController _controller;

  /// 动画起点 / 终点，单位为「第几个槽位」，允许小数以便连续切换时接续。
  double _from = 0;
  double _to = 0;

  @override
  void initState() {
    super.initState();
    _from = widget.index.toDouble();
    _to = widget.index.toDouble();
    _controller = AnimationController(vsync: this, duration: _duration);
  }

  @override
  void didUpdateWidget(covariant _FlowingNavIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != _to) {
      // 从当前视觉位置继续出发，快速连点也不会跳变。
      _from = _position;
      _to = widget.index.toDouble();
      _controller.forward(from: 0);
    }
  }

  double get _position {
    final t = Curves.easeOutCubic.transform(_controller.value);
    return _from + (_to - _from) * t;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      child: widget.child,
      builder: (context, child) {
        final t = Curves.easeOutCubic.transform(_controller.value);
        final stretch =
            math.sin(t * math.pi) * widget.slotWidth * _stretchRatio;
        return widget.builder(context, _position, stretch, child);
      },
    );
  }
}

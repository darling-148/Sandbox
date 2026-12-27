import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:xterm/xterm.dart';

import '../../controllers/terminal_controller.dart';
import '../../controllers/terminal_tab_manager.dart';
import '../../../core/utils/file_utils.dart';
import '../../widgets/glass_panel.dart';
import '../../widgets/tab_strip.dart';
import '../../widgets/water_glass_effects.dart';
import '../love/love_game_view.dart';
import 'terminal_theme.dart';

class TerminalTabView extends StatefulWidget {
  const TerminalTabView({super.key});

  @override
  State<TerminalTabView> createState() => _TerminalTabViewState();
}

class _TerminalTabViewState extends State<TerminalTabView>
    with WidgetsBindingObserver {
  static const double _defaultFontSize = TerminalTab.defaultFontSize;
  static const double _minFontSize = 10;
  static const double _maxFontSize = 22;

  final HomeController homeController = Get.find<HomeController>();

  /// 每个终端标签一个 GlobalKey, 用于切回页面/标签时强制重绘并滚到底部。
  final Map<String, GlobalKey<TerminalViewState>> _viewKeys = {};
  bool _pageActive = false;
  bool _appResumed = true;
  bool _refreshScheduled = false;
  String? _lastActiveTabId;
  String _lastTabIds = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final active = LovePageActive.of(context);
    if (active && !_pageActive) _scheduleActiveRefresh();
    _pageActive = active;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (resumed && !_appResumed) _scheduleActiveRefresh();
    _appResumed = resumed;
  }

  GlobalKey<TerminalViewState> _keyFor(String tabId) {
    return _viewKeys.putIfAbsent(
      tabId,
      () => GlobalKey<TerminalViewState>(debugLabel: 'terminal_$tabId'),
    );
  }

  void _scheduleActiveRefresh() {
    if (_refreshScheduled) return;
    _refreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshScheduled = false;
      if (!mounted) return;
      _refreshActiveTerminal();
    });
  }

  /// 页面/标签重新可见时, 重置自动跟随并滚到底部, 避免输出停在旧画面。
  void _refreshActiveTerminal() {
    if (!mounted || !_pageActive || !_appResumed) return;
    final tab = homeController.terminalTabManager.activeTab;
    if (tab == null) return;
    final state = _viewKeys[tab.id]?.currentState;
    state?.scrollToBottom();
    // 可见性切换后的首帧内布局约束可能还未稳定, 下一帧再补一次。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_pageActive || !_appResumed) return;
      if (homeController.terminalTabManager.activeTab?.id != tab.id) return;
      _viewKeys[tab.id]?.currentState?.scrollToBottom();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _viewKeys.clear();
    super.dispose();
  }

  void _showTopSnack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        behavior: SnackBarBehavior.floating,
        margin: EdgeInsets.only(
          left: 16,
          right: 16,
          bottom: MediaQuery.of(context).size.height - 170,
        ),
      ),
    );
  }

  String? _selectedText(TerminalTab tab) {
    final selection = tab.controller.selection;
    if (selection == null) return null;
    final text = tab.terminal.buffer.getText(selection);
    return text.trim().isEmpty ? null : text;
  }

  String _fullLogText(TerminalTab tab) {
    return tab.logText.trim();
  }

  Future<void> _copySelected(
    BuildContext context,
    TerminalTabManager manager,
  ) async {
    final tab = manager.activeTab;
    if (tab == null) {
      _showTopSnack(context, '暂无选中内容');
      return;
    }

    final text = _selectedText(tab);
    if (text == null) {
      _showTopSnack(context, '暂无选中内容');
      return;
    }

    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    _showTopSnack(context, '已复制选中内容');
  }

  Future<void> _copyAll(
    BuildContext context,
    TerminalTabManager manager,
  ) async {
    final tab = manager.activeTab;
    if (tab == null) {
      _showTopSnack(context, '暂无内容可复制');
      return;
    }

    final text = _fullLogText(tab);
    if (text.isEmpty) {
      _showTopSnack(context, '暂无内容可复制');
      return;
    }

    await Clipboard.setData(ClipboardData(text: text));
    if (!context.mounted) return;
    _showTopSnack(context, '日志已复制');
  }

  Future<void> _clearActiveTerminal(
    BuildContext context,
    TerminalTabManager manager,
  ) async {
    final tab = manager.activeTab;
    if (tab == null) {
      _showTopSnack(context, '暂无终端可清空');
      return;
    }

    tab.controller.clearSelection();
    tab.terminal.eraseDisplay();
    tab.terminal.eraseScrollbackOnly();
    tab.clearLog();
    // 同时向容器发送 clear, 清理提示符与残留输出
    tab.pty?.writeString('clear\n');
    _showTopSnack(context, '终端已清空');
  }

  Future<void> _exportActiveLog(
    BuildContext context,
    TerminalTabManager manager,
  ) async {
    final tab = manager.activeTab;
    if (tab == null) {
      _showTopSnack(context, '暂无日志可导出');
      return;
    }

    final text = _fullLogText(tab);
    if (text.isEmpty) {
      _showTopSnack(context, '暂无日志可导出');
      return;
    }

    try {
      final granted = await _ensureStoragePermission(context);
      if (!granted) return;

      final dir = Directory('/storage/emulated/0/Download/Sandbox');
      await dir.create(recursive: true);
      final timestamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final file = File('${dir.path}/terminal-log-$timestamp.txt');
      await file.writeAsString(text);
      if (!context.mounted) return;
      _showTopSnack(context, '已导出: ${file.path}');
    } catch (e) {
      if (!context.mounted) return;
      _showTopSnack(context, '导出失败: $e');
    }
  }

  Future<bool> _ensureStoragePermission(BuildContext context) async {
    var status = await Permission.manageExternalStorage.status;
    if (status.isGranted) return true;

    status = await Permission.manageExternalStorage.request();
    if (status.isGranted) return true;

    var storageStatus = await Permission.storage.status;
    if (!storageStatus.isGranted) {
      storageStatus = await Permission.storage.request();
    }
    if (storageStatus.isGranted) return true;

    if (!context.mounted) return false;
    _showTopSnack(context, '需要存储权限才能导出 log');
    return false;
  }

  /// 与 WebUI 二级工具栏一致的底部内联玻璃工具条。
  Widget _buildTerminalToolbar(
    BuildContext context,
    TerminalTabManager manager,
  ) {
    final activeFontSize = manager.activeTab?.fontSize ?? _defaultFontSize;
    final fontSize = activeFontSize.round();
    final syncWithNavBar = homeController.syncToolbarWithNavBar;
    final waterGlass = homeController.glassStyle.value == 5;
    final iconColor = waterGlass ? Colors.black : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: GlassPanel(
        chrome: syncWithNavBar,
        borderRadius: BorderRadius.circular(18),
        opacity: homeController.cardGlassOpacity.value,
        blur: syncWithNavBar
            ? homeController.glassNavBlurSigma
            : homeController.glassBlurSigma,
        // 水玻璃下工具栏小卡片与顶栏/底部导航保持同一套按压抖动效果，
        // 并同步受防抖动开关控制；其它玻璃风格不附加包装层。
        waterPress: WaterGlassPressKind.card,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Row(
            children: [
              _toolButton(
                tooltip: '复制选中',
                icon: Icons.content_copy,
                iconColor: iconColor,
                onPressed: () => _copySelected(context, manager),
              ),
              _toolButton(
                tooltip: '复制全部',
                icon: Icons.copy_all,
                iconColor: iconColor,
                onPressed: () => _copyAll(context, manager),
              ),
              _toolButton(
                tooltip: '清空',
                icon: Icons.cleaning_services_outlined,
                iconColor: iconColor,
                onPressed: () => _clearActiveTerminal(context, manager),
              ),
              const Spacer(),
              _toolButton(
                tooltip: '缩小字体',
                icon: Icons.text_decrease,
                iconColor: iconColor,
                onPressed: activeFontSize <= _minFontSize
                    ? null
                    : () => _changeFontSize(manager, -1),
              ),
              Tooltip(
                message: '当前字号 $fontSize',
                child: SizedBox(
                  width: 30,
                  height: 38,
                  child: Center(
                    child: Text(
                      '$fontSize',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: iconColor,
                      ),
                    ),
                  ),
                ),
              ),
              _toolButton(
                tooltip: '放大字体',
                icon: Icons.text_increase,
                iconColor: iconColor,
                onPressed: activeFontSize >= _maxFontSize
                    ? null
                    : () => _changeFontSize(manager, 1),
              ),
              // 字号被调大/调小后，一键恢复到默认字号 (13)。
              _toolButton(
                tooltip: '恢复默认字号 (${_defaultFontSize.round()})',
                icon: Icons.restart_alt,
                iconColor: iconColor,
                onPressed: activeFontSize == _defaultFontSize
                    ? null
                    : () => _resetFontSize(manager),
              ),
              const Spacer(),
              _toolButton(
                tooltip: '导出 log',
                icon: Icons.ios_share,
                iconColor: iconColor,
                onPressed: () => _exportActiveLog(context, manager),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _toolButton({
    required String tooltip,
    required IconData icon,
    required VoidCallback? onPressed,
    Color? iconColor,
  }) {
    // 水玻璃下工具条按键带按压形变 / 水光；其它样式原样返回。
    return WaterGlassInteractive(
      kind: WaterGlassPressKind.icon,
      glowClipRadius: 19,
      enabled: onPressed != null,
      child: IconButton(
        tooltip: tooltip,
        icon: Icon(icon, size: 21, color: iconColor),
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 38, minHeight: 38),
        onPressed: onPressed,
      ),
    );
  }

  void _changeFontSize(TerminalTabManager manager, double delta) {
    final tab = manager.activeTab;
    if (tab == null) return;
    final next = (tab.fontSize + delta)
        .clamp(_minFontSize, _maxFontSize)
        .toDouble();
    if (next == tab.fontSize) return;
    setState(() => tab.fontSize = next);
  }

  void _resetFontSize(TerminalTabManager manager) {
    final tab = manager.activeTab;
    if (tab == null || tab.fontSize == _defaultFontSize) return;
    setState(() => tab.fontSize = _defaultFontSize);
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final manager = homeController.terminalTabManager;
      final tabs = manager.tabs;
      final activeIndex = tabs.isEmpty
          ? 0
          : manager.activeTabIndex.value.clamp(0, tabs.length - 1);
      final activeId = tabs.isEmpty ? null : tabs[activeIndex].id;
      final ids = tabs.map((t) => t.id).join('\u0001');
      _viewKeys.removeWhere((id, _) => !tabs.any((t) => t.id == id));
      if (_pageActive &&
          _appResumed &&
          activeId != null &&
          (activeId != _lastActiveTabId || ids != _lastTabIds)) {
        _scheduleActiveRefresh();
      }
      _lastActiveTabId = activeId;
      _lastTabIds = ids;
      return Column(
        children: [
          TabStrip(
            items: [
              for (final t in tabs)
                TabStripItem(id: t.id, title: t.title, icon: Icons.terminal),
            ],
            activeIndex: activeIndex,
            opacity: homeController.cardGlassOpacity.value,
            blur: homeController.glassNavBlurSigma,
            activeColor: homeController.navSelectionColorValue,
            onSelect: (i) => manager.switchToTab(i),
            onClose: (i) => _showCloseConfirmDialog(i, manager),
            onReorder: (o, n) => manager.reorderTab(o, n),
            trailing: [
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                child: IconButton(
                  tooltip: '新建终端',
                  icon: const Icon(Icons.add, size: 22),
                  onPressed: () => homeController.newTerminalTab(),
                ),
              ),
            ],
          ),
          Expanded(
            child: tabs.isEmpty
                ? const Center(child: Text('暂无终端'))
                : IndexedStack(
                    index: activeIndex,
                    children: tabs.map(_buildTerminalContent).toList(),
                  ),
          ),
          if (homeController.terminalToolbarVisible.value)
            _buildTerminalToolbar(context, manager),
        ],
      );
    });
  }

  Widget _buildTerminalContent(TerminalTab tab) {
    return ClipRect(
      child: Obx(
        () => DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(
              alpha: homeController.terminalOverlayOpacity.value,
            ),
          ),
          child: TerminalView(
            tab.terminal,
            key: _keyFor(tab.id),
            controller: tab.controller,
            readOnly: false,
            backgroundOpacity: 0,
            textStyle: TerminalStyle(fontSize: tab.fontSize),
            theme: ManjaroTerminalTheme(),
          ),
        ),
      ),
    );
  }

  Future<void> _showCloseConfirmDialog(
    int index,
    TerminalTabManager manager,
  ) async {
    // 弹窗背景复用应用底部背景（壁纸）并自行模糊，且按屏幕尺寸居中裁切，
    // 因此弹窗里的壁纸与主页背景完全对齐，视觉效果与底部导航栏一致。
    //
    // 先等弹窗真正关闭（拿到返回值）再关标签：之前在 onPressed 里
    // 先 Get.back() 再 closeTab()，关闭标签会立刻重建标签栏 / 终端视图，
    // 弹窗路由的退场动画被中途打断，表现为终端关了但弹窗还挂着，
    // 需要再点一次「确定」才消失。
    final confirmed = await Get.dialog<bool>(
      transitionDuration: const Duration(milliseconds: 100),
      useSafeArea: false,
      barrierColor: Colors.black.withValues(alpha: 0.06),
      Dialog(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        insetPadding: const EdgeInsets.symmetric(horizontal: 36),
        child: GlassDialogCard(
          imagePath: homeController.homeBackgroundPath.value,
          opacity: homeController.cardGlassOpacity.value,
          blur: homeController.glassBlurSigma,
          child: MediaQuery.withNoTextScaling(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(22, 20, 14, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.warning_amber_rounded, size: 22),
                      SizedBox(width: 8),
                      Text(
                        '确认关闭',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Padding(
                    padding: EdgeInsets.only(right: 8),
                    child: Text('确定要关闭这个终端吗？'),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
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
                      // 确认键直接用 Material 按钮的固定半透明底色，不再叠加
                      // GlassButtonSurface/实时玻璃，避免点击水波纹重绘时整屏闪烁。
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
                          child: const Text('确定'),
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
    );
    if (confirmed != true) return;
    manager.closeTab(index);
    if (manager.tabs.isEmpty) {
      homeController.terminalToolbarVisible.value = false;
    }
  }
}

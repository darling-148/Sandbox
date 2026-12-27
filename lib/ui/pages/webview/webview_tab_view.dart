import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../controllers/app_web_controller.dart';
import '../../controllers/terminal_controller.dart';
import '../../controllers/webview_tab_manager.dart';
import '../../widgets/glass_panel.dart';
import '../../widgets/tab_strip.dart';
import '../../widgets/water_glass_effects.dart';
import '../love/love_game_view.dart';

/// 通用 WebUI 多标签视图: 与终端标签视图对等。
/// - 默认无标签 (显示空态), 标签栏常驻; 无标签时右侧固定按钮为 +, 有标签时为刷新
/// - 点击已激活标签 -> 独占编辑其 URL (泡泡消失, 整条标签栏变输入框)
/// - + 直接在标签栏新增空标签并进入编辑; 未填写则不创建
/// - 再次点击 WebUI 导航图标 -> 底部弹出二级浏览器工具栏 (< > 居中 + 等)
class WebViewTabView extends StatefulWidget {
  const WebViewTabView({super.key});

  @override
  State<WebViewTabView> createState() => _WebViewTabViewState();
}

class _WebViewTabViewState extends State<WebViewTabView>
    with WidgetsBindingObserver {
  late final HomeController homeController = Get.find<HomeController>();
  late final WebViewTabManager manager = homeController.webViewTabManager;
  final TextEditingController _urlCtl = TextEditingController();
  Worker? _editWorker;
  bool _pageActive = true;
  bool _appResumed = true;
  bool _syncScheduled = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _editWorker = ever<int?>(manager.editingIndex, (idx) {
      if (idx != null && idx >= 0 && idx < manager.tabs.length) {
        _urlCtl.text = manager.tabs[idx].url;
        _urlCtl.selection = TextSelection(
          baseOffset: 0,
          extentOffset: _urlCtl.text.length,
        );
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageActive = LovePageActive.of(context);
    _scheduleActiveSync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appResumed = state == AppLifecycleState.resumed;
    _scheduleActiveSync();
  }

  /// 延后到帧结束统一同步各标签的激活态, 避免在 build 中触发平台调用。
  void _scheduleActiveSync() {
    if (_syncScheduled) return;
    _syncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _syncScheduled = false;
      if (!mounted) return;
      _syncActiveStates();
    });
  }

  void _syncActiveStates() {
    final tabs = manager.tabs;
    final active = manager.activeIndex.value;
    for (var i = 0; i < tabs.length; i++) {
      final on = _pageActive && _appResumed && i == active;
      tabs[i].controller.setActive(on);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _editWorker?.dispose();
    _urlCtl.dispose();
    for (final t in manager.tabs) {
      t.controller.setActive(false);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final tabs = manager.tabs;
      final hasTabs = tabs.isNotEmpty;
      final activeIndex = hasTabs
          ? manager.activeIndex.value.clamp(0, tabs.length - 1)
          : 0;
      final editing = manager.editingIndex.value;
      final showToolbar = homeController.webviewToolbarVisible.value;
      _scheduleActiveSync();

      return Column(
        children: [
          if (editing != null)
            _buildEditBar()
          else
            TabStrip(
              items: [
                for (final t in tabs)
                  TabStripItem(id: t.id, title: t.title, icon: Icons.language),
              ],
              activeIndex: activeIndex,
              opacity: homeController.cardGlassOpacity.value,
              blur: homeController.glassNavBlurSigma,
              activeColor: homeController.navSelectionColorValue,
              onSelect: (i) {
                if (i == manager.activeIndex.value) {
                  manager.beginEdit(i);
                } else {
                  manager.activeIndex.value = i;
                }
              },
              onClose: (i) => manager.closeTab(i),
              onReorder: (o, n) => manager.reorder(o, n),
              trailing: [
                WaterGlassInteractive(
                  kind: WaterGlassPressKind.icon,
                  glowClipRadius: 22,
                  child: hasTabs
                      ? IconButton(
                          tooltip: '刷新',
                          icon: const Icon(Icons.refresh, size: 22),
                          onPressed: () => manager.refresh(activeIndex),
                        )
                      : IconButton(
                          tooltip: '新建 WebUI',
                          icon: const Icon(Icons.add, size: 22),
                          onPressed: () => manager.beginEditNew(),
                        ),
                ),
              ],
            ),
          Expanded(
            child: hasTabs
                ? IndexedStack(
                    index: activeIndex,
                    children: [
                      for (final t in tabs)
                        _WebViewKeyboardViewport(
                          key: ValueKey(t.id),
                          controller: t.controller,
                          enabled: editing == null,
                          child: t.controller.buildView(),
                        ),
                    ],
                  )
                : const Center(child: Text('暂无 WebUI')),
          ),
          if (showToolbar) _buildBrowserToolbar(context, activeIndex),
        ],
      );
    });
  }

  Widget _buildEditBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: GlassPanel(
        borderRadius: BorderRadius.circular(18),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        opacity: homeController.cardGlassOpacity.value,
        blur: homeController.glassBlurSigma,
        child: SizedBox(
          height: 48,
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _urlCtl,
                  autofocus: true,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.go,
                  style: const TextStyle(fontSize: 13),
                  decoration: const InputDecoration(
                    isDense: true,
                    border: InputBorder.none,
                    hintText: 'http://... 或 端口号',
                  ),
                  onSubmitted: (v) => manager.commitEdit(v),
                ),
              ),
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                child: IconButton(
                  tooltip: '确定',
                  icon: const Icon(Icons.check, size: 20),
                  onPressed: () => manager.commitEdit(_urlCtl.text),
                ),
              ),
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                child: IconButton(
                  tooltip: '取消',
                  icon: const Icon(Icons.close, size: 20),
                  onPressed: () => manager.cancelEdit(),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBrowserToolbar(BuildContext context, int activeIndex) {
    final hasTabs = manager.tabs.isNotEmpty;
    final controller = hasTabs ? manager.tabs[activeIndex].controller : null;
    final syncWithNavBar = homeController.syncToolbarWithNavBar;
    final waterGlass = homeController.glassStyle.value == 5;
    final iconColor = waterGlass ? Colors.black : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      // 水玻璃下与底部导航栏同步模糊度，其它风格保持原卡片玻璃效果。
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
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                enabled: controller != null,
                child: IconButton(
                  tooltip: '后退',
                  icon: Icon(Icons.chevron_left, color: iconColor),
                  onPressed: controller == null
                      ? null
                      : () => controller.goBack(),
                ),
              ),
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                enabled: controller != null,
                child: IconButton(
                  tooltip: '前进',
                  icon: Icon(Icons.chevron_right, color: iconColor),
                  onPressed: controller == null
                      ? null
                      : () => controller.goForward(),
                ),
              ),
              const Spacer(),
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                child: IconButton(
                  tooltip: '新建标签页',
                  icon: Icon(Icons.add, color: iconColor),
                  onPressed: () => manager.beginEditNew(),
                ),
              ),
              const Spacer(),
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                enabled: controller != null,
                child: IconButton(
                  tooltip: '在浏览器中打开',
                  icon: Icon(Icons.open_in_browser, color: iconColor),
                  onPressed: controller == null
                      ? null
                      : () => _openExternal(manager.tabs[activeIndex].url),
                ),
              ),
              WaterGlassInteractive(
                kind: WaterGlassPressKind.icon,
                glowClipRadius: 22,
                child: IconButton(
                  tooltip: '收起工具栏',
                  icon: Icon(Icons.close, size: 20, color: iconColor),
                  onPressed: () =>
                      homeController.webviewToolbarVisible.value = false,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openExternal(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }
}

/// 键盘弹出时保持 WebView 原尺寸不变，仅把网页整体向上平移，
/// 让底部输入区停在输入法上方，并从顶部裁掉超出部分。
class _WebViewKeyboardViewport extends StatefulWidget {
  const _WebViewKeyboardViewport({
    super.key,
    required this.controller,
    required this.enabled,
    required this.child,
  });

  final AppWebController controller;
  final bool enabled;
  final Widget child;

  @override
  State<_WebViewKeyboardViewport> createState() =>
      _WebViewKeyboardViewportState();
}

class _WebViewKeyboardViewportState extends State<_WebViewKeyboardViewport> {
  final GlobalKey _boxKey = GlobalKey();
  double _pendingInset = 0;
  double _pendingScreenHeight = 0;
  double _lastOverlap = -1;

  @override
  void dispose() {
    widget.controller.setKeyboardOverlap(0);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _pendingInset = MediaQuery.viewInsetsOf(context).bottom;
    _pendingScreenHeight = MediaQuery.sizeOf(context).height;
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncOverlap());
    return KeyedSubtree(key: _boxKey, child: widget.child);
  }

  void _syncOverlap() {
    if (!mounted) return;
    final box = _boxKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached || !box.hasSize) return;
    double overlap = 0;
    if (widget.enabled && _pendingInset > 0) {
      final bottom = box.localToGlobal(Offset(0, box.size.height)).dy;
      final keyboardTop = _pendingScreenHeight - _pendingInset;
      overlap = bottom - keyboardTop;
      if (!overlap.isFinite || overlap < 0) overlap = 0;
    }
    if ((overlap - _lastOverlap).abs() < 0.5) return;
    _lastOverlap = overlap;
    widget.controller.setKeyboardOverlap(overlap);
  }
}

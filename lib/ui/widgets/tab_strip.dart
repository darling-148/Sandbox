import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'glass_panel.dart';
import 'top_bar_style.dart';
import 'water_glass_effects.dart';

/// 一个标签项 (通用, 无业务语义)。
class TabStripItem {
  final String id;
  final String title;
  final IconData icon;

  const TabStripItem({
    required this.id,
    required this.title,
    required this.icon,
  });
}

/// 通用标签栏组件。
/// - 未激活: 仅图标+文字, 无背景/边框
/// - 激活: 会「流动」滑到当前标签的胶囊气泡 (跟随顶部栏玻璃参数) + 图标/文字高亮
/// - 标签之间有淡灰色隔离竖线
/// - 长按可拖动排序 (带动效)
/// - 右侧固定的自定义按钮 (trailing)
/// - 即使没有任何标签也常驻显示
class TabStrip extends StatefulWidget {
  final List<TabStripItem> items;
  final int activeIndex;
  final ValueChanged<int> onSelect;
  final ValueChanged<int>? onClose;
  final void Function(int oldIndex, int newIndex)? onReorder;

  /// 右侧固定按钮 (如刷新 / 新建)。
  final List<Widget> trailing;

  final double opacity;
  final double blur;

  /// 选中标签的高亮色（默认白色）。
  final Color activeColor;

  static const Color _defaultActiveColor = Colors.white;
  static const double _height = 48;

  const TabStrip({
    super.key,
    required this.items,
    required this.activeIndex,
    required this.onSelect,
    this.onClose,
    this.onReorder,
    this.trailing = const [],
    this.opacity = 0.6,
    this.blur = 18,
    this.activeColor = _defaultActiveColor,
  });

  @override
  State<TabStrip> createState() => _TabStripState();
}

class _TabStripState extends State<TabStrip>
    with SingleTickerProviderStateMixin {
  static const Duration _flowDuration = Duration(milliseconds: 420);
  static const double _stretchRatio = 0.12;

  final GlobalKey _stackKey = GlobalKey();
  final Map<String, GlobalKey> _chipKeys = {};

  late final AnimationController _controller;

  /// 气泡动画起点 / 终点（标签在不同位置时宽度可能不同，所以用矩形插值）。
  Rect? _fromRect;
  Rect? _toRect;
  int _lastActive = -1;

  @override
  void initState() {
    super.initState();
    _lastActive = widget.activeIndex;
    _controller = AnimationController(vsync: this, duration: _flowDuration)
      ..addListener(() => setState(() {}));
  }

  @override
  void didUpdateWidget(covariant TabStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.items, oldWidget.items)) {
      final ids = widget.items.map((e) => e.id).toSet();
      _chipKeys.removeWhere((id, _) => !ids.contains(id));
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  GlobalKey _keyFor(String id) => _chipKeys.putIfAbsent(id, () => GlobalKey());

  Rect get _currentRect {
    final to = _toRect;
    if (to == null) return Rect.zero;
    final from = _fromRect;
    if (from == null) return to;
    final t = Curves.easeOutCubic.transform(_controller.value);
    return Rect.lerp(from, to, t)!;
  }

  /// 测量当前激活标签的实际矩形（相对标签列表区域），驱动气泡滑动。
  /// 逐帧只做轻量测量；位置/尺寸未变时不会触发重建。
  void _measure() {
    if (!mounted) return;
    final index = widget.activeIndex;
    if (index < 0 || index >= widget.items.length) {
      _lastActive = index;
      if (_toRect != null) {
        setState(() {
          _fromRect = null;
          _toRect = null;
        });
      }
      return;
    }
    final stackBox =
        _stackKey.currentContext?.findRenderObject() as RenderBox?;
    final chipBox = _chipKeys[widget.items[index].id]?.currentContext
        ?.findRenderObject() as RenderBox?;
    if (stackBox == null ||
        chipBox == null ||
        !stackBox.hasSize ||
        !chipBox.hasSize) {
      return;
    }
    final rect =
        chipBox.localToGlobal(Offset.zero, ancestor: stackBox) & chipBox.size;
    final indexChanged = index != _lastActive;
    _lastActive = index;
    if (!indexChanged && rect == _toRect) return;

    if (indexChanged) {
      final start = _toRect == null ? rect : _currentRect;
      setState(() {
        _fromRect = start;
        _toRect = rect;
      });
      _controller.forward(from: 0);
    } else if (_controller.isAnimating) {
      // 切换动画进行中布局又发生微调（字体加粗/滚动）：只更新终点，不打断动画。
      setState(() => _toRect = rect);
    } else {
      setState(() {
        _fromRect = rect;
        _toRect = rect;
        _controller.value = 1;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measure());
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: GlassPanel(
        chrome: true,
        borderRadius: BorderRadius.circular(18),
        padding: const EdgeInsets.symmetric(horizontal: 6),
        opacity: widget.opacity,
        blur: widget.blur,
        // 水玻璃下顶部标签栏与卡片保持同一套按压倾斜 / 拉伸 / 回弹动效，
        // 并同步受防抖动开关控制；其它玻璃风格不附加额外包装层。
        waterPress: WaterGlassPressKind.card,
        child: MediaQuery.withNoTextScaling(
          child: SizedBox(
            height: TabStrip._height,
            child: Row(
              children: [
                Expanded(
                  child: Stack(
                    key: _stackKey,
                    children: [
                      if (_toRect != null) _buildBubble(),
                      Positioned.fill(
                        child: NotificationListener<ScrollNotification>(
                          onNotification: (_) {
                            WidgetsBinding.instance.addPostFrameCallback(
                              (_) => _measure(),
                            );
                            return false;
                          },
                          child: _buildList(context),
                        ),
                      ),
                    ],
                  ),
                ),
                ...widget.trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// 选中的流动气泡：位置由 [_measure] 测量、由 [_controller] 插值。
  Widget _buildBubble() {
    final rect = _currentRect;
    final t = Curves.easeOutCubic.transform(_controller.value);
    final stretch = _controller.isAnimating
        ? math.sin(t * math.pi) * rect.width * _stretchRatio
        : 0.0;
    return Positioned(
      left: rect.left - stretch / 2,
      top: rect.top,
      width: rect.width + stretch,
      height: rect.height,
      child: IgnorePointer(
        child: GlassButtonSurface(
          chrome: true,
          borderRadius: BorderRadius.circular(16),
          opacity: widget.opacity,
          blur: widget.blur,
          color: topBarBubbleFill(widget.activeColor, widget.opacity),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();
    if (widget.onReorder == null) {
      return ListView.builder(
        scrollDirection: Axis.horizontal,
        itemCount: widget.items.length,
        itemBuilder: (context, index) => _buildEntry(context, index),
      );
    }
    return ReorderableListView.builder(
      scrollDirection: Axis.horizontal,
      buildDefaultDragHandles: true,
      itemCount: widget.items.length,
      onReorder: (oldIndex, newIndex) {
        if (newIndex > oldIndex) newIndex -= 1;
        if (oldIndex != newIndex) widget.onReorder!(oldIndex, newIndex);
      },
      proxyDecorator: (child, index, animation) {
        return AnimatedBuilder(
          animation: animation,
          builder: (context, _) {
            final t = Curves.easeInOut.transform(animation.value);
            return Transform.scale(
              scale: 1 + 0.08 * t,
              child: Material(
                color: Colors.transparent,
                shadowColor: Colors.black26,
                elevation: 6 * t,
                borderRadius: BorderRadius.circular(20),
                child: child,
              ),
            );
          },
        );
      },
      itemBuilder: (context, index) => _buildEntry(context, index),
    );
  }

  /// 每个条目 = 分隔竖线(非首个) + 标签 chip, 带 key 供拖动排序。
  Widget _buildEntry(BuildContext context, int index) {
    final item = widget.items[index];
    return Padding(
      key: ValueKey(item.id),
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (index != 0)
            Container(
              width: 1,
              height: 18,
              margin: const EdgeInsets.symmetric(horizontal: 5),
              color: Colors.grey.withValues(alpha: 0.28),
            ),
          _buildChip(context, index, item),
        ],
      ),
    );
  }

  Widget _buildChip(BuildContext context, int index, TabStripItem item) {
    final active = index == widget.activeIndex;
    // 选中态的背景气泡由外层 [_buildBubble] 统一绘制并负责流动动画，
    // 这里只负责文字/图标随选中状态变化。
    final Color neutral = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.62);
    // 选中气泡底色偏浅，统一使用深色字。
    final Color fg = active ? topBarBubbleForeground() : neutral;

    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AnimatedScale(
          scale: active ? 1.14 : 1.0,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          child: Icon(item.icon, size: 15, color: fg),
        ),
        const SizedBox(width: 6),
        ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 130),
          child: AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut,
            style: TextStyle(
              fontSize: 13,
              color: fg,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
            ),
            child: Text(item.title, overflow: TextOverflow.ellipsis),
          ),
        ),
        if (widget.onClose != null) ...[
          const SizedBox(width: 2),
          _TabCloseButton(
            // 选中标签的关闭 × 使用红色，未选中保持普通前景色。
            color: active ? Colors.red : fg,
            accent: widget.activeColor,
            onTap: () => widget.onClose!(index),
          ),
        ],
      ],
    );

    final chip = SizedBox(
      height: kTopBubbleSize,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOut,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: content,
      ),
    );

    // key 放在未施加变换的外层，气泡测量始终拿到静态布局矩形。
    return WaterGlassInteractive(
      key: _keyFor(item.id),
      kind: WaterGlassPressKind.chip,
      glowClipRadius: 16,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onSelect(index),
        child: chip,
      ),
    );
  }
}

/// 标签关闭按钮：更大的点击区域 + 悬停/按压反馈。
/// 反馈色与导航栏“选中颜色”保持一致，属通用玻璃控制键样式。
class _TabCloseButton extends StatefulWidget {
  const _TabCloseButton({
    required this.color,
    required this.accent,
    required this.onTap,
  });

  final Color color;
  final Color accent;
  final VoidCallback onTap;

  @override
  State<_TabCloseButton> createState() => _TabCloseButtonState();
}

class _TabCloseButtonState extends State<_TabCloseButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final highlighted = _hovered || _pressed;
    return Tooltip(
      message: '关闭标签',
      child: WaterGlassInteractive(
        kind: WaterGlassPressKind.icon,
        glowClipRadius: kTopBubbleSize / 2,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => setState(() => _hovered = true),
          onExit: (_) => setState(() => _hovered = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapDown: (_) => setState(() => _pressed = true),
            onTapUp: (_) => setState(() => _pressed = false),
            onTapCancel: () => setState(() => _pressed = false),
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              // 与顶部标签气泡、顶栏图标点击气泡保持同一尺寸。
              width: kTopBubbleSize,
              height: kTopBubbleSize,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: highlighted
                    ? widget.accent.withValues(alpha: 0.22)
                    : Colors.transparent,
              ),
              child: Icon(
                Icons.close,
                size: 19,
                color: widget.color.withValues(
                  alpha: _pressed ? 1.0 : (_hovered ? 0.95 : 0.82),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/gestures.dart' show kPrimaryButton;
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:get/get.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../../core/config/ui_preferences.dart';
import 'top_bar_style.dart';

/// 去除玻璃上点击行 / 跳转项 / 按钮的 Material 水波纹、按压高亮与
/// 状态遮罩（overlayColor）；避免玻璃面板上点击时闪出一层白色底色。
///
/// 同时覆写常见 Material 按钮主题，使未显式指定 `style` 的按钮
/// （如 IconButton / TextButton / FilledButton 等）也不绘制按压白底。
final Expando<ThemeData> _glassTapFlashFreeThemeCache =
    Expando<ThemeData>('glassTapFlashFreeTheme');

ThemeData glassTapFlashFreeTheme(ThemeData base) {
  final cached = _glassTapFlashFreeThemeCache[base];
  if (cached != null) return cached;
  const noOverlay = WidgetStatePropertyAll<Color?>(Colors.transparent);
  const noInk = ButtonStyle(
    overlayColor: noOverlay,
    splashFactory: NoSplash.splashFactory,
  );
  ButtonStyle noInkWith(ButtonStyle? existing) => noInk.merge(existing);
  final themed = base.copyWith(
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: Colors.transparent,
    splashFactory: NoSplash.splashFactory,
    iconButtonTheme: IconButtonThemeData(
      style: noInkWith(base.iconButtonTheme.style),
    ),
    textButtonTheme: TextButtonThemeData(
      style: noInkWith(base.textButtonTheme.style),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: noInkWith(base.filledButtonTheme.style),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: noInkWith(base.outlinedButtonTheme.style),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: noInkWith(base.elevatedButtonTheme.style),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: noInkWith(base.segmentedButtonTheme.style),
    ),
    floatingActionButtonTheme: base.floatingActionButtonTheme.copyWith(
      splashColor: Colors.transparent,
      hoverColor: Colors.transparent,
      focusColor: Colors.transparent,
    ),
  );
  _glassTapFlashFreeThemeCache[base] = themed;
  return themed;
}

/// 在 [child] 子树中禁用 Material 点击白底 / 水波纹 / 高亮。
Widget withoutGlassTapFlash(BuildContext context, Widget child) {
  return Theme(data: glassTapFlashFreeTheme(Theme.of(context)), child: child);
}

/// 始终以同一 [Theme] 组件包裹 [child]，仅按 [enabled] 切换是否去除点击白底。
///
/// 在页面根部用条件分支决定是否包 [Theme] 会让样式 5 与其它样式之间切换时
/// 整棵子树被卸载重建（例如音乐页的 lifecycle 被 dispose 后停止播放）。
Widget glassTapFlashScope(
  BuildContext context,
  Widget child, {
  required bool enabled,
}) {
  final base = Theme.of(context);
  return Theme(
    data: enabled ? glassTapFlashFreeTheme(base) : base,
    child: child,
  );
}

/// 水玻璃（样式 5）下按钮显式 `overlayColor` 用透明值，其它样式返回 null
/// 保留原 Material 按压反馈。用于 `styleFrom(overlayColor: ...)`：
/// 显式 style 的 overlayColor 会覆盖外层 Theme，必须在调用处传入。
Color? glassTapOverlayColor() {
  final style =
      homeControllerOrNull()?.glassStyle.value ?? UiPreferences.glassStyle;
  return style == 5 ? Colors.transparent : null;
}

/// 水玻璃（样式 5）的按键 / 卡片交互形态。
///
/// - [button]：普通胶囊按钮、操作键、弹窗动作，按下轻缩 + 松手弹簧回弹；
/// - [chip]：标签、分段、导航项等小件，幅度适中；
/// - [icon]：顶栏 / 工具栏 / 关闭等纯图标键，缩小更明显；
/// - [tile]：列表行、设置项、动作条目，保持横向构图稳定；
/// - [card]：卡片 / 弹窗，按下轻倾 + 水光扫过 + 果冻回弹 + 径向水光。
enum WaterGlassPressKind { button, chip, icon, tile, card }

/// 水玻璃触摸辉光层（已停用点击辉光）。
///
/// 旧实现在按压时通过 `GlassGlowLayer` / `GlassGlow` 叠加冷白径向辉光，
/// 在浅色玻璃上会表现为点击瞬间闪白 / 变色。这里仅保留组件与参数接口，
/// 不再叠加任何颜色层；卡片和按钮的按压只保留缩放 / 回弹等运动反馈。
class WaterGlassGlow extends StatelessWidget {
  const WaterGlassGlow({
    super.key,
    required this.child,
    this.kind = WaterGlassPressKind.button,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.glowColor,
    this.glow = true,
  });

  final Widget child;
  final WaterGlassPressKind kind;
  final BorderRadiusGeometry borderRadius;

  /// 覆盖默认水色辉光颜色；为 null 时按 [kind] 取默认水蓝色。
  final Color? glowColor;
  final bool glow;

  @override
  Widget build(BuildContext context) {
    return child;
  }
}

/// 水玻璃全套按压动效：squash & stretch、触摸径向水光、松手弹簧晃动。
///
/// 直接复用 packages 中的渲染原语：
/// - `RawLiquidStretch`：与 `LiquidStretch` 相同的体积守恒拉伸矩阵；
/// - `OffsetResistanceExtension.withResistance`：拖拽阻尼；
/// - `GlassGlowLayer` / `GlassGlow`：与 `GlassButton` 一致的触摸径向辉光。
///
/// 动画只作用在 `RepaintBoundary` 之上的 Transform / RawLiquidStretch 图层，
/// 玻璃主体（含 BackdropFilter / 实时折射层）不参与重绘与重新采样。
///
/// 本组件只负责运动本身（不监听玻璃样式）；调用方（如 `GlassPanel` 或
/// [WaterGlassInteractive]）只在当前为水玻璃（样式 5）时挂载它。通过外层
/// `Listener` 监听指针而非手势竞技场，不会抢走按钮 / 卡片内部的点击与滑动。
/// 指针移动超过 [dragThreshold] 时视为滚动/滑动手势，立即取消按压动画。
class WaterGlassPress extends StatefulWidget {
  const WaterGlassPress({
    super.key,
    required this.child,
    this.kind = WaterGlassPressKind.button,
    this.enabled = true,
    this.cornerRadius = 24,
    this.pressScale,
    this.stretch,
    this.rotation,
    this.dragThreshold = 14.0,
  });

  final Widget child;
  final WaterGlassPressKind kind;
  final bool enabled;

  /// 卡片水光扫过时裁剪用的圆角半径（仅 [WaterGlassPressKind.card] 使用）。
  final double cornerRadius;

  /// 可选：覆盖该类型的按压缩放、拉伸、旋转幅度（一般用于特殊尺寸控件）。
  final double? pressScale;
  final double? stretch;
  final double? rotation;
  final double dragThreshold;

  @override
  State<WaterGlassPress> createState() => _WaterGlassPressState();
}

class _WaterGlassPressState extends State<WaterGlassPress>
    with TickerProviderStateMixin {
  static const SpringDescription _pressDownSpring = SpringDescription(
    mass: 1,
    stiffness: 640,
    damping: 34,
  );
  static const SpringDescription _pressReleaseSpring = SpringDescription(
    mass: 1,
    stiffness: 360,
    damping: 12,
  );
  static const SpringDescription _pressCancelSpring = SpringDescription(
    mass: 1,
    stiffness: 360,
    damping: 24,
  );
  static const SpringDescription _dragReleaseSpring = SpringDescription(
    mass: 1,
    stiffness: 240,
    damping: 11,
  );
  static const double _dragResistance = 0.10;

  late final AnimationController _press;
  late final AnimationController _dragX;
  late final AnimationController _dragY;
  late final Listenable _motion;

  int? _pointer;
  bool _tracking = false;
  Offset _downLocal = Offset.zero;
  Offset _lastLocal = Offset.zero;
  Duration _lastTimestamp = Duration.zero;
  double _velocityX = 0;
  double _velocityY = 0;
  double _baseLeanX = 0;
  double _baseLeanY = 0;
  double _leanX = 0;
  double _leanY = 0;
  Alignment _pressAlignment = Alignment.center;

  @override
  void initState() {
    super.initState();
    _press = AnimationController.unbounded(vsync: this, value: 0);
    _dragX = AnimationController.unbounded(vsync: this, value: 0);
    _dragY = AnimationController.unbounded(vsync: this, value: 0);
    _motion = Listenable.merge([_press, _dragX, _dragY]);
    LiquidGlassRuntime.activeListenable.addListener(_onGlassRuntimeChanged);
  }

  void _onGlassRuntimeChanged() {
    if (LiquidGlassRuntime.isActive) return;
    // 后台暂停时收掉按压/拖拽弹簧动画，避免 Ticker 在后台继续驱动重绘。
    _pointer = null;
    _tracking = false;
    _velocityX = 0;
    _velocityY = 0;
    _leanX = 0;
    _leanY = 0;
    _press.stop();
    _dragX.stop();
    _dragY.stop();
    _press.value = 0;
    _dragX.value = 0;
    _dragY.value = 0;
  }

  @override
  void didUpdateWidget(covariant WaterGlassPress oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _pointer = null;
      _tracking = false;
      _press.stop();
      _dragX.stop();
      _dragY.stop();
      _press.value = 0;
      _dragX.value = 0;
      _dragY.value = 0;
    }
    // 父级重建（例如按钮自身 setState / Obx 刷新）不得打断正在进行的按压；
    // 指针事件仍由当前 State 持有，等指针抬起或取消时正常收尾。
  }

  @override
  void dispose() {
    LiquidGlassRuntime.activeListenable.removeListener(_onGlassRuntimeChanged);
    _press.dispose();
    _dragX.dispose();
    _dragY.dispose();
    super.dispose();
  }

  _WaterPressSpec get _spec {
    final base = _specFor(widget.kind);
    return _WaterPressSpec(
      pressScale: widget.pressScale ?? base.pressScale,
      stretch: widget.stretch ?? base.stretch,
      rotation: widget.rotation ?? base.rotation,
      releaseImpulse: base.releaseImpulse,
    );
  }

  void _handlePointerDown(PointerDownEvent event, BuildContext boxContext) {
    if (!widget.enabled || _tracking || !LiquidGlassRuntime.isActive) return;
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryButton) == 0) {
      return;
    }

    _pointer = event.pointer;
    _tracking = true;
    _downLocal = event.localPosition;
    _lastLocal = event.localPosition;
    _lastTimestamp = event.timeStamp;
    _velocityX = 0;
    _velocityY = 0;

    _dragX.stop();
    _dragY.stop();
    _dragX.value = 0;
    _dragY.value = 0;

    final box = boxContext.findRenderObject() as RenderBox?;
    final size = box != null && box.hasSize ? box.size : Size.zero;
    final nx = size.width > 0
        ? ((event.localPosition.dx / size.width) * 2 - 1).clamp(-1.0, 1.0)
        : 0.0;
    final ny = size.height > 0
        ? ((event.localPosition.dy / size.height) * 2 - 1).clamp(-1.0, 1.0)
        : 0.0;
    _baseLeanX = nx;
    _baseLeanY = ny;
    _leanX = nx;
    _leanY = ny;
    _pressAlignment = Alignment(nx * 0.85, ny * 0.85);

    _press.stop();
    _press.animateWith(
      SpringSimulation(
        _pressDownSpring,
        _press.value,
        1.0,
        _press.velocity.clamp(-2.0, 2.0).toDouble(),
      ),
    );
  }

  void _handlePointerMove(PointerMoveEvent event) {
    if (!_tracking || event.pointer != _pointer) return;
    final total = event.localPosition - _downLocal;
    if (total.distance > widget.dragThreshold) {
      // 手指在列表 / 卡片 / 滑块上滑动时取消按压，避免误触发晃动与拉伸。
      _release(damped: true, clearDrag: true);
      return;
    }

    final dt = (event.timeStamp - _lastTimestamp).inMicroseconds / 1000000.0;
    if (dt > 0.0001) {
      final vx = (event.localPosition.dx - _lastLocal.dx) / dt;
      final vy = (event.localPosition.dy - _lastLocal.dy) / dt;
      _velocityX = _velocityX * 0.35 + vx * 0.65;
      _velocityY = _velocityY * 0.35 + vy * 0.65;
    }
    _lastLocal = event.localPosition;
    _lastTimestamp = event.timeStamp;

    // 与 LiquidStretch 相同的阻尼拉伸：先阻尼拖拽距离，再交给 RawLiquidStretch。
    final resisted = total.withResistance(_dragResistance);
    _dragX.value = resisted.dx;
    _dragY.value = resisted.dy;
    _leanX = (_baseLeanX + resisted.dx / 42.0).clamp(-1.4, 1.4);
    _leanY = (_baseLeanY + resisted.dy / 42.0).clamp(-1.4, 1.4);
  }

  void _handlePointerUp(PointerUpEvent event) {
    if (!_tracking || event.pointer != _pointer) return;
    _release(damped: false);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (!_tracking || event.pointer != _pointer) return;
    _release(damped: true);
  }

  void _release({required bool damped, bool clearDrag = false}) {
    if (!_tracking) return;
    _tracking = false;
    _pointer = null;

    final spec = _spec;
    final pressAmount = _press.value.clamp(0.0, 1.0).toDouble();
    _press.animateWith(
      SpringSimulation(
        damped ? _pressCancelSpring : _pressReleaseSpring,
        _press.value,
        0.0,
        _press.velocity.clamp(-3.0, 3.0).toDouble(),
      ),
    );

    if (clearDrag) {
      _dragX.stop();
      _dragY.stop();
      _dragX.value = 0;
      _dragY.value = 0;
      return;
    }

    final dragMagnitude = math.sqrt(
      _dragX.value * _dragX.value + _dragY.value * _dragY.value,
    );
    final tapInfluence = (1 - dragMagnitude / widget.dragThreshold)
        .clamp(0.0, 1.0)
        .toDouble();
    // 轻点也保留一记向下的果冻回弹；快速点按未完全压下时也有可见反馈。
    final tapAmount = (0.35 + 0.65 * pressAmount) * tapInfluence;
    final impulseY = spec.releaseImpulse * tapAmount;
    final impulseX = -_leanX * spec.releaseImpulse * 0.6 * tapAmount;
    final targetVx = (_velocityX * 0.45 + impulseX).clamp(-700.0, 700.0);
    final targetVy = (_velocityY * 0.45 + impulseY).clamp(-700.0, 700.0);

    _dragX.animateWith(
      SpringSimulation(_dragReleaseSpring, _dragX.value, 0.0, targetVx),
    );
    _dragY.animateWith(
      SpringSimulation(_dragReleaseSpring, _dragY.value, 0.0, targetVy),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    final spec = _spec;
    final isCard = widget.kind == WaterGlassPressKind.card;
    // 玻璃主体单独成层：按压动画只改上层 Transform / RawLiquidStretch，
    // 不重建、不重绘玻璃子树，避免 BackdropFilter / 实时折射被反复采样。
    final surface = RepaintBoundary(child: widget.child);

    return Builder(
      builder: (boxContext) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (e) => _handlePointerDown(e, boxContext),
        onPointerMove: _handlePointerMove,
        onPointerUp: _handlePointerUp,
        onPointerCancel: _handlePointerCancel,
        child: AnimatedBuilder(
          animation: _motion,
          child: surface,
          builder: (context, animatedChild) {
            final p = _press.value;
            final scale = 1.0 + (spec.pressScale - 1.0) * p;
            final dragX = _dragX.value;
            final dragY = _dragY.value;
            final stretchPixels = Offset(
              dragX * spec.stretch,
              dragY * spec.stretch,
            );
            final rotation = spec.rotation * (_leanX * p + dragX / 48.0);

            // 始终保留相同的包装层结构（Transform / RawLiquidStretch /
            // CustomPaint），只改变参数：绝不在按压/回弹过程中按动画值
            // 动态插入或移除包装 widget，否则子树会在按下瞬间被卸载重建，
            // 导致按钮点击、手势识别器与列表状态丢失（按键功能失效）。
            Widget content = animatedChild!;
            // packages 的 RawLiquidStretch：按像素拉伸并保持体积感。
            content = RawLiquidStretch(
              stretchPixels: stretchPixels,
              child: content,
            );
            // 保留固定 CustomPaint 结构以维持子树稳定（按压不重建按钮），
            // 但卡片不再绘制白色水光扫过 / 顶部水线，避免点击瞬间闪白。
            content = CustomPaint(
              foregroundPainter: isCard ? const _WaterCardSheenPainter() : null,
              child: content,
            );
            content = Transform.scale(
              scale: scale,
              alignment: _pressAlignment,
              child: content,
            );
            if (isCard) {
              final lean = p.clamp(0.0, 1.25).toDouble();
              final tiltX = _leanY * 0.026 * lean;
              final tiltY = -_leanX * 0.030 * lean;
              final matrix = Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateX(tiltX)
                ..rotateY(tiltY)
                ..rotateZ(rotation);
              content = Transform(
                alignment: _pressAlignment,
                transform: matrix,
                child: content,
              );
            } else {
              content = Transform.rotate(angle: rotation, child: content);
            }
            return content;
          },
        ),
      ),
    );
  }
}

/// 水玻璃卡片前景水光占位：保留固定 CustomPaint 包装结构（避免按压时
/// 子树重建导致按键失效），不再绘制白色扫光与顶部水线，取消点击闪白。
class _WaterCardSheenPainter extends CustomPainter {
  const _WaterCardSheenPainter();

  @override
  void paint(Canvas canvas, Size size) {}

  @override
  bool shouldRepaint(covariant _WaterCardSheenPainter oldDelegate) => false;
}

/// 水玻璃按键/卡片通用包装：仅在全局玻璃类型为水玻璃（5）时启用，
/// 其它玻璃风格原样返回 [child]，不改变布局、命中区域与 Material 交互。
///
/// 用于没有独立 `GlassPanel` 底座的交互控件（顶栏图标、标签、列表动作等）。
/// 如果控件本身已经由 `GlassPanel` 渲染，请直接给 `GlassPanel` 传
/// `waterPress`，让辉光落在玻璃裁剪层内部而不是额外套一层 ClipRRect。
class WaterGlassInteractive extends StatelessWidget {
  const WaterGlassInteractive({
    super.key,
    required this.child,
    this.kind = WaterGlassPressKind.button,
    this.enabled = true,
    this.glow = true,
    this.glowColor,
    this.glowClipRadius = 24,
    this.pressScale,
    this.stretch,
    this.rotation,
    this.dragThreshold = 14.0,
  });

  final Widget child;
  final WaterGlassPressKind kind;
  final bool enabled;
  final bool glow;
  final Color? glowColor;
  final double glowClipRadius;
  final double? pressScale;
  final double? stretch;
  final double? rotation;
  final double dragThreshold;

  @override
  Widget build(BuildContext context) {
    final home = homeControllerOrNull();
    if (home == null) {
      return UiPreferences.glassStyle == 5
          ? _buildActive(
              context,
              antiShake: UiPreferences.antiShakeEnabled,
            )
          : child;
    }
    return Obx(() {
      if (home.glassStyle.value != 5) return child;
      // 防抖动开关同步控制水玻璃按键的按压晃动 / 回弹动效。
      return _buildActive(context, antiShake: home.antiShakeEnabled.value);
    });
  }

  Widget _buildActive(BuildContext context, {bool antiShake = false}) {
    if (!enabled) return child;
    // 水玻璃下统一去掉按钮点击的 Material 白色底闪 / 水波纹。
    Widget content = withoutGlassTapFlash(context, child);
    if (glow) {
      content = WaterGlassGlow(
        kind: kind,
        borderRadius: BorderRadius.circular(glowClipRadius),
        glowColor: glowColor,
        child: content,
      );
    }
    return WaterGlassPress(
      kind: kind,
      // 开启防抖动时保持原样子树（无缩放 / 拉伸 / 晃动）。
      enabled: !antiShake,
      cornerRadius: glowClipRadius,
      pressScale: pressScale,
      stretch: stretch,
      rotation: rotation,
      dragThreshold: dragThreshold,
      child: content,
    );
  }
}

_WaterPressSpec _specFor(WaterGlassPressKind kind) {
  switch (kind) {
    case WaterGlassPressKind.button:
      return const _WaterPressSpec(
        pressScale: 0.94,
        stretch: 0.32,
        rotation: 0.020,
        releaseImpulse: 190.0,
      );
    case WaterGlassPressKind.chip:
      return const _WaterPressSpec(
        pressScale: 0.94,
        stretch: 0.28,
        rotation: 0.016,
        releaseImpulse: 170.0,
      );
    case WaterGlassPressKind.icon:
      return const _WaterPressSpec(
        pressScale: 0.88,
        stretch: 0.26,
        rotation: 0.028,
        releaseImpulse: 180.0,
      );
    case WaterGlassPressKind.tile:
      return const _WaterPressSpec(
        pressScale: 0.975,
        stretch: 0.22,
        rotation: 0.012,
        releaseImpulse: 190.0,
      );
    case WaterGlassPressKind.card:
      return const _WaterPressSpec(
        pressScale: 0.985,
        stretch: 0.45,
        rotation: 0.010,
        releaseImpulse: 240.0,
      );
  }
}

class _WaterPressSpec {
  const _WaterPressSpec({
    required this.pressScale,
    required this.stretch,
    required this.rotation,
    required this.releaseImpulse,
  });

  final double pressScale;
  final double stretch;
  final double rotation;
  final double releaseImpulse;
}

// ignore_for_file: require_trailing_commas

import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';

import 'inherited_liquid_glass.dart';

/// A lightweight, high-performance glass effect widget optimized for
/// scrollable lists and universal platform compatibility.
///
/// This widget uses a custom fragment shader to achieve iOS 26 liquid glass
/// aesthetics while being 5-10x faster than BackdropFilter-based approaches.
///
/// **Lightweight-Specific Parameters:**
/// - [glowIntensity]: Interactive glow strength (0.0-1.0, button press feedback)
/// - [densityFactor]: Elevation physics (0.0-1.0, simulates nested blur darkening)
///
/// These parameters are only used by the lightweight shader (Skia/Web).
/// On Impeller, glow is handled by [GlassGlow] widget and density is not needed.
class LightweightLiquidGlass extends StatefulWidget {
  /// Creates a lightweight liquid glass effect widget.
  const LightweightLiquidGlass({
    required this.child,
    required this.shape,
    this.settings = const LiquidGlassSettings(),
    this.glowIntensity = 0.0,
    this.densityFactor = 0.0,
    this.indicatorWeight = 0.0,
    this.borderStrength = 1.0,
    this.realism = 0.0,
    super.key,
  });

  /// Creates a lightweight glass widget that inherits settings from the
  /// nearest ancestor [LiquidGlassLayer].
  const LightweightLiquidGlass.inLayer({
    required this.child,
    required this.shape,
    this.glowIntensity = 0.0,
    this.densityFactor = 0.0,
    this.indicatorWeight = 0.0,
    this.borderStrength = 1.0,
    this.realism = 0.0,
    super.key,
  }) : settings = null;

  /// The widget to display inside the glass effect.
  final Widget child;

  /// The shape of the glass surface.
  final LiquidShape shape;

  /// The glass effect settings.
  final LiquidGlassSettings? settings;

  /// Interactive glow intensity for button press feedback (Skia/Web only).
  ///
  /// Range: 0.0 (no glow) to 1.0 (full glow)
  ///
  /// On Impeller, use [GlassGlow] widget instead. This parameter is ignored.
  /// On Skia/Web, this controls shader-based glow effect.
  ///
  /// Defaults to 0.0.
  final double glowIntensity;

  /// Density factor for elevation physics (Skia/Web only).
  ///
  /// Range: 0.0 (normal) to 1.0 (fully elevated)
  ///
  /// When a parent container provides blur (batch-blur optimization), elevated
  /// buttons use this to simulate the "double-darkening" effect of nested
  /// BackdropFilters without the O(n) performance cost.
  ///
  /// On Impeller, this is not needed as each widget can have its own blur.
  ///
  /// Defaults to 0.0.
  final double densityFactor;

  /// Thicker, brighter aesthetic for indicators (Skia/Web only).
  ///
  /// Range: 0.0 (default) to 1.0 (thick/bright)
  ///
  /// This allows active indicators (like the pill in GlassSegmentedControl) to
  /// have more visual weight without affecting other glass widgets.
  final double indicatorWeight;

  /// Rim/border strength (Skia/Web only).
  ///
  /// Range: 0.0 (fully borderless, only the glass body tint remains) to
  /// 1.0 (normal iOS 26 hairline rim).
  ///
  /// Defaults to 1.0.
  final double borderStrength;

  /// 厚玻璃真实感强度（倒角折光 / 边缘色散 / 内侧阴影 / 底部焦散）。
  ///
  /// Range: 0.0（经典平面玻璃，保持旧观感）~ 1.0（厚玻璃）。
  /// 由 `GlassMaterial.realism` 按玻璃类型下发，只有需要的玻璃风格才会打开，
  /// 其余风格保持完全一致的旧渲染。
  ///
  /// Defaults to 0.0.
  final double realism;

  // Cache the FragmentProgram (compiled shader code) globally
  static ui.FragmentProgram? _cachedProgram;
  static bool _isPreparing = false;

  // On native: Share one shader instance (efficient)
  // On web: Each widget needs its own instance (CanvasKit requirement)
  static ui.FragmentShader? _sharedShader; // Native only
  static int _prepareEpoch = 0;
  static bool _runtimeHookInstalled = false;

  static void _ensureRuntimeHook() {
    if (_runtimeHookInstalled) return;
    _runtimeHookInstalled = true;
    LiquidGlassRuntime.addSuspendListener(_releaseOnSuspend);
  }

  /// 后台挂起时同步释放共享着色器/程序引用，停止继续占用 GPU。
  static void _releaseOnSuspend() {
    _prepareEpoch++;
    _isPreparing = false;
    _cachedProgram = null;
    final shader = _sharedShader;
    _sharedShader = null;
    shader?.dispose();
  }

  /// Global pre-warm method - loads and compiles the shader program.
  static Future<void> preWarm() async {
    _ensureRuntimeHook();
    if (_cachedProgram != null || _isPreparing) return;
    _isPreparing = true;
    final epoch = _prepareEpoch;
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'packages/liquid_glass_widgets/shaders/lightweight_glass.frag',
      );
      if (epoch != _prepareEpoch) return;
      _cachedProgram = program;

      // On native platforms, create the shared shader instance
      if (!kIsWeb) {
        _sharedShader = program.fragmentShader();
        debugPrint(
            '[LightweightGlass] ✓ Shader precached (native shared mode)');
      } else {
        debugPrint(
            '[LightweightGlass] ✓ Shader program loaded (web per-widget mode)');
      }
    } catch (e) {
      debugPrint('[LightweightGlass] Pre-warm failed: $e');
    } finally {
      if (epoch == _prepareEpoch) {
        _isPreparing = false;
      }
    }
  }

  @override
  State<LightweightLiquidGlass> createState() => _LightweightLiquidGlassState();
}

class _LightweightLiquidGlassState extends State<LightweightLiquidGlass> {
  ui.FragmentShader? _webShader; // Web only: per-widget instance
  bool _loggedCreation = false;

  @override
  void initState() {
    super.initState();
    LightweightLiquidGlass._ensureRuntimeHook();
    LiquidGlassRuntime.activeListenable.addListener(_onRuntimeChanged);
    _initShader();
  }

  void _onRuntimeChanged() {
    if (!LiquidGlassRuntime.isActive) {
      if (kIsWeb && _webShader != null) {
        _webShader!.dispose();
        _webShader = null;
      }
      if (mounted) setState(() {});
      return;
    }
    _initShader();
    if (mounted) setState(() {});
  }

  Future<void> _initShader() async {
    if (!LiquidGlassRuntime.isActive) return;
    var program = LightweightLiquidGlass._cachedProgram;
    if (program == null) {
      await LightweightLiquidGlass.preWarm();
      if (!mounted || !LiquidGlassRuntime.isActive) return;
      program = LightweightLiquidGlass._cachedProgram;
      if (program == null) return;
      if (!kIsWeb) {
        setState(() {});
        return;
      }
    }

    // On web, create a per-widget shader instance
    if (kIsWeb && _webShader == null) {
      final loadedProgram = program;
      if (mounted) {
        setState(() {
          _webShader = loadedProgram.fragmentShader();
          if (!_loggedCreation) {
            debugPrint(
                '[LightweightGlass] ✓ Created web shader for ${widget.shape.runtimeType}');
            _loggedCreation = true;
          }
        });
      }
    }
  }

  @override
  void dispose() {
    LiquidGlassRuntime.activeListenable.removeListener(_onRuntimeChanged);
    // On web, dispose this widget's shader instance
    if (kIsWeb && _webShader != null) {
      _webShader!.dispose();
      _webShader = null;
    }
    // Never dispose the shared shader on native
    super.dispose();
  }

  ui.FragmentShader? get _activeShader {
    if (!LiquidGlassRuntime.isActive) return null;
    return kIsWeb ? _webShader : LightweightLiquidGlass._sharedShader;
  }

  @override
  Widget build(BuildContext context) {
    final inherited =
        context.dependOnInheritedWidgetOfExactType<InheritedLiquidGlass>();
    final settings =
        widget.settings ?? inherited?.settings ?? const LiquidGlassSettings();
    final shader = _activeShader;

    // Optimization: Skip local blur if provided by ancestor and settings match
    final bool skipBlur = (inherited?.isBlurProvidedByAncestor ?? false) &&
        (widget.settings == null ||
            widget.settings?.blur == inherited?.settings.blur);

    if (shader == null) {
      // Shader not ready yet - show fallback
      return ClipPath(
        clipper: ShapeBorderClipper(shape: widget.shape),
        child: Container(
          color: settings.effectiveGlassColor.withValues(alpha: 0.15),
          child: widget.child,
        ),
      );
    }

    return ClipPath(
      clipper: ShapeBorderClipper(shape: widget.shape),
      child: _LightweightGlassEffect(
        shader: shader,
        shaderGeneration: LiquidGlassRuntime.generation,
        settings: settings,
        shape: widget.shape,
        skipBlur: skipBlur,
        glowIntensity: widget.glowIntensity,
        densityFactor: widget.densityFactor,
        indicatorWeight: widget.indicatorWeight,
        borderStrength: widget.borderStrength,
        realism: widget.realism,
        child: widget.child,
      ),
    );
  }
}

class _LightweightGlassEffect extends SingleChildRenderObjectWidget {
  const _LightweightGlassEffect({
    required this.shader,
    required this.shaderGeneration,
    required this.settings,
    required this.shape,
    required this.skipBlur,
    required this.glowIntensity,
    required this.densityFactor,
    required this.indicatorWeight,
    required this.borderStrength,
    required this.realism,
    required super.child,
  });

  final ui.FragmentShader shader;
  final int shaderGeneration;
  final LiquidGlassSettings settings;
  final LiquidShape shape;
  final bool skipBlur;
  final double glowIntensity;
  final double densityFactor;
  final double indicatorWeight;
  final double borderStrength;
  final double realism;

  @override
  RenderObject createRenderObject(BuildContext context) {
    return _RenderLightweightGlass(
      shader: shader,
      shaderGeneration: shaderGeneration,
      settings: settings,
      shape: shape,
      skipBlur: skipBlur,
      glowIntensity: glowIntensity,
      densityFactor: densityFactor,
      indicatorWeight: indicatorWeight,
      borderStrength: borderStrength,
      realism: realism,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderLightweightGlass renderObject,
  ) {
    renderObject
      ..shader = shader
      ..shaderGeneration = shaderGeneration
      ..settings = settings
      ..shape = shape
      ..skipBlur = skipBlur
      ..glowIntensity = glowIntensity
      ..densityFactor = densityFactor
      ..indicatorWeight = indicatorWeight
      ..borderStrength = borderStrength
      ..realism = realism;
  }
}

class _RenderLightweightGlass extends RenderProxyBox {
  _RenderLightweightGlass({
    required ui.FragmentShader shader,
    required int shaderGeneration,
    required LiquidGlassSettings settings,
    required LiquidShape shape,
    required bool skipBlur,
    required double glowIntensity,
    required double densityFactor,
    required double indicatorWeight,
    required double borderStrength,
    required double realism,
  })  : _shader = shader,
        _shaderGeneration = shaderGeneration,
        _settings = settings,
        _shape = shape,
        _skipBlur = skipBlur,
        _glowIntensity = glowIntensity,
        _densityFactor = densityFactor,
        _indicatorWeight = indicatorWeight,
        _borderStrength = borderStrength,
        _realism = realism;

  ui.FragmentShader _shader;
  ui.FragmentShader get shader => _shader;
  set shader(ui.FragmentShader value) {
    if (_shader == value) return;
    _shader = value;
    markNeedsPaint();
  }

  int _shaderGeneration;
  int get shaderGeneration => _shaderGeneration;
  set shaderGeneration(int value) {
    if (_shaderGeneration == value) return;
    _shaderGeneration = value;
    markNeedsPaint();
  }

  LiquidGlassSettings _settings;
  LiquidGlassSettings get settings => _settings;
  set settings(LiquidGlassSettings value) {
    if (_settings == value) return;
    _settings = value;
    markNeedsPaint();
  }

  LiquidShape _shape;
  LiquidShape get shape => _shape;
  set shape(LiquidShape value) {
    if (_shape == value) return;
    _shape = value;
    markNeedsPaint();
  }

  bool _skipBlur;
  bool get skipBlur => _skipBlur;
  set skipBlur(bool value) {
    if (_skipBlur == value) return;
    _skipBlur = value;
    markNeedsPaint();
  }

  double _glowIntensity;
  double get glowIntensity => _glowIntensity;
  set glowIntensity(double value) {
    if (_glowIntensity == value) return;
    _glowIntensity = value;
    markNeedsPaint();
  }

  double _densityFactor;
  double get densityFactor => _densityFactor;
  set densityFactor(double value) {
    if (_densityFactor == value) return;
    _densityFactor = value;
    markNeedsPaint();
  }

  double _indicatorWeight;
  double get indicatorWeight => _indicatorWeight;
  set indicatorWeight(double value) {
    if (_indicatorWeight == value) return;
    _indicatorWeight = value;
    markNeedsPaint();
  }

  double _borderStrength;
  double get borderStrength => _borderStrength;
  set borderStrength(double value) {
    if (_borderStrength == value) return;
    _borderStrength = value;
    markNeedsPaint();
  }

  double _realism;
  double get realism => _realism;
  set realism(double value) {
    if (_realism == value) return;
    _realism = value;
    markNeedsPaint();
  }

  @override
  bool get alwaysNeedsCompositing => true;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child != null) {
      if (!LiquidGlassRuntime.isActive ||
          _shaderGeneration != LiquidGlassRuntime.generation) {
        super.paint(context, offset);
        return;
      }
      // 1. Establish the Backdrop Pass
      final blurSigma = _settings.effectiveBlur;
      if (blurSigma > 0 && !_skipBlur) {
        context.pushLayer(
          BackdropFilterLayer(
            filter: ui.ImageFilter.blur(
              sigmaX: blurSigma,
              sigmaY: blurSigma,
              // 边缘 clamp：滚动时边界不出现半透明溢出，避免抖动。
              tileMode: ui.TileMode.clamp,
            ),
          ),
          (context, offset) {
            // Paint Child & Shader inside the blur context
            _paintGlassContent(context, offset);
          },
          offset,
        );
      } else {
        // No blur needed or skip requested - just paint content
        _paintGlassContent(context, offset);
      }
    }
  }

  void _paintGlassContent(PaintingContext context, Offset offset) {
    // 2. Glass Shader Background Layer (painted first, behind content)
    final canvas = context.canvas;
    final matrix = canvas.getTransform();

    final canvasPhysicalX = matrix[12];
    final canvasPhysicalY = matrix[13];
    final scaleX = matrix[0];
    final scaleY = matrix[5];

    final uOrigin = Offset(
      canvasPhysicalX + (offset.dx * scaleX),
      canvasPhysicalY + (offset.dy * scaleY),
    );

    final uScale = Offset(scaleX, scaleY);

    _updateShaderUniforms(size, uOrigin, uScale);

    final paint = Paint()..shader = _shader;
    canvas.drawRect(offset & size, paint);

    // 3. Child Content Pass (painted on top of glass)
    super.paint(context, offset);
  }

  void _updateShaderUniforms(
      Size size, Offset physicalOrigin, Offset physicalScale) {
    int index = 0;

    // 0, 1: uSize (vec2) - Layout Pixels (Logical)
    _shader.setFloat(index++, size.width);
    _shader.setFloat(index++, size.height);

    // 2, 3: uOrigin (vec2) - Physical Pixels (Window Absolute)
    _shader.setFloat(index++, physicalOrigin.dx);
    _shader.setFloat(index++, physicalOrigin.dy);

    // 4, 5, 6, 7: uGlassColor (vec4)
    final color = _settings.effectiveGlassColor;
    _shader.setFloat(index++, (color.r * 255.0).round().clamp(0, 255) / 255.0);
    _shader.setFloat(index++, (color.g * 255.0).round().clamp(0, 255) / 255.0);
    _shader.setFloat(index++, (color.b * 255.0).round().clamp(0, 255) / 255.0);
    _shader.setFloat(index++, (color.a * 255.0).round().clamp(0, 255) / 255.0);

    // 8: uThickness (float)
    _shader.setFloat(index++, _settings.effectiveThickness);

    // 9, 10: uLightDirection (vec2) - [cos(angle), -sin(angle)]
    final radians = _settings.lightAngle * 3.14159265359 / 180.0;
    _shader.setFloat(index++, math.cos(radians));
    _shader.setFloat(index++, -math.sin(radians));

    // 11: uLightIntensity (float)
    _shader.setFloat(index++, _settings.effectiveLightIntensity);

    // 12: uAmbientStrength (float)
    _shader.setFloat(index++, _settings.effectiveAmbientStrength);

    // 13: uSaturation (float)
    _shader.setFloat(index++, _settings.effectiveSaturation);

    // 14: uRefractiveIndex (float)
    _shader.setFloat(index++, _settings.refractiveIndex);

    // 15: uChromaticAberration (float)
    _shader.setFloat(index++, (_settings.chromaticAberration).clamp(0.0, 1.0));

    // 16: uCornerRadius (float) - Logical
    double cornerRadius = 0.0;
    final dynamic dynShape = _shape;
    final shapeStr = _shape.runtimeType.toString().toLowerCase();

    // 1. Try dynamic property extraction (Highest Accuracy)
    try {
      if (dynShape.borderRadius is double) {
        cornerRadius = dynShape.borderRadius;
      } else if (dynShape.borderRadius is BorderRadius) {
        cornerRadius = dynShape.borderRadius.topLeft.x;
      } else if (dynShape.borderRadius is BorderRadiusGeometry) {
        final resolved = dynShape.borderRadius.resolve(TextDirection.ltr);
        cornerRadius = resolved.topLeft.x;
      } else if (dynShape.radius is double) {
        cornerRadius = dynShape.radius;
      } else if (dynShape.radius is Radius) {
        cornerRadius = dynShape.radius.x;
      }
    } catch (_) {}

    // 2. Class Name Heuristics (Robustness fallback)
    if (cornerRadius == 0.0) {
      if (shapeStr.contains('rounded') || shapeStr.contains('superellipse')) {
        cornerRadius = 16.0; // Standard pill/card radius
      } else if (shapeStr.contains('oval') ||
          shapeStr.contains('circle') ||
          shapeStr.contains('stadium')) {
        cornerRadius = math.min(size.width, size.height) / 2.0;
      }
    }

    final maxRadius = math.min(size.width, size.height) / 2.0;
    cornerRadius = cornerRadius.clamp(0.0, maxRadius);

    _shader.setFloat(index++, cornerRadius);

    // 17, 18: uScale (vec2) - Physical Scale (Includes DPR + Transforms)
    _shader.setFloat(index++, physicalScale.dx);
    _shader.setFloat(index++, physicalScale.dy);

    // 19: uGlowIntensity (float) - Interactive glow strength (0.0-1.0)
    _shader.setFloat(index++, _glowIntensity.clamp(0.0, 1.0));

    // 20: uDensityFactor (float) - Elevation physics (0.0-1.0)
    _shader.setFloat(index++, _densityFactor.clamp(0.0, 1.0));

    // 21: uIndicatorWeight (float) - Indicator style (0.0-1.0)
    _shader.setFloat(index++, _indicatorWeight.clamp(0.0, 1.0));

    // 22: uBorderStrength (float) - Rim/border visibility (0.0-1.0)
    _shader.setFloat(index++, _borderStrength.clamp(0.0, 1.0));

    // 23: uRealism (float) - Thick-glass bevel / dispersion / inner shadow
    _shader.setFloat(index++, _realism.clamp(0.0, 1.0));
  }
}

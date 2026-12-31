import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../liquid_glass_runtime.dart';

/// A shader loader that participates in [LiquidGlassRuntime] lifecycle.
///
/// Unlike `flutter_shaders`' `ShaderBuilder`, this builder:
/// - disposes its [ui.FragmentShader] when the app goes to the background;
/// - reloads the program and creates a fresh shader when the app returns;
/// - always invokes [builder] with a nullable shader so callers can render a
///   GPU-free fallback while suspended or while the shader is reloading.
typedef LifecycleShaderBuilderCallback =
    Widget Function(BuildContext context, ui.FragmentShader? shader, Widget? child);

class LifecycleShaderBuilder extends StatefulWidget {
  const LifecycleShaderBuilder({
    super.key,
    required this.assetKey,
    required this.builder,
    this.child,
  });

  final String assetKey;
  final LifecycleShaderBuilderCallback builder;
  final Widget? child;

  @override
  State<LifecycleShaderBuilder> createState() => _LifecycleShaderBuilderState();
}

class _LifecycleShaderBuilderState extends State<LifecycleShaderBuilder> {
  ui.FragmentShader? _shader;
  bool _loading = false;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    LiquidGlassRuntime.activeListenable.addListener(_onRuntimeChanged);
    _loadShader();
  }

  @override
  void didUpdateWidget(covariant LifecycleShaderBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.assetKey != widget.assetKey) {
      _loadToken++;
      _disposeShader();
      _loadShader();
    }
  }

  void _onRuntimeChanged() {
    if (!LiquidGlassRuntime.isActive) {
      _loadToken++;
      _disposeShader();
    } else {
      _loadShader();
    }
    if (mounted) setState(() {});
  }

  void _disposeShader() {
    _loading = false;
    final shader = _shader;
    _shader = null;
    shader?.dispose();
  }

  void _loadShader() {
    if (!LiquidGlassRuntime.isActive || _shader != null || _loading) return;

    // 冷启动 / 回前台已预热过程序：首帧直接同步创建着色器，
    // 避免先绘制无玻璃兜底帧再切换造成卡片变色。
    final cached = LiquidGlassRuntime.cachedProgram(widget.assetKey);
    if (cached != null) {
      _shader = cached.fragmentShader();
      _loading = false;
      return;
    }

    _loading = true;
    final token = ++_loadToken;
    final generation = LiquidGlassRuntime.generation;
    ui.FragmentProgram.fromAsset(widget.assetKey).then(
      (program) {
        if (!mounted ||
            token != _loadToken ||
            !LiquidGlassRuntime.isActive ||
            generation != LiquidGlassRuntime.generation) {
          return;
        }
        LiquidGlassRuntime.cacheProgram(widget.assetKey, program);
        final shader = program.fragmentShader();
        setState(() {
          _shader = shader;
          _loading = false;
        });
      },
      onError: (Object error, StackTrace stackTrace) {
        if (token == _loadToken) _loading = false;
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stackTrace),
        );
      },
    );
  }

  @override
  void dispose() {
    LiquidGlassRuntime.activeListenable.removeListener(_onRuntimeChanged);
    _loadToken++;
    _disposeShader();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final shader = LiquidGlassRuntime.isActive ? _shader : null;
    return widget.builder(
      context,
      shader,
      widget.child ?? const SizedBox.shrink(),
    );
  }
}

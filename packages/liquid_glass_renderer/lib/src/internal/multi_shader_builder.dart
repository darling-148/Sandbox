// Copyright 2013 The Flutter Authors. All rights reserved.
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/widgets.dart';
import 'package:liquid_glass_renderer/src/liquid_glass_runtime.dart';

/// A callback used by [MultiShaderBuilder].
typedef MultiShaderBuilderCallback = Widget Function(
  BuildContext,
  List<ui.FragmentShader>,
  Widget?,
);

/// A widget that loads and caches [ui.FragmentProgram]s based on asset keys.
///
/// It participates in [LiquidGlassRuntime] lifecycle: when the app is sent to
/// the background, all [ui.FragmentShader] instances and cached programs are
/// released so the glass pipeline stops holding GPU resources. When returning
/// to the foreground, shaders are recreated and the builder is invoked again.
class MultiShaderBuilder extends StatefulWidget {
  /// Create a new [MultiShaderBuilder].
  const MultiShaderBuilder(
    this.builder, {
    required this.assetKeys,
    super.key,
    this.child,
  });

  /// The asset keys used to lookup shaders.
  final List<String> assetKeys;

  /// The child widget to pass through to the [builder], optional.
  final Widget? child;

  /// The builder that provides access to [ui.FragmentShader]s.
  final MultiShaderBuilderCallback builder;

  @override
  State<StatefulWidget> createState() {
    return _MultiShaderBuilderState();
  }

  static bool _suspendHookInstalled = false;

  static void _ensureSuspendHook() {
    if (_suspendHookInstalled) return;
    _suspendHookInstalled = true;
    LiquidGlassRuntime.addSuspendListener(
      _MultiShaderBuilderState._shaderCache.clear,
    );
  }

  /// Precache a [ui.FragmentProgram] based on its [assetKey].
  static Future<void> precacheShader(String assetKey) {
    _ensureSuspendHook();
    if (!LiquidGlassRuntime.isActive) return Future<void>.value();
    if (_MultiShaderBuilderState._shaderCache.containsKey(assetKey)) {
      return Future<void>.value();
    }
    return ui.FragmentProgram.fromAsset(assetKey).then(
      (ui.FragmentProgram program) {
        if (LiquidGlassRuntime.isActive) {
          _MultiShaderBuilderState._shaderCache[assetKey] = program;
        }
      },
      onError: (Object error, StackTrace stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stackTrace),
        );
      },
    );
  }

  /// Precache multiple [ui.FragmentProgram]s based on their [assetKeys].
  static Future<void> precacheShaders(List<String> assetKeys) {
    return Future.wait(
      assetKeys.map(precacheShader),
    );
  }
}

class _MultiShaderBuilderState extends State<MultiShaderBuilder> {
  final Map<String, ui.FragmentShader> _shaders = {};

  static final Map<String, ui.FragmentProgram> _shaderCache =
      <String, ui.FragmentProgram>{};

  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    MultiShaderBuilder._ensureSuspendHook();
    LiquidGlassRuntime.activeListenable.addListener(_onRuntimeChanged);
    _loadShaders();
  }

  @override
  void didUpdateWidget(covariant MultiShaderBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.assetKeys, widget.assetKeys)) {
      _loadShaders();
    }
  }

  void _onRuntimeChanged() {
    if (!LiquidGlassRuntime.isActive) {
      _loadToken++;
      _disposeShaders();
      _shaderCache.clear();
    } else {
      _loadShaders();
    }
    if (mounted) setState(() {});
  }

  void _disposeShaders() {
    for (final shader in _shaders.values) {
      shader.dispose();
    }
    _shaders.clear();
  }

  void _loadShaders() {
    _loadToken++;
    _disposeShaders();
    if (!LiquidGlassRuntime.isActive) return;

    final token = _loadToken;
    final generation = LiquidGlassRuntime.generation;
    final keys = List<String>.of(widget.assetKeys);
    if (keys.isEmpty) return;

    () async {
      try {
        final loaded = <String, ui.FragmentShader>{};
        for (final assetKey in keys) {
          var program = _shaderCache[assetKey];
          program ??= await ui.FragmentProgram.fromAsset(assetKey);
          if (!mounted ||
              token != _loadToken ||
              !LiquidGlassRuntime.isActive ||
              generation != LiquidGlassRuntime.generation) {
            for (final shader in loaded.values) {
              shader.dispose();
            }
            return;
          }
          _shaderCache[assetKey] = program;
          loaded[assetKey] = program.fragmentShader();
        }
        if (!mounted || token != _loadToken) {
          for (final shader in loaded.values) {
            shader.dispose();
          }
          return;
        }
        setState(() {
          _shaders.addAll(loaded);
        });
      } catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(exception: error, stack: stackTrace),
        );
      }
    }();
  }

  @override
  void dispose() {
    LiquidGlassRuntime.activeListenable.removeListener(_onRuntimeChanged);
    _loadToken++;
    _disposeShaders();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Check if all shaders are loaded
    if (!LiquidGlassRuntime.isActive ||
        _shaders.length != widget.assetKeys.length) {
      return widget.child ?? const SizedBox.shrink();
    }

    // Build shader list in the same order as assetKeys
    final shaders = widget.assetKeys.map((key) => _shaders[key]!).toList();

    return widget.builder(context, shaders, widget.child);
  }
}

import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'shaders.dart';

/// 全局液态玻璃 GPU 运行时协调器。
///
/// 应用退到后台 / 任务被清理时调用 [suspend]：
/// - 通知所有玻璃组件同步释放 [ui.FragmentShader]、抓帧图片、几何贴图与图层；
/// - 停止玻璃着色器/模糊管线继续占用 GPU。
///
/// 重新回到前台时先预热着色器，再调用 [resume] 重新激活；
/// 组件保留在控件树中，重新加载后按原有状态继续渲染，界面状态/进程不被销毁。
class LiquidGlassRuntime {
  LiquidGlassRuntime._();

  static bool _active = true;
  static int _generation = 0;

  static final ValueNotifier<bool> _activeNotifier = ValueNotifier<bool>(
    true,
  );

  static final Set<void Function()> _suspendListeners = <void Function()>{};
  static final Set<void Function()> _resumeListeners = <void Function()>{};

  /// 已预热的程序缓存：让冷启动/回前台后的首帧可以同步创建着色器，
  /// 避免首帧先走纯色兜底、下一帧才切换成玻璃导致的卡片变色。
  static final Map<String, ui.FragmentProgram> _programCache =
      <String, ui.FragmentProgram>{};

  /// 当前是否允许 GPU 玻璃渲染。
  static bool get isActive => _active;

  /// 每次挂起 / 恢复都会递增；渲染对象据此判断手中的着色器/贴图是否失效。
  static int get generation => _generation;

  /// 供 State 监听前后台切换。
  static ValueListenable<bool> get activeListenable => _activeNotifier;

  /// 获取已经预热过的 [ui.FragmentProgram]。
  static ui.FragmentProgram? cachedProgram(String assetKey) {
    return _programCache[assetKey];
  }

  /// 缓存已经加载完成的 [ui.FragmentProgram]，供后续同步创建着色器。
  static void cacheProgram(String assetKey, ui.FragmentProgram program) {
    _programCache[assetKey] = program;
  }

  static void addSuspendListener(void Function() listener) {
    _suspendListeners.add(listener);
  }

  static void removeSuspendListener(void Function() listener) {
    _suspendListeners.remove(listener);
  }

  static void addResumeListener(void Function() listener) {
    _resumeListeners.add(listener);
  }

  static void removeResumeListener(void Function() listener) {
    _resumeListeners.remove(listener);
  }

  static void _notifyAll(Set<void Function()> listeners) {
    for (final listener in List<void Function()>.of(listeners)) {
      try {
        listener();
      } catch (error, stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'liquid_glass_runtime',
          ),
        );
      }
    }
  }

  /// 挂起玻璃渲染并同步释放 GPU 资源。
  ///
  /// 该方法是幂等的，可在生命周期回调中安全重复调用。
  static void suspend() {
    if (!_active) return;
    _active = false;
    _generation++;
    _programCache.clear();
    _notifyAll(_suspendListeners);
    _activeNotifier.value = false;
  }

  /// 重新激活玻璃渲染；调用前可先通过 [prewarmShaders] 预热着色器。
  static void resume() {
    if (_active) return;
    _active = true;
    _generation++;
    _notifyAll(_resumeListeners);
    _activeNotifier.value = true;
  }

  /// 按当前主题实际使用的玻璃类型预热 renderer 侧着色器资源。
  ///
  /// - [liquidRenderer]：水玻璃的实时折射管线，仅加载几何融合与最终折射两个
  ///   着色器；普通玻璃不调用，避免无用的 GPU 程序常驻。
  /// - [glassify] / [liquidGlassFilter]：实验性组件，只有真正使用时才预热。
  ///
  /// 原生 [FragmentProgram.fromAsset] 本身有缓存，重复调用只是命中缓存并确保
  /// 重新加载链路可用。
  static Future<void> prewarmShaders({
    bool liquidRenderer = true,
    bool glassify = false,
    bool liquidGlassFilter = false,
  }) async {
    if (!ui.ImageFilter.isShaderFilterSupported) return;
    final keys = <String>[
      if (liquidRenderer) ...<String>[
        ShaderKeys.blendedGeometry,
        ShaderKeys.liquidGlassRender,
      ],
      if (glassify) ShaderKeys.glassify,
      if (liquidGlassFilter) ShaderKeys.liquidGlassFilterShader,
    ];
    if (keys.isEmpty) return;
    final generation = _generation;
    await Future.wait<void>(
      keys.map((key) async {
        if (_programCache.containsKey(key)) return;
        try {
          final program = await ui.FragmentProgram.fromAsset(key);
          // 加载期间如果发生了挂起，丢弃结果，避免后台缓存 GPU 资源。
          if (generation == _generation) {
            _programCache[key] = program;
          }
        } catch (error, stackTrace) {
          FlutterError.reportError(
            FlutterErrorDetails(
              exception: error,
              stack: stackTrace,
              library: 'liquid_glass_runtime',
            ),
          );
        }
      }),
    );
  }
}

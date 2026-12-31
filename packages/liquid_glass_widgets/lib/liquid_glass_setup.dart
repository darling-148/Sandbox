import 'package:flutter/widgets.dart';
import 'package:liquid_glass_renderer/liquid_glass_renderer.dart';
import 'widgets/shared/lightweight_liquid_glass.dart';
import 'widgets/shared/glass_effect.dart';

/// 当前主题实际使用的玻璃渲染类型。
///
/// 初始化 / 回前台时只预热这里启用的着色器，避免把未使用的玻璃渲染器、
/// 指示器着色器和临时图像常驻在 GPU 上。
class LiquidGlassProfile {
  const LiquidGlassProfile({
    this.lightweight = true,
    this.liquidRenderer = false,
    this.interactiveIndicator = false,
    this.glassify = false,
    this.liquidGlassFilter = false,
  });

  /// 普通玻璃 / 水玻璃二层玻璃使用的 lightweight 着色器。
  final bool lightweight;

  /// 水玻璃顶层使用的实时折射管线（几何融合 + 最终折射着色器）。
  final bool liquidRenderer;

  /// `GlassEffect` 使用的交互指示器着色器。
  final bool interactiveIndicator;

  /// 实验性 `Glassify` 组件使用的着色器。
  final bool glassify;

  /// 实验性 `LiquidGlassFilter` 组件使用的着色器。
  final bool liquidGlassFilter;

  /// 只使用 lightweight 着色器（普通玻璃主题）。
  static const LiquidGlassProfile lightweightOnly = LiquidGlassProfile();

  /// 水玻璃主题：顶层实时折射 + 二层 lightweight。
  static const LiquidGlassProfile waterGlass = LiquidGlassProfile(
    liquidRenderer: true,
  );

  /// 冷启动原逻辑：一次性预热所有玻璃着色器，保证首帧不使用兜底。
  static const LiquidGlassProfile all = LiquidGlassProfile(
    liquidRenderer: true,
    interactiveIndicator: true,
    glassify: true,
    liquidGlassFilter: true,
  );

  @override
  bool operator ==(Object other) {
    return other is LiquidGlassProfile &&
        other.lightweight == lightweight &&
        other.liquidRenderer == liquidRenderer &&
        other.interactiveIndicator == interactiveIndicator &&
        other.glassify == glassify &&
        other.liquidGlassFilter == liquidGlassFilter;
  }

  @override
  int get hashCode => Object.hash(
        lightweight,
        liquidRenderer,
        interactiveIndicator,
        glassify,
        liquidGlassFilter,
      );

  @override
  String toString() {
    return 'LiquidGlassProfile(lightweight: $lightweight, '
        'liquidRenderer: $liquidRenderer, '
        'interactiveIndicator: $interactiveIndicator, '
        'glassify: $glassify, '
        'liquidGlassFilter: $liquidGlassFilter)';
  }
}

/// Entry point and configuration for the Liquid Glass Widgets library.
///
/// Use this class to initialize global resources, such as precaching shaders
/// to prevent visual glitches during first-time rendering.
class LiquidGlassWidgets {
  LiquidGlassWidgets._();

  static LiquidGlassProfile _profile = LiquidGlassProfile.lightweightOnly;
  static LiquidGlassProfile get profile => _profile;

  static Future<void> _prewarmProfile(LiquidGlassProfile profile) async {
    try {
      final tasks = <Future<void>>[];
      if (profile.lightweight) {
        tasks.add(LightweightLiquidGlass.preWarm());
      }
      if (profile.interactiveIndicator) {
        tasks.add(GlassEffect.preWarm());
      }
      if (profile.liquidRenderer ||
          profile.glassify ||
          profile.liquidGlassFilter) {
        tasks.add(
          LiquidGlassRuntime.prewarmShaders(
            liquidRenderer: profile.liquidRenderer,
            glassify: profile.glassify,
            liquidGlassFilter: profile.liquidGlassFilter,
          ),
        );
      }
      if (tasks.isEmpty) return;
      await Future.wait(tasks);
    } catch (error, stackTrace) {
      FlutterError.reportError(
        FlutterErrorDetails(
          exception: error,
          stack: stackTrace,
          library: 'liquid_glass_setup',
        ),
      );
    }
  }

  /// Initializes the Liquid Glass library.
  ///
  /// This should be called in your `main()` function after settings have been
  /// loaded so that [profile] can reflect the currently selected glass theme:
  /// ```dart
  /// void main() async {
  ///   WidgetsFlutterBinding.ensureInitialized();
  ///   await LiquidGlassWidgets.initialize(
  ///     profile: LiquidGlassProfile.lightweightOnly,
  ///   );
  ///   runApp(const MyApp());
  /// }
  /// ```
  ///
  /// Only the shaders enabled by [profile] are pre-warmed. Unused glass
  /// renderers are never loaded or kept resident on the GPU; widgets that are
  /// actually mounted later still load their shader lazily.
  static Future<void> initialize({
    LiquidGlassProfile profile = LiquidGlassProfile.all,
  }) async {
    _profile = profile;
    debugPrint('[LiquidGlass] Initializing library ($profile)...');
    await _prewarmProfile(profile);
    debugPrint('[LiquidGlass] Initialization complete.');
  }

  /// 切换当前主题使用的玻璃类型。
  ///
  /// 只预热新类型需要的着色器；旧类型的着色器/图像会随对应控件卸载并由
  /// 运行时释放，不会被继续预热或保留。
  static Future<void> setProfile(LiquidGlassProfile profile) async {
    if (profile == _profile) return;
    final previous = _profile;
    _profile = profile;
    debugPrint('[LiquidGlass] Active profile changed ($profile)');
    // 冷启动按原逻辑预热全部后，若当前主题不使用 GlassEffect，
    // 及时释放其程序与临时采样图片，避免无用 GPU 资源常驻。
    if (previous.interactiveIndicator && !profile.interactiveIndicator) {
      GlassEffect.releaseResources();
    }
    if (_suspendedByLifecycle || !LiquidGlassRuntime.isActive) return;
    await _prewarmProfile(profile);
  }

  static void _scheduleFrame() {
    try {
      WidgetsBinding.instance.scheduleFrame();
    } catch (_) {
      // 生命周期回调可能处于无可用帧调度的测试环境。
    }
  }

  static bool _suspendedByLifecycle = false;
  static int _lifecycleEpoch = 0;

  /// 应用退到后台 / 被清理时调用：停止玻璃着色器与折射管线并释放 GPU 资源。
  ///
  /// 只释放玻璃运行时持有的 GPU 资源，不销毁控件树、业务状态或实时进度。
  static void suspend() {
    _lifecycleEpoch++;
    _suspendedByLifecycle = true;
    LiquidGlassRuntime.suspend();
  }

  /// 应用回到前台时调用：重新预热当前主题实际使用的玻璃着色器/折射器，
  /// 再触发重绘。
  ///
  /// 幂等；若在预热期间再次退到后台或切换了玻璃类型，会以最新状态为准。
  static Future<void> resume() async {
    if (!_suspendedByLifecycle && LiquidGlassRuntime.isActive) return;
    _suspendedByLifecycle = false;
    final epoch = ++_lifecycleEpoch;
    while (true) {
      final profile = _profile;
      await _prewarmProfile(profile);
      if (epoch != _lifecycleEpoch || _suspendedByLifecycle) return;
      // 预热期间主题玻璃类型发生变化时，改为预热最新类型。
      if (profile == _profile) break;
    }
    LiquidGlassRuntime.resume();
    _scheduleFrame();
  }

  /// Global settings override for the entire application.
  ///
  /// If provided, these settings will be used as the base for all glass widgets
  /// unless overridden at the individual widget or layer level.
  static LiquidGlassSettings? globalSettings;
}

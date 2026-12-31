import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:get/get.dart';
import 'package:global_repository/global_repository.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:settings/settings.dart';
import 'dart:async';
import 'dart:io';

import 'generated/l10n.dart';
import 'core/config/app_meta.dart';
import 'core/config/ui_preferences.dart';
import 'core/services/app_permissions.dart';
import 'core/services/foreground_service.dart';
import 'core/lua/script_manager.dart';
import 'core/lua/lua_log.dart';
import 'ui/routes/app_routes.dart';
import 'ui/widgets/sync_black_font_style.dart';
import 'ui/widgets/water_glass_effects.dart';

/// 当前主题玻璃类型对应的预热门控：只有水玻璃（样式 5）才加载实时折射器，
/// 其他普通玻璃仅使用 lightweight 着色器，未使用的玻璃类型不预热、不加载。
LiquidGlassProfile _glassProfileForStyle(int style) {
  return style == 5
      ? LiquidGlassProfile.waterGlass
      : LiquidGlassProfile.lightweightOnly;
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // 冷启动沿用原逻辑：在任何界面构建前一次性预热全部着色器并写入程序缓存，
  // 让首帧即可同步创建 renderer 着色器，避免启动瞬间因加载慢出现卡片变色。
  await LiquidGlassWidgets.initialize();

  final defaultOnError = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) {
    defaultOnError?.call(details);
    final lib = details.library ?? '';
    if (lib == 'Flutter framework') return;
    LuaLog.instance.error('[] ');
  };

  SystemChrome.setEnabledSystemUIMode(
    SystemUiMode.manual,
    overlays: [SystemUiOverlay.top],
  );
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      statusBarBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );
  final packageInfo = await PackageInfo.fromPlatform();
  RuntimeEnvir.initEnvirWithPackageName(packageInfo.packageName);
  AppMeta.update(
    version: packageInfo.version,
    buildNumber: packageInfo.buildNumber,
    packageName: packageInfo.packageName,
  );
  debugPrint('[Startup] package info ms');
  await initSettingStore(RuntimeEnvir.configPath);
  // 覆盖安装 / 旧版升级：先把旧默认值（饱和度 1.0、城市少女壁纸）迁移到
  // 新默认（1.5、鲸鱼水景），保证首屏预解码和界面读取的是一致的升级后值。
  UiPreferences.migrateDefaultsOnUpgrade();
  debugPrint('[Startup] setting store ms');

  // 设置读取完成后收敛到当前主题实际使用的玻璃类型；后续回前台只预热
  // 当前类型，未使用的玻璃管线不再参与恢复预热。
  await LiquidGlassWidgets.setProfile(
    _glassProfileForStyle(UiPreferences.glassStyle),
  );

  // 前台服务初始化（省电配置：无唤醒锁、无周期心跳）。
  ForegroundServiceManager.init();
  debugPrint('[Startup] foreground service init ms');

  // 首次启动必须先同意隐私政策；通知权限在同意后由首帧回调申请。
  final privacyAccepted = UiPreferences.privacyConsentAccepted;
  debugPrint('[Startup] privacy gate ms');

  // 与 Lua 初始化并行预解码当前壁纸，首帧就能直接画出背景图。
  // 否则第二、三次冷启动会先闪一下占位色（偏紫的浅蓝）再弹出壁纸。
  final backgroundPreload = _preloadHomeBackground();
  try {
    await ScriptManager.instance.initialize();
  } catch (_) {
    debugPrint('[Lua] init failed: \n');
  }
  debugPrint('[Startup] Lua init ms');
  await backgroundPreload;

  debugPrint('[Startup] runApp ms');
  runApp(SandboxApp(showPrivacyConsent: !privacyAccepted));
}

/// 把当前壁纸提前解码进 Flutter 图片缓存。
///
/// 首帧前调用，让 `Image.asset` / `Image.file` 的 provider 命中缓存，
/// 避免冷启动时先渲染 `frameBuilder` 的兜底纯色再切换成背景图（视觉闪烁）。
/// 传入的 `cacheWidth` 与 [BubbleBackground] 保持一致（物理屏宽），
/// 否则 provider 的 cacheKey 不同，等于没预热。
Future<void> _preloadHomeBackground() async {
  final path = UiPreferences.homeBackgroundPath;
  if (path.isEmpty) return;
  final view = WidgetsBinding.instance.platformDispatcher.implicitView;
  final cacheWidth = view == null ? null : view.physicalSize.width.round();
  final ImageProvider<Object> provider;
  if (path.startsWith('assets/')) {
    provider = ResizeImage.resizeIfNeeded(cacheWidth, null, AssetImage(path));
  } else {
    final file = File(path);
    if (!file.existsSync()) return;
    provider = ResizeImage.resizeIfNeeded(cacheWidth, null, FileImage(file));
  }
  final stream = provider.resolve(ImageConfiguration.empty);
  final completer = Completer<void>();
  late final ImageStreamListener listener;
  void finish() {
    if (!completer.isCompleted) completer.complete();
    stream.removeListener(listener);
  }

  listener = ImageStreamListener(
    (_, __) => finish(),
    onError: (_, __) => finish(),
  );
  stream.addListener(listener);
  // 自定义大图解码慢时不拖住启动：最多等 800ms，之后照常进入首屏。
  await Future.any(<Future<void>>[
    completer.future,
    Future<void>.delayed(const Duration(milliseconds: 800)),
  ]);
}

class SandboxApp extends StatefulWidget {
  const SandboxApp({super.key, this.showPrivacyConsent = false});

  /// 为 true 时先进入隐私政策同意页，同意后才进入主界面。
  final bool showPrivacyConsent;

  @override
  State<SandboxApp> createState() => _SandboxAppState();
}

class _SandboxAppState extends State<SandboxApp> with WidgetsBindingObserver {
  Timer? _serviceMonitorTimer;
  bool _serviceStartInFlight = false;
  late final Listenable _themeListenable = Listenable.merge([
    syncBlackBlueFontEnabled,
    UiPreferences.glassStyleRevision,
  ]);
  static const Duration _serviceCheckInterval = Duration(seconds: 60);
  int _serviceStartFailures = 0;
  DateTime _lastServiceStartAt = DateTime.fromMillisecondsSinceEpoch(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    UiPreferences.glassStyleRevision.addListener(_onGlassStyleChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_bootstrapServices());
    });
    _startServiceMonitor();
  }

  void _onGlassStyleChanged() {
    unawaited(
      LiquidGlassWidgets.setProfile(
        _glassProfileForStyle(UiPreferences.glassStyle),
      ),
    );
  }

  /// 首帧之后启动前台服务。
  Future<void> _bootstrapServices() async {
    // 首次启动（已同意隐私政策）在首帧后申请一次通知权限，
    // 避免首帧前弹系统授权框被直接丢弃。
    if (!widget.showPrivacyConsent) {
      await requestNotificationPermissionOnce();
    }
    await _ensureForegroundService();
  }

  Future<void> _ensureForegroundService() async {
    if (_serviceStartInFlight) return;
    _serviceStartInFlight = true;
    _lastServiceStartAt = DateTime.now();
    try {
      final result = await ForegroundServiceManager.startService();
      if (result is ServiceRequestSuccess) {
        _serviceStartFailures = 0;
      } else {
        _serviceStartFailures++;
        Log.w(
          'Foreground service start failed: ${result is ServiceRequestFailure ? result.error : 'unknown'}',
          tag: 'Sandbox',
        );
      }
    } catch (e) {
      _serviceStartFailures++;
      Log.e('Foreground service start failed: $e', tag: 'Sandbox');
    } finally {
      _serviceStartInFlight = false;
    }
  }

  Duration get _serviceRetryCooldown {
    final index = (_serviceStartFailures - 1).clamp(0, 4);
    final seconds = 60 * (1 << index);
    return Duration(seconds: seconds > 900 ? 900 : seconds);
  }

  void _startServiceMonitor() {
    // 幂等：回前台时可能重复调用。
    _serviceMonitorTimer?.cancel();
    _serviceMonitorTimer = Timer.periodic(_serviceCheckInterval, (timer) async {
      if (_serviceStartInFlight ||
          ForegroundServiceManager.userClickedStopButton) {
        return;
      }
      final isRunning = await ForegroundServiceManager.isRunningService();
      if (isRunning) {
        // 服务在跑时顺手确认通知还在（内部有 5 分钟节流）。
        await ForegroundServiceManager.ensureNotification();
        return;
      }
      if (DateTime.now().difference(_lastServiceStartAt) <
          _serviceRetryCooldown) {
        return;
      }
      Log.w('Foreground service not running, restarting...', tag: 'Sandbox');
      await _ensureForegroundService();
    });
  }

  @override
  void dispose() {
    _serviceMonitorTimer?.cancel();
    UiPreferences.glassStyleRevision.removeListener(_onGlassStyleChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    switch (state) {
      case AppLifecycleState.resumed:
        // 回到前台：恢复玻璃渲染并重新加载着色器/折射器，界面与实时进度保留。
        unawaited(LiquidGlassWidgets.resume());
        // 恢复轮询，服务被杀则重建，通知被划掉则重新贴出。
        _startServiceMonitor();
        unawaited(_ensureForegroundService());
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        // 退到后台/划掉任务后：停止主题卡片/水玻璃着色器与实时折射，
        // 释放其占用的 GPU 资源；只保留界面进程与实时状态，回前台再按需重载。
        LiquidGlassWidgets.suspend();
        // 停止前台服务轮询：
        // - Android 12+ 不允许应用在后台启动前台服务，轮询既拉不起服务，
        //   还会反复抛异常；
        // - 周期 Timer 会让 CPU 反复唤醒，白白耗电。
        // 后台存活交给前台服务自身的 START_STICKY / allowAutoRestart。
        // 注意：detached 不再删除 Get 控制器/业务状态，保留界面进程与实时进度，
        // 重新打开时由缓存引擎上的同一 Dart 会话继续渲染。
        _serviceMonitorTimer?.cancel();
        _serviceMonitorTimer = null;
        break;
      case AppLifecycleState.inactive:
        // 下拉通知栏、切换应用等短暂失焦：保持轮询，避免反复启停。
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: 'Sandbox',
      theme: ThemeData(
        colorSchemeSeed: Colors.primaries[3],
        dialogTheme: const DialogThemeData(
          actionsPadding: EdgeInsets.fromLTRB(16, 0, 16, 12),
        ),
      ),
      // 仅「选中颜色同步」+ 导航栏选中黑色时把主页等默认字体切成蓝色。
      // 水玻璃（样式 5）下在根主题统一去除 Material 点击白底 / 水波纹 /
      // 高亮；包在 Navigator 外层，弹出菜单和日期选择等路由同样生效。
      builder: (context, child) => ListenableBuilder(
        listenable: _themeListenable,
        builder: (context, _) {
          final base = Theme.of(context);
          var data = syncBlackBlueFontEnabled.value
              ? applySyncBlackBlueFont(base)
              : base;
          if (UiPreferences.glassStyle == 5) {
            data = glassTapFlashFreeTheme(data);
          }
          return Theme(data: data, child: child ?? const SizedBox.shrink());
        },
      ),
      localizationsDelegates: const [
        S.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: S.delegate.supportedLocales,
      initialRoute: widget.showPrivacyConsent
          ? AppRoutes.privacyConsent
          : AppRoutes.main,
      getPages: AppRoutes.routes,
      // 防抖动开启（默认）或水玻璃 / 毛玻璃时取消滚动拉伸抖动；
      // 其它情况保持过滚动动效。
      scrollBehavior: const _AppScrollBehavior(),
    );
  }
}

/// 防抖动开启时取消过滚动拉伸/回弹抖动；水玻璃与毛玻璃始终稳定，
/// 不受开关控制。上下拉升时背景层被缩放会导致采样坐标每帧变化而抖动，
/// 关闭拉伸后保持稳定。
class _AppScrollBehavior extends MaterialScrollBehavior {
  const _AppScrollBehavior();

  bool get _stableGlass =>
      UiPreferences.glassStyle == 5 ||
      UiPreferences.glassStyle == 6 ||
      UiPreferences.antiShakeEnabled;

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    if (!_stableGlass) {
      // 其它玻璃：保持平台默认（Android stretch / iOS 回弹等）。
      return super.buildOverscrollIndicator(context, child, details);
    }
    // 稳定玻璃：拉到顶/底不拉伸，避免玻璃背板模糊反复重采样而抖动。
    return child;
  }
}


import 'dart:async';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:global_repository/global_repository.dart';

import '../utils/app_exit.dart';
import '../lua/script_manager.dart';

/// 前台服务管理类
/// Foreground Service Manager
class ForegroundServiceManager {
  /// 单次平台调用超时时间，避免服务端异常时永远挂起。
  static const Duration _requestTimeout = Duration(seconds: 8);

  /// 标记用户是否点击了停止按钮（只有这种情况才不重建）
  static bool _userClickedStopButton = false;

  /// 通知渠道固定参数。渠道创建后系统不再允许修改重要性，所以换新 id
  /// 让旧版 MIN（几乎不显示）渠道失效，统一用 LOW（静默但稳定显示）。
  static const String _channelId = 'sandbox_keep_alive_v2';
  static const String _notificationTitle = 'Sandbox 正在运行';
  static const String _notificationText = '应用正在后台保持运行状态';
  static const List<NotificationButton> _notificationButtons = [
    NotificationButton(id: 'btn_stop', text: '停止运行'),
  ];

  /// 通知栏小图标（清单里 meta-data 指向 drawable/ic_notification）。
  /// 不指定时插件会回退到应用启动图标（自适应图标），部分机型上状态栏
  /// 会显示成空白方块甚至整条通知被系统忽略。
  static const NotificationIcon _notificationIcon = NotificationIcon(
    metaDataName: 'com.sandbox.app.notification_icon',
  );

  /// 后台任务发回主 isolate 的“停止运行”指令。
  static const String _stopCommand = 'stop_from_notification';

  /// 后台任务发回主 isolate 的“重新显示通知”指令。
  static const String _refreshCommand = 'refresh_notification';

  static bool _taskDataCallbackBound = false;

  /// 构建前台任务选项：始终采用省电配置。
  ///
  /// - `eventAction = nothing`：后台 isolate 完全不做周期性唤醒；
  /// - `allowWakeLock = false`：不持有 CPU 唤醒锁，CPU 可正常休眠；
  ///   前台服务本身仍保证进程优先级与 START_STICKY 重启，通知按钮照常可用。
  ///
  /// 后台稳定由「电池优化豁免」+ 前台服务保证，不靠常驻唤醒锁耗电。
  static ForegroundTaskOptions _taskOptions() {
    return ForegroundTaskOptions(
      eventAction: ForegroundTaskEventAction.nothing(),
      autoRunOnBoot: false,
      allowWakeLock: false,
      allowWifiLock: false,
      // 被系统回收后自动重启服务；划掉最近任务也保持服务（与清单一致）。
      allowAutoRestart: true,
      stopWithTask: false,
    );
  }

  /// 初始化前台服务
  /// Initialize foreground service
  static void init() {
    // 主 isolate 必须注册通信端口，后台任务 sendDataToMain 才能把
    // “停止运行”指令送回来（否则 sendDataToMain 找不到端口，静默丢弃）。
    FlutterForegroundTask.initCommunicationPort();
    // 通知栏按钮回调运行在后台任务 isolate 里，那里的静态标记与主 isolate
    // 不共享，主 isolate 的保活监控仍会把服务拉起来。因此由后台 isolate
    // 发指令回主 isolate，由主 isolate 统一“停服务 + 退出进程”。
    if (!_taskDataCallbackBound) {
      _taskDataCallbackBound = true;
      FlutterForegroundTask.addTaskDataCallback(_onTaskDataFromTask);
    }
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: _channelId,
        channelName: 'Sandbox 后台服务',
        channelDescription: '保持 Sandbox 在后台运行（静默通知）',
        channelImportance: NotificationChannelImportance.LOW,
        priority: NotificationPriority.LOW,
        visibility: NotificationVisibility.VISIBILITY_PUBLIC,
        // 只在首次创建时提醒一次，之后更新通知不重复打扰。
        enableVibration: false,
        playSound: false,
        showWhen: true,
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
      ),
      foregroundTaskOptions: _taskOptions(),
    );
  }

  /// 启动前台服务
  /// Start foreground service
  static Future<ServiceRequestResult> startService() async {
    _userClickedStopButton = false; // 重置停止标记
    Log.i('启动前台服务...', tag: 'ForegroundService');
    try {
      if (await FlutterForegroundTask.isRunningService.timeout(
        _requestTimeout,
      )) {
        // 服务在运行不代表通知一定还在（Android 14+ 允许用户划掉前台通知，
        // 系统也可能在某些机型上隐藏）。这里刷新一次，把通知重新贴出来。
        Log.i('服务已在运行，刷新通知', tag: 'ForegroundService');
        await _refreshNotification();
        return const ServiceRequestSuccess();
      } else {
        Log.i('启动新服务', tag: 'ForegroundService');
        return await FlutterForegroundTask.startService(
          serviceId: 1001,
          // Android 15 起 dataSync 类型的前台服务最多运行 6 小时就会被系统
          // 终止；本应用是长期驻留的终端/本地服务，改用 specialUse 避免超时。
          serviceTypes: const [ForegroundServiceTypes.specialUse],
          notificationTitle: _notificationTitle,
          notificationText: _notificationText,
          notificationIcon: _notificationIcon,
          notificationButtons: _notificationButtons,
          callback: startCallback,
        ).timeout(_requestTimeout);
      }
    } on TimeoutException {
      Log.e('前台服务请求超时，本次放弃', tag: 'ForegroundService');
      return ServiceRequestFailure(
        error: TimeoutException('Foreground service request timeout'),
      );
    } catch (e) {
      Log.e('前台服务请求失败: $e', tag: 'ForegroundService');
      return ServiceRequestFailure(error: e);
    }
  }

  /// 刷新通知（服务必须已在运行）。用于恢复被划掉/被系统隐藏的通知。
  static Future<ServiceRequestResult> _refreshNotification({
    String? title,
    String? text,
  }) async {
    _lastNotificationRefreshAt = DateTime.now();
    try {
      return await FlutterForegroundTask.updateService(
        notificationTitle: title ?? _notificationTitle,
        notificationText: text ?? _notificationText,
        notificationIcon: _notificationIcon,
        notificationButtons: _notificationButtons,
      ).timeout(_requestTimeout);
    } catch (e) {
      Log.e('刷新通知失败: $e', tag: 'ForegroundService');
      return ServiceRequestFailure(error: e);
    }
  }

  /// 上次成功贴出通知的时间，用于避免 30 秒保活监控反复重贴。
  static DateTime? _lastNotificationRefreshAt;

  /// 确保服务运行时通知一定在通知栏里（由保活监控 / 回到前台时调用）。
  ///
  /// [force] 为 true 时跳过节流（用户划掉通知后需要立即重贴）。
  static Future<void> ensureNotification({bool force = false}) async {
    if (_userClickedStopButton) return;
    final last = _lastNotificationRefreshAt;
    if (!force &&
        last != null &&
        DateTime.now().difference(last) < const Duration(minutes: 5)) {
      return;
    }
    if (await isRunningService()) {
      await _refreshNotification();
    }
  }

  /// 停止前台服务（仅在用户点击停止按钮时调用）
  /// Stop foreground service (only called when user clicks stop button)
  static Future<ServiceRequestResult> stopService() async {
    _userClickedStopButton = true; // 标记为用户点击了停止按钮
    Log.i('用户点击停止按钮，停止前台服务', tag: 'ForegroundService');
    return FlutterForegroundTask.stopService();
  }

  /// 后台任务发回的数据：停止服务或者重新贴出通知。
  ///
  /// 后台任务 isolate 只有 `flutter_foreground_task/background` 这一条通道，
  /// 无法直接调用 updateService（会 MissingPluginException），所以统一把
  /// 指令发回主 isolate 处理。
  static void _onTaskDataFromTask(Object data) {
    if (data == _stopCommand) {
      unawaited(stopServiceAndExit());
      return;
    }
    if (data == _refreshCommand) {
      unawaited(ensureNotification(force: true));
    }
  }

  /// 停止服务并退出进程：通知栏「停止运行」/ 保活监控兜底路径。
  ///
  /// 注意不要再先 await stopService：停服务会先销毁后台 isolate，主 isolate
  /// 在后台时也可能随后被系统冻结，导致后面的 exit_app 原生清理来不及执行，
  /// 容器里的 proot/python/node 反而残留。现在统一交给 exit_app：
  /// Android 侧会停服务、清进程树、同 UID 进程、love 进程并结束本进程。
  static Future<void> stopServiceAndExit() async {
    _userClickedStopButton = true;
    // 清掉“希望后台服务运行”的持久化意图，避免下次冷启动自动拉起。
    try {
      await ScriptManager.instance
          .clearProcWantsOnUserStop()
          .timeout(const Duration(milliseconds: 500));
    } catch (e) {
      Log.e('清理后台服务自启意图失败: $e', tag: 'ForegroundService');
    }
    await exitApp();
  }

  /// 获取用户是否点击了停止按钮
  /// Get if user clicked stop button
  static bool get userClickedStopButton => _userClickedStopButton;

  /// 检查服务是否正在运行
  /// Check if service is running
  static Future<bool> isRunningService() async {
    try {
      return await FlutterForegroundTask.isRunningService.timeout(
        _requestTimeout,
      );
    } catch (_) {
      return false;
    }
  }

  /// 更新通知内容
  /// Update notification content
  static Future<void> updateNotification({String? title, String? text}) async {
    if (await isRunningService()) {
      await _refreshNotification(title: title, text: text);
    }
  }
}

/// 前台服务回调函数
/// Foreground service callback
@pragma('vm:entry-point')
void startCallback() {
  FlutterForegroundTask.setTaskHandler(KeepAliveTaskHandler());
}

/// 前台任务处理器
/// Foreground task handler
class KeepAliveTaskHandler extends TaskHandler {
  /// 心跳计数：仅在「后台常驻唤醒」开启时才有周期事件（每 5 分钟一次）。
  int _ticks = 0;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    // 服务启动时调用
    Log.i('前台服务已启动', tag: 'KeepAliveTaskHandler');
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    // 省电模式下 eventAction = nothing，不会走到这里。
    // 这里不要主动重启服务：运行状态由系统 START_STICKY 和主应用监听器负责，
    // 在任务回调里重建会与 restartService 相互触发，形成无限重启循环。
    _ticks++;
    // 每约 30 分钟兜底刷新一次通知：防止某些机型/系统把前台通知静默移除后
    // 一直不再出现。后台 isolate 无法直接调用 updateService，发指令回主
    // isolate 处理（主 isolate 不在时由系统重启后的首帧再次补发）。
    if (_ticks % 6 == 0) {
      FlutterForegroundTask.sendDataToMain(
        ForegroundServiceManager._refreshCommand,
      );
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTaskRemoved) async {
    // 注意：restartService / updateService 也会销毁旧任务并回调这里。
    // 因此这里只记录日志，不能重建服务，否则会造成无限重启。
    Log.i(
      '前台服务任务已销毁, isTaskRemoved: $isTaskRemoved',
      tag: 'KeepAliveTaskHandler',
    );
  }

  @override
  void onNotificationButtonPressed(String id) {
    // 通知按钮点击时调用
    if (id == 'btn_stop') {
      Log.i('用户点击停止按钮', tag: 'KeepAliveTaskHandler');
      // 通知按钮回调在后台任务 isolate 中执行，这里直接调用 stopService 后
      // 再 exit(0) 并不可靠：服务销毁会先一步带走后台 isolate，await 永远不会
      // 返回，主 isolate 也收不到“用户已停止”的标记，30 秒保活监控会把服务
      // 重新拉起来（表现为“停止运行失败”）。改为把指令发回主 isolate。
      FlutterForegroundTask.sendDataToMain(ForegroundServiceManager._stopCommand);
      // 兜底：主 isolate 已不在时也要停掉通知与服务（进程可能由系统回收）。
      unawaited(_stopServiceFallback());
    }
  }

  /// 主 isolate 缺席时的兜底停止：只停服务，不 exit，避免 START_STICKY 重启。
  Future<void> _stopServiceFallback() async {
    await Future<void>.delayed(const Duration(milliseconds: 800));
    try {
      await ForegroundServiceManager.stopService();
    } catch (e) {
      Log.e('兜底停止服务异常: $e', tag: 'KeepAliveTaskHandler');
    }
  }

  @override
  void onNotificationPressed() {
    // 点击通知时调用
    Log.i('用户点击通知', tag: 'KeepAliveTaskHandler');
    FlutterForegroundTask.launchApp('/');
  }

  @override
  void onNotificationDismissed() {
    // 划掉前台通知并不会停止服务；Android 14+ 允许用户划掉前台服务通知，
    // 这里延迟几秒请求主 isolate 重新贴出通知，避免“服务在跑但通知栏没有通知”。
    Log.w('用户划掉通知，准备重新显示', tag: 'KeepAliveTaskHandler');
    unawaited(_restoreNotification());
  }

  Future<void> _restoreNotification() async {
    await Future<void>.delayed(const Duration(seconds: 5));
    FlutterForegroundTask.sendDataToMain(
      ForegroundServiceManager._refreshCommand,
    );
  }
}

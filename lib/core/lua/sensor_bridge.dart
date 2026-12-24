import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:sensors_plus/sensors_plus.dart';

import 'love_bridge.dart';

/// 设备传感器桥接到 LOVE 游戏层。
///
/// LOVE 游戏通过 `host.sensor_start/stop` 控制传感器上报,
/// 通过 `host.on("sensor_accel", fn)` / `host.on("sensor_gyro", fn)` 消费数据。
///
/// 省电: 应用退到后台或画布隐藏/挂起时取消传感器订阅 (传感器是高频耗电来源),
/// 回到前台且画布可见时按原配置自动恢复, 游戏侧无需处理。
class SensorBridge with WidgetsBindingObserver {
  SensorBridge._() {
    WidgetsBinding.instance.addObserver(this);
  }
  static final SensorBridge instance = SensorBridge._();

  final Map<int, _SensorState> _subs = {};
  final Map<int, bool> _canvasActive = {};
  bool _appActive = true;

  void start(int canvasId, Map<String, dynamic> opts) {
    stop(canvasId);

    final s = _SensorState(
      accelerometer: (opts['accelerometer'] ?? opts['accel']) == true,
      gyroscope: (opts['gyroscope'] ?? opts['gyro']) == true,
    );
    _subs[canvasId] = s;
    _sync(canvasId);
  }

  void stop(int canvasId) {
    final s = _subs.remove(canvasId);
    if (s == null) return;
    s.cancel();
  }

  /// 画布是否可见/运行中 (由 LoveGameView 根据页面激活与前后台设置)。
  void setCanvasActive(int canvasId, bool active) {
    if ((_canvasActive[canvasId] ?? true) == active) return;
    _canvasActive[canvasId] = active;
    _sync(canvasId);
  }

  void stopAll() {
    for (final id in _subs.keys.toList()) {
      stop(id);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        _appActive = true;
        for (final id in _subs.keys.toList()) {
          _sync(id);
        }
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        _appActive = false;
        for (final s in _subs.values) {
          s.cancel();
        }
        break;
      case AppLifecycleState.inactive:
        break;
    }
  }

  void _sync(int canvasId) {
    final s = _subs[canvasId];
    if (s == null) return;
    final shouldRun = _appActive && (_canvasActive[canvasId] ?? true);
    if (shouldRun) {
      s.start(canvasId, this);
    } else {
      s.cancel();
    }
  }

  void _push(int canvasId, String type, Map<String, dynamic> data) {
    LoveBridge.instance.send(canvasId, {'type': type, 'data': data});
  }
}

class _SensorState {
  _SensorState({required this.accelerometer, required this.gyroscope});
  final bool accelerometer;
  final bool gyroscope;
  StreamSubscription<AccelerometerEvent>? accelerometerSub;
  StreamSubscription<GyroscopeEvent>? gyroscopeSub;

  void start(int canvasId, SensorBridge bridge) {
    if (accelerometer && accelerometerSub == null) {
      accelerometerSub = accelerometerEventStream().listen(
        (e) => bridge._push(canvasId, 'sensor_accel', {
          'x': e.x,
          'y': e.y,
          'z': e.z,
        }),
        onError: (_) {},
      );
    }
    if (gyroscope && gyroscopeSub == null) {
      gyroscopeSub = gyroscopeEventStream().listen(
        (e) => bridge._push(canvasId, 'sensor_gyro', {
          'x': e.x,
          'y': e.y,
          'z': e.z,
        }),
        onError: (_) {},
      );
    }
  }

  void cancel() {
    accelerometerSub?.cancel();
    accelerometerSub = null;
    gyroscopeSub?.cancel();
    gyroscopeSub = null;
  }
}

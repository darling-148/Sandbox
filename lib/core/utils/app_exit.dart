import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

const MethodChannel _sandboxChannel = MethodChannel('sandbox_channel');

bool _exiting = false;

/// 安全退出应用。
///
/// 直接 `exit(0)` 只杀进程、不结束 Activity 任务，系统下次启动时会恢复
/// 已经随进程销毁的 FlutterFragment 与缓存引擎，表现为打开后黑屏/卡死。
/// 因此先让 Android 结束并移除任务，再结束 Dart 进程。
Future<void> exitApp() async {
  if (_exiting) return;
  _exiting = true;
  try {
    await _sandboxChannel
        .invokeMethod('exit_app')
        .timeout(const Duration(milliseconds: 800));
  } catch (_) {
    // 原生通道不可用时仍然退出，避免用户点了退出却没有反应。
  }
  await Future<void>.delayed(const Duration(milliseconds: 200));
  exit(0);
}

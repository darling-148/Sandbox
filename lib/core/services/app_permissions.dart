import 'package:global_repository/global_repository.dart';

import '../config/ui_preferences.dart';
import 'foreground_service.dart';

/// 申请通知权限（用于前台服务与后台任务提醒）。
///
/// 仅在用户同意隐私政策后调用，避免在首次启动、尚未同意政策时弹出系统授权框。
/// 返回申请后的状态：已授权返回 true。
Future<bool> requestNotificationPermission() async {
  try {
    var status = await Permission.notification.status.timeout(
      const Duration(seconds: 3),
    );
    if (status.isDenied) {
      status = await Permission.notification.request().timeout(
        const Duration(seconds: 5),
      );
    }
    return status.isGranted;
  } catch (_) {
    // 权限申请失败不应阻断应用启动。
    return false;
  }
}

/// 首次启动（同意隐私政策后）自动申请一次通知权限，之后不再自动弹窗。
///
/// 授权成功后立即刷新前台服务通知，确保刚授权的通知马上出现在通知栏。
Future<void> requestNotificationPermissionOnce() async {
  if (UiPreferences.notificationPermissionPrompted) return;
  UiPreferences.markNotificationPermissionPrompted();
  final granted = await requestNotificationPermission();
  if (granted) {
    await ForegroundServiceManager.ensureNotification(force: true);
  }
}

/// 当前是否已获得通知权限（Android 13 以下默认返回 true）。
Future<bool> isNotificationPermissionGranted() async {
  try {
    return await Permission.notification.isGranted.timeout(
      const Duration(seconds: 3),
    );
  } catch (_) {
    return true;
  }
}

/// 打开系统通知设置页，供用户手动开启通知权限。
Future<void> openNotificationSettings() async {
  try {
    await openAppSettings();
  } catch (_) {
    // 忽略：部分系统不允许跳转。
  }
}

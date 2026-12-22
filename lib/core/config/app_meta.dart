/// App 自身版本信息的同步缓存。
///
/// `PackageInfo.fromPlatform()` 是异步的,而 Lua 的 `host.device_info()` 可能在启动
/// 早期就被调用(例如主页标题)。main() 拿到结果后写入这里,后续调用即可同步取到
/// `appVersion` / `buildNumber`,避免脚本退回旧版号占位符。
class AppMeta {
  static String version = '';
  static String buildNumber = '';
  static String packageName = '';

  static void update({
    String? version,
    String? buildNumber,
    String? packageName,
  }) {
    if (version != null && version.isNotEmpty) AppMeta.version = version;
    if (buildNumber != null && buildNumber.isNotEmpty) {
      AppMeta.buildNumber = buildNumber;
    }
    if (packageName != null && packageName.isNotEmpty) {
      AppMeta.packageName = packageName;
    }
  }
}
